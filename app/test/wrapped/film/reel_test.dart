import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/motion.dart' show P;
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import '../support/odd_years.dart';
import 'long_year.dart';
import 'probe.dart';
import 'shots_test.dart' show loadFonts;

const _beat = 60 / 95.4;

/// What is written at one moment, and how strongly, and where the petals are.
class _Seen implements FilmProbe {
  final words = <String, double>{};
  final petals = <int, P>{};
  @override
  void word(String v, Rect box, Color color) => words[v] = max(words[v] ?? 0, color.a);
  @override
  void camera(double scale, double x, double y, double degrees) {}
  @override
  void mark(String kind, int i, P center, double turn, double length, double width, Color color) {
    if (kind == 'petal') petals[i] = center;
  }
}

_Seen _look(WrappedFilm f, double t) {
  final seen = _Seen(), recorder = PictureRecorder();
  wrappedObserve(f, seen);
  f.paint(Canvas(recorder), const Size(540, 960), t);
  recorder.endRecording().dispose();
  wrappedObserve(f, null);
  return seen;
}

WrappedYear _route(WrappedYear all, int mask) {
  bool has(int bit) => mask & (1 << bit) != 0;
  final days =
      has(9) ? all.days : [for (final d in all.days) WrappedDay(date: d.date, spent: d.spent)];
  return WrappedYear(
      year: all.year,
      days: days,
      hideSmallestDay: !has(0),
      categories: has(1) ? all.categories : const [],
      places: has(2) ? all.places : const [],
      openedAt: has(3) ? all.openedAt : const {},
      person: has(4) ? all.person : null,
      people: has(5) ? all.people : const [],
      bills: has(6) ? all.bills : const [],
      loans: has(7) ? all.loans : const [],
      accounts: !has(8)
          ? const []
          : has(11)
              ? all.accounts
              : [
                  for (final a in all.accounts)
                    WrappedAccount(bank: a.bank, ending: a.ending, days: a.days)
                ],
      paydays: has(9) ? all.paydays : const [],
      payGone: has(9) && has(10) ? all.payGone : const []);
}

void _check(WrappedYear y, List<WrappedChapter> chapters) {
  final list = chapters.map((c) => c.scene).toList();
  final extra = y.categories.isNotEmpty ||
      y.places.isNotEmpty ||
      y.openedAt.isNotEmpty ||
      y.people.isNotEmpty ||
      y.bills.isNotEmpty ||
      y.accounts.isNotEmpty ||
      y.payGone.isNotEmpty;
  expect(list, [
    ...WrappedScene.values.take(5),
    if (extra &&
        y.smallestDay != null &&
        y.days[y.smallestDay!].spent! * 25 <= y.days[y.biggestDay!].spent!)
      WrappedScene.smallestDay,
    if (y.categories.isNotEmpty) WrappedScene.categories,
    if (y.places.isNotEmpty) WrappedScene.places,
    if (y.openedAt.isNotEmpty) WrappedScene.hour,
    if (y.person != null) WrappedScene.person,
    if (y.people.isNotEmpty) WrappedScene.people,
    if (y.bills.isNotEmpty) WrappedScene.shared,
    if (y.loans.isNotEmpty) WrappedScene.loans,
    if (y.accounts.isNotEmpty) WrappedScene.accounts,
    if (y.fees > 0) WrappedScene.fees,
    if (y.cameIn > 0) WrappedScene.income,
    if (y.payGone.isNotEmpty) WrappedScene.pay,
    if (y.payGone.isNotEmpty && y.hasStayed) WrappedScene.stayed,
    WrappedScene.lastPage
  ]);
  var t = 0.0;
  for (final c in chapters) {
    expect(c.start, t);
    expect(c.end, greaterThan(c.start));
    expect(c.stillAt, greaterThan(c.start));
    expect(c.stillAt, lessThan(c.end));
    expect(c.sentence.trim(), isNotEmpty);
    if (c.scene.index >= 5) {
      final period = _beat * (c.scene == WrappedScene.lastPage ? 4 : 2);
      expect(c.start, closeTo((c.start / period).round() * period, .00051));
    }
    t = c.end;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  test('A thousand routes have no gaps, every new entrance is even, and the last page starts a bar',
      () {
    final r = Random(125), all = longYear();
    for (var i = 0; i < 1000; i++) {
      final y = _route(all, r.nextInt(4096));
      final visible = wrappedChapters(y), hidden = wrappedChapters(y, amounts: false);
      _check(y, visible);
      expect(hidden.map((e) => e.stillAt), visible.map((e) => e.stillAt));
      for (final c in hidden.skip(2)) {
        expect(c.sentence, isNot(contains('birr')));
      }
    }
  });
  test('Nineteen chapters, the original score up to the new part and a complete cover', () async {
    final y = longYear();
    final plan = await prepareWrappedFilm(y);
    final f = plan.film(const WrappedFilmOptions());
    final cc = f.chapters;
    expect(cc.map((c) => c.scene), WrappedScene.values);
    _check(y, cc);
    expect(f.barsToLastPage, 45);
    expect(f.seconds, closeTo(118.67, .01));
    expect(cc.last.end, f.seconds);
    expect(f.cues.map((c) => c.at), orderedEquals(f.cues.map((c) => c.at).toList()..sort()));
    expect(f.pulses, orderedEquals([...f.pulses]..sort()));
    for (final q in f.cues) {
      expect(q.at, inInclusiveRange(0, f.seconds));
    }
    final words = cc.map((e) => e.sentence).join(' ');
    for (final sentence in [
      '17 March 90 birr',
      'Groceries grew biggest. 171,800 birr',
      'in 14 places.',
      'Bole saw you most, on 96 days',
      'You usually pay around 6 in the evening. 77 of 312 days, from 5 pm to 7 pm.',
      'These five got the most leaves. 214,600 birr',
      'You shared 23 bills with 6 others.',
      'your part: 4,900 birr',
      'Four accounts fed your year. CBE on 214 days',
      'And they kept 1,240 birr. in fees',
      'Half your pay lasted nine days.',
      '122,300 birr stayed with you.'
    ]) {
      expect(words, contains(sentence));
    }
    expect(wrappedMarks(f).leaves, y.leaves);
    final old = (await prepareWrappedFilm(sampleYear())).film(const WrappedFilmOptions());
    Set<(double, WrappedCueKind, double)> opening(WrappedFilm a) => {
          for (final q in a.cues)
            if (q.at < cc[5].start) (q.at, q.kind, q.level)
        };
    expect(opening(f), opening(old));
    for (final scene in cc.skip(5)) {
      final fresh = !{
        WrappedScene.income,
        WrappedScene.loans,
        WrappedScene.person,
        WrappedScene.lastPage,
        WrappedScene.stayed
      }.contains(scene.scene);
      if (fresh) {
        final notes = f.cues.where((q) =>
            q.at >= scene.start &&
            q.at < scene.end &&
            (scene.scene != WrappedScene.hour || q.kind != WrappedCueKind.tick));
        for (final n in notes) {
          expect(notes.where((q) => q.at >= n.at && q.at < n.at + 1).length, lessThanOrEqualTo(8));
        }
      }
    }
    _paint(f);
  });
  test('The words about the paydays fade before the next page cuts in', () async {
    final f = (await prepareWrappedFilm(longYear())).film(const WrappedFilmOptions());
    Map<String, double> wordsAt(double t) => _look(f, t).words;
    final end = f.chapters.singleWhere((c) => c.scene == WrappedScene.income).end;
    for (final word in ['Twelve', 'paydays', 'bloomed.', '684,200']) {
      expect(wordsAt(end - .3)[word], closeTo(1, .01), reason: word);
      expect(wordsAt(end - .1)[word], inExclusiveRange(.1, .9), reason: word);
    }
    // One picture before the flight to the flower.
    final last = wordsAt(end - 1 / 60);
    expect([
      for (final e in last.entries)
        if (e.value > .01) e.key
    ], isEmpty);
  });
  test('The petals of half a pay float down and land on the beats', () async {
    final f = (await prepareWrappedFilm(longYear())).film(const WrappedFilmOptions());
    final start = f.chapters.singleWhere((c) => c.scene == WrappedScene.pay).start;
    Map<int, P> at(double beat) => _look(f, start + beat * _beat).petals;
    double apart(P a, P b) => sqrt(pow(a.$1 - b.$1, 2) + pow(a.$2 - b.$2, 2));
    final rest = at(7.4);
    for (var j = 0; j < 4; j++) {
      final petal = 5 - j, lands = 3.0 + j;
      expect(apart(at(lands + .04)[petal]!, rest[petal]!), lessThan(14), reason: 'petal $j lands');
      // As light as it is, it has been in the air for a good second, and is slowest at the end.
      expect(rest[petal]!.$2 - at(lands - 1.6)[petal]!.$2, greaterThan(120), reason: 'petal $j');
      expect(rest[petal]!.$2 - at(lands - .3)[petal]!.$2, inInclusiveRange(4, 45));
    }
    // Never faster than eight units from one picture to the next: nothing drops like a stone.
    var before = at(1.6);
    for (var beat = 1.6 + 1 / 60 / _beat; beat < 7.4; beat += 1 / 60 / _beat) {
      final now = at(beat);
      for (final i in now.keys) {
        expect(apart(now[i]!, before[i]!), lessThan(8), reason: 'petal $i at $beat');
      }
      before = now;
    }
  });
  test('stayed uses debt-free income and the salary share with and without pay', () {
    const paydays = [0, 31, 60];
    WrappedYear story(double debt, bool pay) => WrappedYear(
        year: 2026,
        days: [
          for (var i = 0; i < 365; i++)
            WrappedDay(
                date: DateTime(2026, 1, i + 1),
                spent: i < 115 ? 10 : 0,
                cameIn: i == 1
                    ? 10000
                    : paydays.contains(i)
                        ? 1000
                        : 0)
        ],
        stillOwed: debt,
        paydays: paydays,
        salaryByDay: const {0: 400, 31: 400, 60: 400},
        payGone: pay ? const [1, 2, 3, 4] : const []);
    String words(WrappedYear y) => wrappedChapters(y).map((c) => c.sentence).join(' ');
    for (final pay in [true, false]) {
      final y = story(10000, pay);
      expect(y.cameIn, 13000);
      expect(y.stayed, 1850);
      expect(words(y), contains('1,850 birr stayed with you. about five paydays’ worth'));
      expect(words(y.withoutNames()), words(y));
      final hidden = const WrappedSwitch(hiddenScenes: {'stayed'}).apply(y)!;
      expect(hidden.hasStayed, isFalse);
      expect(words(hidden), isNot(contains('stayed with you')));
      expect(words(hidden), isNot(contains('worth')));
      expect(story(11720, pay).hasStayed, isTrue);
      expect(story(11720.01, pay).hasStayed, isFalse);
    }
  });
  test('the first recorded map visit qualifies the note only after January', () {
    final sample = sampleYear();
    String note(int start) {
      final y = WrappedYear(year: sample.year, days: sample.days, places: [
        for (final (i, area) in ['Bole', 'Yeka', 'Hawassa'].indexed)
          WrappedPlace(name: area, area: area, latitude: 9, longitude: 38, paid: {
            for (var j = 0; j < (i == 0 ? 17 : 3); j++) start + i * 17 + j: 10,
          }),
      ]);
      return wrappedChapters(y).singleWhere((c) => c.scene == WrappedScene.places).sentence;
    }

    expect(note(30), isNot(contains('since')));
    expect(note(31), contains('since 1 February'));
    expect(note(254), contains('Bole saw you most, on 17 days since 12 September'));
  });
  test('a distinguishing initial keeps the person and a single full stop', () {
    final y = sampleYear();
    final year = WrappedYear(
        year: y.year, days: y.days, person: WrappedPerson(name: 'Hana T.', paid: y.person!.paid));
    final text = wrappedChapters(year).singleWhere((c) => c.scene == WrappedScene.person).sentence;
    expect(text, contains('for Hana T. '));
    expect(text, isNot(contains('T..')));
  });
  test('Counts, ties, hidden amounts, unsupported and private names', () {
    final y = minimalYear();
    _check(y, wrappedChapters(y));
    final plain = wrappedChapters(y.withoutNames(), amounts: false);
    final words = plain.map((c) => c.sentence).join(' ');
    for (final text in ['Hana', 'Corner 1', '0943', '8901', 'stayed with you', 'These three']) {
      expect(words, isNot(contains(text)));
    }
    expect(words, contains('in three places.'));
    expect(words, contains('their share.'));
    expect(wrappedChapters(y).map((c) => c.sentence).join(' '), contains('CBE 0943'));
    final tie = roughYear(4);
    expect(wrappedChapters(tie).map((e) => e.sentence).join(' '),
        contains('ገበያ and Rent grew biggest.'));
    final tiny = WrappedYear(
        year: y.year,
        days: y.days,
        payGone: const [1, 1, 1, 1],
        paydays: y.paydays,
        bills: [
          for (final b in y.bills)
            WrappedBill(day: b.day, birr: b.birr, mine: b.mine, others: const {'x'})
        ]);
    final sayings = wrappedChapters(tiny).map((e) => e.sentence).join(' ');
    expect(sayings, contains('with one other person.'));
    expect(sayings, contains('lasted one day.'));
    expect(sayings, isNot(contains('stayed with you')));
  });
  test('Missing middle pages can be drawn and scrubbed in either direction', () async {
    final y = longYear();
    for (final mask in [
      2,
      5,
      9,
      17 | 8,
      18,
      20,
      33 | 128,
      64 | 512,
      2 | 128 | 512 | 1024,
      128 | 256 | 512,
      256 | 2048,
      256 | 512 | 1024 | 2048,
      ...List.generate(9, (i) => Random(3109 + i).nextInt(4096)),
    ]) {
      final variant = _route(y, mask);
      final f =
          (await prepareWrappedFilm(variant)).film(const WrappedFilmOptions(showAmounts: false));
      _check(variant, f.chapters);
      _paint(f);
      final probe = Probe(f);
      wrappedObserve(f, probe);
      for (final c in f.chapters) {
        for (final t in [
          c.start + .02,
          c.start + .19,
          c.start + .52,
          c.start + 1.14,
          c.end - .03
        ]) {
          probe.frame(t, const Size(320, 690));
        }
        probe.frame(c.stillAt, const Size(320, 690), isStill: true);
      }
      expect(probe.messages, isEmpty, reason: 'route $mask');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

void _paint(WrappedFilm film) {
  for (final c in film.chapters.skip(5).toList().reversed) {
    for (final t in [c.stillAt, c.start, c.start + .2, c.start + .69, c.end - .01]) {
      final rec = PictureRecorder();
      film.paint(Canvas(rec), const Size(360, 780), t);
      expect(film.pageColorAt(t).a, 1);
      expect(wrappedDrawCalls(film), greaterThan(0), reason: '${c.scene} at $t');
      rec.endRecording().dispose();
    }
  }
}
