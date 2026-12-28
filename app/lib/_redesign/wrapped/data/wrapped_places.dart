import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/transaction_location.dart';
import 'package:totals/services/offline_place_gazetteer.dart';

import 'wrapped_year.dart';
import 'wrapped_year_builder.dart';

typedef _Visit = ({
  int day,
  int time,
  double amount,
  double latitude,
  double longitude,
  String? name,
});

/// Match saved spots to this profile's leaves before opening the map asset.
Future<List<WrappedPlace>> readWrappedPlaces(
    int profile, WrappedYearBuilder builder,
    {AssetBundle? bundle}) async {
  final db = await DatabaseHelper.instance.database;
  // Renames in both map editors update transaction_locations.placeName.
  final rows = await db.rawQuery('''
    SELECT tl.transactionReference, tl.latitude, tl.longitude, tl.placeName
    FROM transaction_locations tl
    INNER JOIN transactions t ON t.reference = tl.transactionReference
    WHERE COALESCE(t.profileId, tl.profileId) = ? AND t.type = 'DEBIT'
      AND tl.latitude BETWEEN 3 AND 15.5 AND tl.longitude BETWEEN 32.5 AND 48.5
  ''', [profile]);
  final visits = <_Visit>[];
  final days = <int>{};
  final slice = Stopwatch()..start();
  for (final row in rows) {
    if (slice.elapsedMicroseconds >= 3000) {
      await Future<void>.delayed(Duration.zero);
      slice.reset();
    }
    final payment = builder.paymentAt(row['transactionReference'] as String);
    if (payment == null) continue;
    days.add(payment.day);
    visits.add((
      day: payment.day,
      time: payment.time,
      amount: payment.amount,
      latitude: (row['latitude'] as num).toDouble(),
      longitude: (row['longitude'] as num).toDouble(),
      name: normalizeTransactionPlaceName(row['placeName'] as String?),
    ));
  }
  if (days.length < 20) return const [];
  final json = await (bundle ?? rootBundle).loadString(ethiopiaCityPlacesAsset);
  // Polygon tests and JSON decoding run away from Home's frame budget.
  return compute(_places, (visits, json));
}

List<WrappedPlace> _places((List<_Visit>, String) input) {
  final (visits, json) = input;
  final gazetteer = OfflinePlaceGazetteer.fromJson(json);
  final areas = <(double, double), String>{};
  final byName = <(String, String), _Spot>{};
  final byArea = <String, _Spot>{};
  visits.sort((a, b) => a.time.compareTo(b.time));
  for (final visit in visits) {
    final area = areas[(visit.latitude, visit.longitude)] ??=
        ethiopiaPlaceNameForCoordinates(
      latitude: visit.latitude,
      longitude: visit.longitude,
      languageCode: 'en',
      gazetteer: gazetteer,
    );
    final name = visit.name ?? area;
    // The map folds case and whitespace while retaining the display spelling.
    (byName[(area, name.toLowerCase())] ??= _Spot(name, area)).add(visit);
    (byArea[area] ??= _Spot(area, area)).add(visit);
  }
  final spots = byName.length > 24 ? byArea.values : byName.values;
  if (spots.length < 3) return const [];
  return [for (final spot in spots) spot.finish()];
}

class _Spot {
  _Spot(this.name, this.area);
  final String name;
  final String area;
  final paid = <int, double>{};
  double latitude = 0, longitude = 0;
  int count = 0;

  void add(_Visit visit) {
    paid[visit.day] = (paid[visit.day] ?? 0) + visit.amount;
    latitude += visit.latitude;
    longitude += visit.longitude;
    count++;
  }

  WrappedPlace finish() => WrappedPlace(
        name: name,
        area: area,
        latitude: latitude / count,
        longitude: longitude / count,
        paid: paid,
      );
}
