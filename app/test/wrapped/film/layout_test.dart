import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/widgets.dart' show EdgeInsets;
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/plant.dart' show Coil;
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import '../support/odd_years.dart';
import 'audit_sizes.dart';
import 'households.dart';
import 'probe.dart';
import 'shots_test.dart' show loadFonts;

const _phone = Size(360, 640);
Future<WrappedFilm> _film(WrappedYear year) async =>
    (await prepareWrappedFilm(year)).film(const WrappedFilmOptions());

Probe _observe(WrappedFilm film) {
  final p = Probe(film);
  wrappedObserve(film, p);
  return p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  final sample = sampleYear(), odd = oddYears();

  for (final name in ['Hana', ...people, 'Meron', 'Selam', 'Wondemagegnehu']) {
    test('$name keeps the pen, the leaves and the full stop', () async {
      final f = await _film(WrappedYear(
          year: sample.year,
          days: sample.days,
          person: WrappedPerson(name: name, paid: sample.person!.paid)));
      final p = _observe(f)..frame(35.8, _phone, isStill: true);
      final i = p.words.indexWhere((e) => e.$1 == '.');
      expect(i, greaterThan(0), reason: name);
      expect(p.words[i - 1].$1, name[name.length - 1]);
      expect(p.words[i].$2.left - p.words[i - 1].$2.right, closeTo(5, .01), reason: name);
      final layout = wrappedLayout(f), vine = layout.nameVine!, leaves = layout.nameLeaves;
      expect(leaves, hasLength(38));
      expect(leaves.map((b) => b.p).toSet(), hasLength(38));
      expect(vine.xHeight, greaterThanOrEqualTo(114 * .6));
      expect(vine.penWidth, closeTo(4.2 * vine.xHeight / 114, .001));
      final sizes = leaves.map((b) => b.len * 114 / vine.xHeight).toList()..sort();
      expect(sizes.first, inInclusiveRange(10.7, 11));
      expect(sizes[19], closeTo(26, .25));
      expect(sizes.last, inInclusiveRange(37.5, 38));
      expect(leaves.where((b) => b.side < 0).length, inInclusiveRange(8, 30));
      expect(leaves.map((b) => b.t).toSet().length, greaterThanOrEqualTo(3));
      final arcs = leaves.map((b) => b.l).toList()..sort();
      expect(arcs.first, lessThan(vine.total * .1));
      expect(arcs.last, greaterThan(vine.total * .9));
      if (name != 'Hana') {
        final counts = List.filled(name.length, 0);
        for (final b in leaves) {
          counts[vine.letters[vine.on(b.l)]]++;
        }
        for (var j = 0; j < name.length; j++) {
          if (name[j] == 'i') expect(counts[j], inInclusiveRange(1, 2));
          if (name[j] == 'l') expect(counts[j], lessThanOrEqualTo(4));
        }
      }
      expect(p.messages, isEmpty, reason: name);
    });
  }

  test('Sparse and crowded names keep each payment, and illegible names skip the scene', () async {
    for (final n in [8, 90]) {
      final y = odd['$n days']!;
      final f = await _film(WrappedYear(
          year: y.year, days: y.days, person: WrappedPerson(name: 'Dawit', paid: y.person!.paid)));
      final layout = wrappedLayout(f);
      expect(layout.nameLeaves.map((b) => b.p).toSet(), hasLength(n));
      final p = _observe(f)..frame(35.8, _phone, isStill: true);
      expect(p.messages, isEmpty, reason: '$n');
    }
    final f = await _film(WrappedYear(
        year: sample.year,
        days: sample.days,
        person: WrappedPerson(name: 'Wondemagegnehu Wondemagegnehu', paid: sample.person!.paid)));
    expect(f.chapters.map((c) => c.scene), isNot(contains(WrappedScene.person)));
    expect(wrappedLayout(f).nameVine, isNull);
  });

  test('Compressed months retain their order and shared pen size', () async {
    final approved = wrappedLayout(await _film(sample));
    expect(approved.dates, hasLength(2));
    expect(approved.dates.toSet(), hasLength(1));
    final january = await _film(odd['quiet January 1']!);
    expect(wrappedLayout(january).dates, isEmpty);
    for (final y in [odd['600000']!, odd['empty month']!, household(46), household(49)]) {
      final film = await _film(y);
      final layout = wrappedLayout(film);
      final h = layout.heights;
      final sorted = [...h]..sort();
      expect(sorted[h.length ~/ 2], greaterThanOrEqualTo(sorted.last * .45 - .001));
      for (final (i, m) in y.months.indexed) {
        for (final (j, n) in y.months.indexed) {
          expect(h[i].compareTo(h[j]), m.spent.compareTo(n.spent));
        }
      }
      final ids = List.generate(y.days.length, (i) => i)
        ..sort((a, b) => (y.days[a].spent ?? 0).compareTo(y.days[b].spent ?? 0));
      for (var i = 1; i < ids.length; i++) {
        final a = ids[i - 1], b = ids[i];
        expect(layout.lengths[a].compareTo(layout.lengths[b]),
            (y.days[a].spent ?? 0).compareTo(y.days[b].spent ?? 0));
      }
      final p = _observe(film)..frame(24.9, _phone, isStill: true);
      expect(p.messages, isEmpty);
    }
  });

  test('All eight routes open at a mark and end in a compact key', () async {
    for (var mask = 0; mask < 8; mask++) {
      final y = household(8 + mask), plan = await prepareWrappedFilm(y);
      final hidden =
          plan.film(const WrappedFilmOptions(showAmounts: false, insets: EdgeInsets.only(top: 90)));
      final p = _observe(hidden), layout = wrappedLayout(hidden);
      final scenes = hidden.chapters.map((e) => e.scene);
      expect(scenes.contains(WrappedScene.person), mask & 4 != 0);
      expect(scenes.contains(WrappedScene.loans), mask & 2 != 0);
      expect(scenes.contains(WrappedScene.income), mask & 1 != 0);
      expect(layout.origins, hasLength(hidden.chapters.length - 4));
      for (final (x, y) in layout.origins) {
        expect(x, inInclusiveRange(0, 540));
        expect(y, inInclusiveRange(0, 960));
      }
      // The final wash starts on the vine, the last returned bead, a
      // flying name leaf or the peak itself, depending on the previous scene.
      final (x, y0) = layout.origins.last;
      double away((double, double) p) => math.sqrt(math.pow(p.$1 - x, 2) + math.pow(p.$2 - y0, 2));
      p.frame(hidden.chapters.last.start - .03, _phone);
      if (mask & 1 != 0) {
        final vine = Coil(count: y.days.length);
        expect(away(vine.at(vine.q(0))), lessThan(.01));
      } else if (mask & 2 != 0) {
        final k = y.loans.lastIndexWhere((r) => r.isBack);
        final bead = p.current[('ring', k)]!;
        expect(away(bead.p), closeTo(bead.size, 2));
      } else if (mask & 4 != 0) {
        // The page opens at the bent tip of a leaf on the name.
        final tips =
            layout.nameLeaves.map((b) => (b.p.$1 + b.u.$1 * b.len, b.p.$2 + b.u.$2 * b.len));
        expect(tips.map(away).reduce(math.min), lessThan(10));
      } else {
        final a = p.current[('leaf', y.biggestDay!)]!;
        final u = math.sin(a.turn), v = math.cos(a.turn);
        final tip = p.screen((a.p.$1 + (u + .2 * v) * a.size, a.p.$2 + (.2 * u - v) * a.size));
        expect(away(tip), lessThan(12));
      }
      final key = layout.legend;
      expect(key.first.$3 - key.first.$4 / 2, closeTo(34, .01));
      if (key.length < 5) {
        for (var i = 1; i < key.length; i++) {
          final a = key[i - 1], b = key[i];
          expect(b.$3 - a.$3 - (a.$4 + b.$4) / 2, inInclusiveRange(9.99, 30.41));
        }
      }
      for (final c in hidden.chapters) {
        final size = sizes[mask % sizes.length];
        for (final t in [c.start, c.start + .12, c.start + .4, c.stillAt]) {
          p.frame(t, size, isStill: t == c.stillAt);
          if (t == c.stillAt) {
            final colors = {for (final e in p.current.entries) e.key: e.value.color};
            p.frame(t + 1 / 60, size);
            for (final e in p.current.entries) {
              if (colors.containsKey(e.key)) {
                expect(e.value.color, colors[e.key], reason: 'Colour flicker at ${c.scene}');
              }
            }
          }
          if (c.scene != WrappedScene.firstWeek) {
            final text = p.words.map((v) => v.$1).join();
            expect(text, isNot(contains('birr')));
            expect(RegExp(r'\d,\d{3}').hasMatch(text), isFalse);
          }
        }
      }
      p.frame(hidden.seconds, _phone, isStill: true, cover: true);
      expect(p.words.map((e) => e.$1).join(), contains('leaf by leaf.'));
      expect(p.messages, isEmpty, reason: 'route $mask');
    }
  });

  test('The teaching week gives way to the actual peak without a dot on its blade', () async {
    for (final k in ['biggest in first week', 'quiet January 1']) {
      final f = await _film(odd[k]!);
      final p = _observe(f);
      for (var i = 750; i <= 840; i++) {
        p.frame(i / 60, _phone);
        if (i >= 784) expect(p.current.keys.every((e) => e.$1 != 'example'), isTrue);
        if (i >= 774) {
          final a = p.current[('leaf', f.year.biggestDay!)];
          if (a != null) {
            final u = math.sin(a.turn), v = math.cos(a.turn);
            final (x, y) =
                p.screen((a.p.$1 + (u + .2 * v) * a.size, a.p.$2 + (.2 * u - v) * a.size));
            expect(x, inInclusiveRange(0, 540), reason: '$k at ${i / 60}');
            expect(y, inInclusiveRange(0, 960), reason: '$k at ${i / 60}');
          }
        }
      }
      for (final t in [18.8, 28.6, 52.1, f.seconds]) {
        p.frame(t, _phone, isStill: true);
      }
      expect(p.messages, isEmpty, reason: k);
    }
  });

  for (final k in ['approved', '600000', '20 loans', 'weekly pay', '20 leaves']) {
    test('Rings stay over their leaves and open flowers keep their size ($k)', () async {
      final f = await _film(k == 'approved' ? sample : odd[k]!);
      final p = _observe(f);
      for (final t in [41.4, 45.8, 49.9, 51.4, 52.1, f.seconds]) {
        p.frame(t, _phone, isStill: true);
        if (t == 41.4 || t == f.seconds) {
          expect(p.rings.length, f.year.loans.length);
          for (final l in f.year.loans) {
            expect(p.current[('leaf', l.lentOn)], isNotNull, reason: 'Day ${l.lentOn} at $t');
          }
        }
      }
      final page = Map.of(p.current);
      p.frame(f.seconds, _phone, cover: true, isStill: true);
      expect(p.current, page);
      expect(p.flowers, hasLength(f.year.paydays.length));
      for (final (i, (a, r)) in p.flowers.indexed) {
        final crowded = p.flowers.indexed.any((entry) {
          final b = entry.$2.$1;
          return entry.$1 != i && (Offset(a.$1, a.$2) - Offset(b.$1, b.$2)).distance < 24.4;
        });
        expect(r, inInclusiveRange(12.2 * .6 - .001, 12.201));
        if (!crowded || k == 'approved') expect(r, closeTo(12.2, .001));
      }
      expect(p.messages, isEmpty, reason: k);
    });
  }

  test('A surplus financed entirely by borrowing does not count as savings', () async {
    const paydays = [0, 31, 61];
    final y = WrappedYear(year: 2026, paydays: paydays, stillOwed: 3000, days: [
      for (var i = 0; i < 92; i++)
        WrappedDay(
            date: DateTime(2026, 10, 1 + i),
            spent: 100,
            cameIn: paydays.contains(i)
                ? 2500
                : i == 70
                    ? 3000
                    : 0)
    ]);
    expect(y.stayed, -1700);
    expect(y.hasStayed, isFalse);
    final plan = await prepareWrappedFilm(y);
    for (final amounts in [true, false]) {
      final f = plan.film(WrappedFilmOptions(showAmounts: amounts));
      final c = f.chapters.singleWhere((c) => c.scene == WrappedScene.income);
      expect(c.sentence, contains('Three paydays bloomed.'));
      expect(c.sentence, isNot(contains('stayed')));
      final p = _observe(f)..frame(c.end - .5, _phone);
      final text = p.words.map((v) => v.$1).join();
      expect(text, contains('bloomed.'));
      expect(text, isNot(contains('stayed')));
      expect(text, isNot(contains('1,300')));
    }
  });

  test('Every shared page says Totals, and the year leaves the tall stem alone', () async {
    final f = (await prepareWrappedFilm(sample)).film(const WrappedFilmOptions(showAmounts: false));
    final p = _observe(f);
    for (final chapter in f.chapters) {
      p.words.clear();
      final recorder = PictureRecorder();
      f.paintPage(Canvas(recorder), const Size(540, 960), chapter);
      final image = await recorder.endRecording().toImage(540, 100);
      final pixels = (await image.toByteData())!;
      image.dispose();
      final logo = [for (var x = 34; x < 150; x++) pixels.getUint32((58 * 540 + x) * 4)];
      expect(logo.where((c) => c != pixels.getUint32(0)).length, greaterThan(20),
          reason: chapter.scene.name);
      expect(p.words.map((w) => w.$1).join().contains('2026'), chapter.scene != WrappedScene.biggestDay,
          reason: chapter.scene.name);
    }
  });

  test('More than twelve loans are told by their total alone', () async {
    for (final (y, amounts) in [(sample, isNotEmpty), (odd['20 loans']!, isEmpty)]) {
      final p = _observe(await _film(y))..frame(41.4, _phone);
      expect(p.words.where((w) => w.$2.top > 94 && w.$2.bottom < 600), amounts);
      expect(p.words.map((w) => w.$1).join(), contains('birrinall'));
    }
  });

  test('One, two and tied totals agree with the picture and the accessible sentence', () async {
    final days = [
      for (var i = 0; i < 92; i++)
        WrappedDay(
            date: DateTime(2026, 10, 1 + i), spent: i < 90 ? 10 : 0, cameIn: i % 31 == 0 ? 450 : 0)
    ];
    final y = WrappedYear(
        year: 2026,
        days: days,
        person: const WrappedPerson(name: 'Eyob', paid: {0: 10}),
        loans: const [WrappedLoan(birr: 5, lentOn: 1, backOn: 7), WrappedLoan(birr: 5, lentOn: 12)],
        paydays: const [0, 31, 62]);
    final f = await _film(y);
    final captions = f.chapters.map((c) => c.sentence).join(' ');
    for (final text in [
      '1 leaf was for Eyob.',
      'Twice, you lent money.',
      'Once, it came back.',
      'about one payday’s worth',
      'This was one of your biggest days.'
    ]) {
      expect(captions, contains(text));
    }
    final p = _observe(f)..frame(28.6, _phone);
    expect(p.current[('leaf', 0)]!.size, greaterThan(60));
    expect(wrappedLayout(f).legend.where((e) => e.$2 == 'paid back').single.$1, '1');
    final noNames = await _film(y.withoutNames());
    expect(noNames.chapters.any((c) => c.scene == WrappedScene.person), isFalse);
  });
}
