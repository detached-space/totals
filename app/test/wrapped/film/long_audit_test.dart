import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import 'long_year.dart';
import 'probe.dart';
import 'shots_test.dart' show loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  final audit = Platform.environment['LONG_AUDIT'];
  test('The giant bends at its foot and waiting days gather into buds and dots', () async {
    final year = longYear();
    final film = (await prepareWrappedFilm(year)).film(const WrappedFilmOptions());
    final probe = Probe(film);
    wrappedObserve(film, probe);
    void at(WrappedScene scene, double beat) {
      final c = film.chapters.singleWhere((c) => c.scene == scene);
      probe.frame(c.start + beat * 60 / 95.4, const Size(540, 960));
    }

    final giant = ('giant', year.biggestDay!);
    at(WrappedScene.smallestDay, 0);
    final before = probe.current[giant]!;
    for (final beat in [.25, .5, .7, 1.1, 1.7, 2.4, 3.1]) {
      at(WrappedScene.smallestDay, beat);
      final leaf = probe.current[giant]!;
      expect(leaf.size, before.size);
      expect(leaf.p, before.p);
      if (beat <= .5) {
        expect(leaf.color, before.color);
        expect(leaf.turn, before.turn);
      }
    }
    final aside = probe.current[giant]!;
    expect((aside.turn - before.turn).abs(), inInclusiveRange(1.21, 1.49));
    expect(aside.color, isNot(before.color));
    final found = probe.current[('small', year.smallestDay!)]!;
    expect(found.color, before.color);
    expect(found.p.$2, lessThan(aside.p.$2));
    at(WrappedScene.places, 1.62);
    expect(probe.current.keys.where((k) => k.$1 == 'bud').length, year.places.length);
    at(WrappedScene.hour, 1.4);
    expect(probe.current.keys.where((k) => k.$1 == 'bud').length, year.openedAt.length);
    expect(probe.current.keys.any((k) => k.$1 == 'blade'), isFalse);
    expect(probe.messages, isEmpty);
  });
  test('The camera passes the actual days and stops at the correct end of a month', () async {
    const size = Size(540, 960);
    for (final day in [71, 85, 59, 89, 120]) {
      final year = travelYear(day);
      final f = (await prepareWrappedFilm(year)).film(const WrappedFilmOptions());
      final p = Probe(f);
      wrappedObserve(f, p);
      final c = f.chapters.singleWhere((c) => c.scene == WrappedScene.smallestDay);
      void at(double beat) => p.frame(c.start + beat * 60 / 95.4, size);
      final big = year.biggestDay!, target = year.smallestDay!;
      final month = year.days[big].date.month, destination = year.days[target].date.month;
      expect(target, day);
      p.frame(c.start - .001, size);
      final previous = {
        for (final entry in p.current.entries)
          if ((entry.key.$1 == 'leaf' || entry.key.$1 == 'dot') &&
              year.days[entry.key.$2].date.month == month)
            entry.key.$2: p.screen(entry.value.p)
      };
      at(0);
      final foot = p.close[big]!.p;
      expect(p.close.length, greaterThan(4));
      for (final entry in p.close.entries) {
        final was = previous[entry.key]!;
        expect(entry.value.p.$1, closeTo(was.$1, .08));
        expect(entry.value.p.$2, closeTo(was.$2, .08));
      }
      // Just beyond the turn, avoiding the double rounding of the chapter time.
      for (final beat in [.5, 1.14001, 1.67, 2.1, 2.45, 3.1, 6.2]) {
        at(beat);
        final order = p.close.keys.toList()..sort();
        var last = double.infinity;
        for (final i in order) {
          expect(year.days[i].date.month, beat < 1.14 ? month : destination);
          expect(p.close[i]!.p.$2, lessThan(last));
          last = p.close[i]!.p.$2;
        }
        if (month == destination) {
          expect(p.close.values.first.scale, closeTo(4.4, .0001));
          if (day == 71) expect(p.close[big]!.p, foot);
        } else if (beat == 1.14001) {
          expect(p.close.values.first.scale, closeTo(1, .001));
        }
      }
      final resting = p.close[target]!.p;
      if (day == 71) {
        expect(resting.$2, greaterThan(foot.$2));
      } else {
        at(2.45);
        final pass = p.close[target]!.p.$2 - resting.$2;
        expect(pass, closeTo(day == 59 ? -49 : 49, .1));
      }
      expect(p.messages, isEmpty, reason: 'day $day');
    }
  });
  test('Rough years keep the names, clock, and leaves on their own paper', () async {
    final issues = <String>[];
    for (var i = -1; i < 8; i++) {
      final year = i < 0 ? longYear() : roughYear(i);
      final plan = await prepareWrappedFilm(year);
      final f = plan.film(WrappedFilmOptions(showAmounts: i.isOdd));
      final p = Probe(f);
      wrappedObserve(f, p);
      const size = Size(360, 720);
      for (final c in f.chapters) {
        final fresh = const {
          WrappedScene.smallestDay,
          WrappedScene.categories,
          WrappedScene.places,
          WrappedScene.hour,
          WrappedScene.people,
          WrappedScene.shared,
          WrappedScene.accounts,
          WrappedScene.fees,
          WrappedScene.pay
        }.contains(c.scene);
        if (audit != null && fresh) {
          for (var j = 0; c.start + j / 60 < c.end; j++) {
            p.frame(c.start + j / 60, size);
          }
        } else {
          for (final k in [.12, .8, 1.8, 2.4, 3.9, 4.15, 5.8, 6.4, 7.6]) {
            if (c.start + k * 60 / 95.4 < c.end) p.frame(c.start + k * 60 / 95.4, size);
          }
        }
        p.frame(c.stillAt, size, isStill: true);
        final kind = switch (c.scene) {
          WrappedScene.accounts => 'root',
          WrappedScene.fees => 'nodule',
          WrappedScene.shared => 'clover',
          WrappedScene.pay => 'petal',
          _ => 'blade'
        };
        final marks = p.current.keys.where((v) => v.$1 == kind);
        final expected = switch (c.scene) {
          WrappedScene.categories => year.categories.fold(0, (s, c) => s + c.paid.length),
          WrappedScene.places => year.places.fold(0, (s, c) => s + c.paid.length),
          WrappedScene.hour => year.openedAt.length,
          WrappedScene.people => year.people.fold(0, (s, c) => s + c.paid.length),
          WrappedScene.shared => year.bills.fold(0, (s, c) => s + c.people),
          WrappedScene.accounts => year.accounts.fold(0, (s, c) => s + c.days.length),
          WrappedScene.fees => year.accounts.fold(0, (s, c) => s + c.fees.length),
          WrappedScene.pay => 8,
          _ => null
        };
        if (expected != null) expect(marks.length, expected, reason: '$i ${c.scene}');
        if (!f.options.showAmounts && c.scene != WrappedScene.firstWeek) {
          expect(
              p.words.map((v) => v.$1).join().replaceAll('telebirr', ''), isNot(contains('birr')),
              reason: '$i ${c.scene}');
        }
      }
      if (p.messages.isNotEmpty) issues.add('$i ${p.counts}: ${p.messages}');
      if (audit != null) File('$audit/audit.txt').writeAsStringSync(issues.join('\n'));
    }
    expect(issues, isEmpty, reason: issues.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 12)));
}
