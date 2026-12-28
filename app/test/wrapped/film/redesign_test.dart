import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import 'long_year.dart';
import 'plates.dart';
import 'probe.dart';
import 'shots_test.dart' show loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  const size = Size(540, 960);
  const beat = 60 / 95.4;

  test('Every minute opens its own bud and has its own tap, even in a tie', () async {
    for (final y in [longYear(), roughYear(3)]) {
      final f = (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
      final p = Probe(f);
      wrappedObserve(f, p);
      final c = f.chapters.singleWhere((c) => c.scene == WrappedScene.hour);
      final taps = f.cues
          .where((q) => q.kind == WrappedCueKind.tick && q.at >= c.start && q.at < c.end)
          .toList();
      final minutes = y.openedAt.values.toList()..sort();
      expect(taps, hasLength(minutes.length));
      for (final (i, tap) in taps.indexed) {
        expect(tap.at, closeTo(c.start + beat * (1.5 + 5 * minutes[i] / 1440), .0011));
      }
      for (final minute in [0, 211, 542, 719, 720, 975, 1078, 1290, 1439]) {
        p.frame(c.start + beat * (1.5 + 5 * (minute + .5) / 1440), size);
        expect(p.current.keys.where((m) => m.$1 == 'blade').map((m) => m.$2).toSet(),
            y.openedAt.keys.where((i) => y.openedAt[i]! <= minute).toSet());
        expect(p.current.keys.where((m) => m.$1 == 'bud').length,
            minutes.where((m) => m > minute).length);
      }
    }
  });

  test('The light and the written hour agree across midnight and noon', () async {
    for (var hour = 0; hour < 24; hour++) {
      final plate = plateYear(hour, 84);
      final y = WrappedYear(year: plate.year, days: plate.days, openedAt: plate.openedAt);
      final f = (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
      final c = f.chapters.singleWhere((c) => c.scene == WrappedScene.hour);
      final p = Probe(f);
      wrappedObserve(f, p);
      p.frame(c.stillAt, size, isStill: true);
      expect(p.messages, isEmpty, reason: 'hour $hour');
      expect(y.peakFromHour, (hour + 23) % 24);
      expect(
          f.pageColorAt(c.stillAt).toARGB32(),
          hour < 6 || hour >= 20
              ? 0xff1e2320
              : hour >= 16
                  ? 0xfff8bf2f
                  : 0xfff6eedb);
      final caption = p.words.map((w) => w.$1).join();
      int time(int h) => (h + 11) % 12 + 1;
      final said = switch (hour) {
        0 => 'midnight.',
        12 => 'noon.',
        < 12 => '${time(hour)} in the morning.',
        < 18 => '${time(hour)} in the afternoon.',
        < 21 => '${time(hour)} in the evening.',
        _ => '${time(hour)} at night.',
      };
      expect(caption, contains('around$said'.replaceAll(' ', '')));
      expect(caption, contains('84of312,between${time(hour - 1)}and${time(hour + 1)}'));
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('One solid cut per category and one day per name at rest', () async {
    final y = plateYear(9, 61, other: true);
    final f = (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
    final p = Probe(f);
    wrappedObserve(f, p);
    final c = f.chapters.singleWhere((c) => c.scene == WrappedScene.categories);
    for (var i = 0; i < 5; i++) {
      p.frame(c.start + beat * (2.001 + .5 * i), size);
      expect(p.current.keys.where((m) => m.$1 == 'cut').length, i + 1);
    }
    p.frame(c.stillAt, size, isStill: true);
    expect(p.current.keys.any((m) => m.$1 == 'blade'), isFalse);
    final people = f.chapters.singleWhere((c) => c.scene == WrappedScene.people);
    for (final (i, person) in y.people.indexed) {
      p.frame(people.start + beat * (2.13 + i), size);
      final indices = p.current.keys.where((m) => m.$1 == 'blade' && m.$2 ~/ 1000 == i);
      expect(indices.map((m) => m.$2 % 1000).toSet(), person.paid.keys.toSet());
    }
    expect(p.messages, isEmpty);
  });
}
