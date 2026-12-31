import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_season.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';

import '../support/odd_years.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  WrappedSeason season(int month, [int day = 1]) =>
      WrappedSeason(today: DateTime(2027, month, day));

  test('the film comes with the update, whatever the date', () {
    for (final today in [
      DateTime(2026, 12, 28),
      DateTime(2026, 12, 31, 23, 59, 59),
      DateTime(2027),
      DateTime(2027, 7, 14),
      DateTime(2027, 12, 31, 23, 59, 59),
      // A phone with a wrong clock.
      DateTime(2020, 5),
    ]) {
      final season = WrappedSeason(today: today);
      expect(season.year, 2026, reason: '$today');
      expect(season.canOpen(2026), isTrue);
      expect(season.canOpen(2025), isFalse);
      expect(season.canOpen(2027), isFalse);
    }
  });

  test('without a yearly update the next film opens when its year is over', () {
    final next = WrappedSeason(today: DateTime(2028));
    expect(next.year, 2027);
    expect(next.canOpen(2027), isTrue);
    expect(next.canOpen(2026), isTrue);
    expect(next.canOpen(2028), isFalse);
  });

  test('preview keeps the store edition on both tabs until March', () {
    for (final today in [DateTime(2027), DateTime(2028, 2, 29)]) {
      final preview = WrappedSeason(today: today, preview: true);
      expect(preview.year, today.year - 1);
      expect(preview.history(4).year, preview.year);
      expect(preview.canOpen(today.year - 1), isTrue);
      expect(preview.canOpen(today.year), isFalse);
    }
    final march = WrappedSeason(today: DateTime(2027, 3), preview: true);
    expect(march.year, 2027);
    expect(march.canOpen(2027), isTrue);
    expect(march.canOpen(2026), isTrue);
  });

  test('preview opens this year without releasing a future year', () {
    final preview = WrappedSeason(today: DateTime(2026, 10), preview: true);
    expect(preview.year, 2026);
    expect(preview.canOpen(2026), isTrue);
    expect(preview.canOpen(2027), isFalse);
  });

  test(
      'putting away the card and watching are independent per profile and year',
      () async {
    final history = season(1).history(4);
    await history.dismiss();
    expect(await history.watched, isFalse);
    expect(await season(2).history(4).dismissed, isTrue);
    await history.markWatched();
    expect(await season(3).history(4).watched, isTrue);
    for (final other in [season(1).history(5), season(13).history(4)]) {
      expect(await other.dismissed, isFalse);
      expect(await other.watched, isFalse);
    }
  });

  test('a missing file defaults on and concurrent loads share one request',
      () async {
    var count = 0;
    final client = MockClient((r) async {
      count++;
      expect(r.url.toString(),
          'https://sms-parsing-visualizer.vercel.app/wrapped.json');
      expect(r.method, 'GET');
      expect(r.body, isEmpty);
      return http.Response('', 404);
    });
    final both = await Future.wait([
      for (var i = 0; i < 2; i++) WrappedSwitch.load(season(1), client: client)
    ]);
    expect(both.every((s) => s.on && s.hiddenScenes.isEmpty), isTrue);
    await WrappedSwitch.load(season(1), client: client);
    expect(count, 1);
    await WrappedSwitch.load(season(1, 2), client: client);
    expect(count, 2);
  });

  test('the off switch works in every month', () async {
    final client = MockClient((_) async => http.Response('{"on":false}', 200));
    expect((await WrappedSwitch.load(season(5), client: client)).on, isFalse);
  });

  test('a long configuration response stops at the first oversized chunk',
      () async {
    var chunks = 0;
    Stream<List<int>> body() async* {
      for (var i = 0; i < 10; i++) {
        chunks++;
        yield List.filled(2048, 32);
      }
    }

    final client = MockClient.streaming(
        (_, __) async => http.StreamedResponse(body(), 200));
    final result = await WrappedSwitch.load(season(1), client: client);
    expect(result.on, isTrue);
    expect(chunks, 3);
  });

  test('a valid off survives malformed, missing and offline replies', () async {
    Future<WrappedSwitch> read(int day, String message, [int status = 200]) =>
        WrappedSwitch.load(season(1, day), client: MockClient((_) async {
          if (status == 0) throw http.ClientException('offline');
          return http.Response(message, status);
        }));
    expect((await read(1, '{"on":false}')).on, isFalse);
    expect((await read(2, 'bad json')).on, isFalse);
    expect((await read(3, '{}', 404)).on, isFalse);
    expect((await read(4, '{"on":true,"hiddenScenes":[9]}')).on, isFalse);
    expect((await read(5, '', 0)).on, isFalse);
    expect((await read(6, '{"on":true}')).on, isTrue);
  });

  test('the switch can remove individual scenes without changing spending',
      () async {
    final year = sampleYear();
    final settings = await WrappedSwitch.load(season(1),
        client: MockClient((_) async =>
            http.Response('{"on":true,"hiddenScenes":["loans"]}', 200)));
    final noLoans = settings.apply(year)!;
    expect(noLoans.loans, isEmpty);
    expect(noLoans.person, year.person);
    expect(noLoans.cameIn, year.cameIn);
    final noSavings =
        const WrappedSwitch(hiddenScenes: {'stayed'}).apply(year)!;
    expect(noSavings.cameIn, year.cameIn);
    expect(noSavings.hasStayed, isFalse);
    expect(noSavings.withoutNames().hasStayed, isFalse);
    final noNamesOrIncome =
        const WrappedSwitch(hiddenScenes: {'income', 'person', 'biggestDay'})
            .apply(year)!;
    expect(noNamesOrIncome.paydays, isEmpty);
    expect(noNamesOrIncome.cameIn, 0);
    expect(noNamesOrIncome.spent, year.spent);
    expect(noNamesOrIncome.person, isNull);
    expect(noNamesOrIncome.biggestDayTo, isNull);
    expect(noNamesOrIncome.loans, year.loans);
    expect(const WrappedSwitch(on: false).apply(year), isNull);
  });
}
