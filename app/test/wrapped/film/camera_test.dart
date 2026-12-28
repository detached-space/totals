import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import '../support/odd_years.dart';
import 'shots_test.dart' show loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  test('The run pulls back once, level, with its point in the picture', () async {
    final sample = sampleYear();
    final failures = <String>[];
    for (final y in [
      sample,
      minimalYear(),
      for (final (n, peak) in [
        (60, 0),
        (60, 26),
        (75, 70),
        (94, 31),
        (139, 13),
        (132, 26),
        (366, 365),
        if (Platform.environment.containsKey('LONG_AUDIT'))
          for (var n = 62; n < 365; n += 6) (n, n ~/ 5),
        (211, 95),
        (300, 45),
        (366, 200)
      ])
        WrappedYear(year: 2028, days: [
          for (var i = 0; i < n; i++)
            WrappedDay(date: DateTime(2028, 1, 367 - n + i), spent: i == peak ? 15000 : 100)
        ])
    ]) {
      final f = (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
      var last = double.infinity, minX = 540.0, maxX = 0.0, minY = 960.0, maxY = 0.0;
      double? first;
      for (final frame in wrappedRunView(f)) {
        final (x, y) = frame.point;
        expect(frame.roll, 0);
        expect(frame.zoom, lessThanOrEqualTo(last + 1e-8), reason: '${frame.time}');
        last = frame.zoom;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        if (x < 0 || x > 540 || y < 0 || y > 960) first ??= frame.time;
      }
      expect(last, closeTo(1, .0001));
      if (first != null) {
        failures.add(
            '${y.days.length} days, peak ${y.biggestDay} at $first: x $minX..$maxX, y $minY..$maxY');
      }
    }
    expect(failures, isEmpty, reason: failures.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
