import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/motion.dart' show P;
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import '../support/odd_years.dart';
import 'shots_test.dart' show loadFonts;

/// Where every leaf and every quiet dot of one picture is, and how long it is.
class _Days implements FilmProbe {
  final at = <int, (P, double)>{};
  @override
  void word(String v, Rect box, Color color) {}
  @override
  void camera(double scale, double x, double y, double degrees) {}
  @override
  void mark(String kind, int i, P center, double turn, double length, double width, Color color) {
    if (kind != 'leaf' && kind != 'dot') return;
    expect(at.containsKey(i), isFalse, reason: 'Day $i is drawn twice');
    at[i] = (center, length);
  }
}

Map<int, (P, double)> _picture(WrappedFilm film, double t) {
  final days = _Days(), recorder = PictureRecorder();
  wrappedObserve(film, days);
  film.paint(Canvas(recorder), const Size(540, 960), t);
  recorder.endRecording().dispose();
  wrappedObserve(film, null);
  return days.at;
}

/// The circle rolls up into its months. They wait over the ground like the heads of young
/// ferns, drop on their notes and unroll.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  for (final first in [1, 3, 6, 7, 8, 9, 10, 11, 12]) {
    test('${13 - first} months roll up and land on their notes', () async {
      final all = sampleYear();
      final year =
          WrappedYear(year: all.year, days: all.days.where((d) => d.date.month >= first).toList());
      final film = (await prepareWrappedFilm(year)).film(const WrappedFilmOptions());
      final notes = [
        for (final c in film.cues)
          if (c.kind == WrappedCueKind.note && c.at > 20 && c.at < 22.4) c.at
      ];
      expect(notes, hasLength(year.months.length));
      final start = film.chapters.singleWhere((c) => c.scene == WrappedScene.months).start;
      for (final at in notes) {
        expect((at - start) * 95.4 / 60 * 4 % 1, anyOf(lessThan(.01), greaterThan(.99)));
      }

      // No day goes missing, and none jumps. One that the largest leaf covers comes later.
      var before = _picture(film, 18.8);
      final still = _picture(film, 18.5);
      for (final e in before.entries) {
        expect(e.value.$1, still[e.key]!.$1, reason: 'The circle stands still until 18.8');
      }
      for (var i = 1129; i <= 24 * 60; i++) {
        final now = _picture(film, i / 60);
        for (final e in before.entries) {
          final p = now[e.key]?.$1, q = e.value.$1;
          expect(p, isNotNull, reason: 'Day ${e.key} at ${i / 60}');
          final far = math.sqrt(math.pow(p!.$1 - q.$1, 2) + math.pow(p.$2 - q.$2, 2));
          expect(far, lessThan(36), reason: 'Day ${e.key} at ${i / 60}');
        }
        before = now;
      }
      expect(before, hasLength(year.days.length));

      final standing = _picture(film, 25);
      for (final (m, at) in notes.indexed) {
        final foot = year.months[m].from, there = standing[foot]!.$1;
        final falls = _picture(film, at - .1)[foot]!.$1, lands = _picture(film, at)[foot]!.$1;
        expect(lands.$1, closeTo(there.$1, 3), reason: 'Month $m');
        expect(lands.$2, closeTo(there.$2, 9), reason: 'Month $m');
        expect(falls.$2, lessThan(lands.$2 - 40), reason: 'Month $m is still in the air');
      }

      // Those that wait hang over their own places, in the order of the calendar.
      final waiting = _picture(film, 20.4);
      var last = 0.0;
      for (final (m, at) in notes.indexed) {
        if (at < 20.95) continue;
        final days = [for (var i = year.months[m].from; i <= year.months[m].to; i++) waiting[i]!];
        final x = days.fold(0.0, (v, d) => v + d.$1.$1) / days.length;
        expect(x, greaterThan(last + 20), reason: 'Month $m');
        last = x;
        for (final (p, length) in days) {
          expect(p.$2, inInclusiveRange(220, 470));
          expect(length, lessThan(60));
        }
      }

      // All of it is open again soon after the last one stood up.
      final open = _picture(film, notes.last + 1.35);
      for (final e in open.entries) {
        expect(e.value.$2, closeTo(standing[e.key]!.$2, math.max(1, standing[e.key]!.$2 * .06)),
            reason: 'Day ${e.key}');
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
