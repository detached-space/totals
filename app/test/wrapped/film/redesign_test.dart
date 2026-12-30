import 'dart:math' as math;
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

  test('The flower opens once, clockwise, and ends with the busiest hour', () async {
    for (final y in [longYear(), roughYear(3), roughYear(6), crowdedDay()]) {
      if (y.openedAt.isEmpty) continue;
      final f = (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
      final p = Probe(f);
      wrappedObserve(f, p);
      final c = f.chapters.singleWhere((c) => c.scene == WrappedScene.hour);
      // The days whose largest payment was less than an hour before or after.
      // Of the two times a number stands for, the busier one counts.
      final around = List.filled(24, 0);
      for (final minute in y.openedAt.values) {
        around[minute ~/ 60]++;
        around[(minute ~/ 60 + 1) % 24]++;
      }
      final petals = wrappedPetals(f), main = petals.singleWhere((q) => q.main);
      expect({for (final q in petals) q.hour: q.days},
          {for (var h = 0; h < 12; h++) h: math.max(around[h], around[h + 12])});
      expect(main.hour, (y.peakFromHour + 1) % 12);
      expect(main.days, y.peakLeaves);
      expect(petals.every((q) => q.length <= main.length), isTrue);

      final sounds = f.cues.where((q) => q.at >= c.start && q.at < c.end).toList();
      expect(sounds, hasLength(2));
      expect(sounds.last.at, closeTo(c.start + 4 * beat, .0011));
      expect(f.pulses, contains(sounds.last.at));

      Set<int> open(double at) {
        p.frame(at, size);
        return {
          for (final m in p.current.keys)
            if (m.$1 == 'petal') m.$2
        };
      }

      expect(open(c.start + beat * 1.55), isEmpty);
      final came = <int>[];
      for (var t = 1.6; t < 3.72; t += .01) {
        came.addAll(open(c.start + beat * t).difference(came.toSet()));
      }
      expect(came, [for (var i = 1; i < 12; i++) (main.hour + i) % 12]);
      expect(open(c.start + beat * 4), hasLength(12));
    }
  });

  test('The flower is a clock, and the words stay clear of it', () async {
    for (final y in [
      longYear(),
      for (var i = 0; i < 8; i++) roughYear(i),
      for (final (hour, peak) in [(0, 60), (4, 250), (9, 57), (13, 300), (22, 90)])
        plateYear(hour, peak),
      crowdedDay(),
    ]) {
      if (y.openedAt.isEmpty) continue;
      final f = (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
      final p = Probe(f);
      wrappedObserve(f, p);
      final c = f.chapters.singleWhere((c) => c.scene == WrappedScene.hour);
      p.frame(c.stillAt, size, isStill: true);
      expect(p.messages, isEmpty);
      final petals = wrappedPetals(f);
      expect(petals, hasLength(12));
      for (final a in petals) {
        // Twelve is at the top, three at the right, six at the bottom.
        final at = p.current[('petal', a.hour)]!.p;
        final turn = a.hour * math.pi / 6, reach = a.length * .62;
        expect(at.$1, closeTo(270 + math.sin(turn) * reach, 4), reason: '${a.hour}');
        expect(at.$2, closeTo(346 - math.cos(turn) * reach, 4), reason: '${a.hour}');
        // More days, a longer petal.
        for (final b in petals) {
          expect(a.length.compareTo(b.length), a.days.compareTo(b.days));
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('The answer is right across midnight and noon', () async {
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
      expect(f.pageColorAt(c.stillAt).toARGB32(), 0xff1e2320);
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
      expect(caption, contains('Youusuallypayaround$said'.replaceAll(' ', '')));
      expect(caption, contains('84of312days,between${time(hour - 1)}and${time(hour + 1)}'));
      expect(c.sentence, startsWith('You usually pay around $said'));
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
