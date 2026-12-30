import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart' show EdgeInsets;
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import '../support/odd_years.dart';
import 'shots_test.dart' show loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  final batch = int.tryParse(Platform.environment['WRAPPED_STRESS'] ?? '');
  if (batch != null) {
    test('Quarter-second sweep, batch $batch', () async {
      final years = batch < 0
          ? oddYears()
          : {for (var i = batch * 25; i < (batch + 1) * 25; i++) 'random $i': randomYear(i)};
      for (final entry in years.entries) {
        await sweep(entry.value, entry.key);
      }
    }, timeout: const Timeout(Duration(minutes: 4)));
    return;
  }
  test('Full film, private playback and cover', () async {
    final y = sampleYear();
    final p = await prepareWrappedFilm(y);
    final film = p.film(const WrappedFilmOptions());
    expect(film.year, same(y));
    checkMarks(film);
    expect(film.chapters.map((e) => e.scene), const [
      WrappedScene.opening,
      WrappedScene.firstWeek,
      WrappedScene.run,
      WrappedScene.months,
      WrappedScene.biggestDay,
      WrappedScene.person,
      WrappedScene.loans,
      WrappedScene.income,
      WrappedScene.lastPage
    ]);
    expect(film.barsToLastPage, 21);
    expect(film.seconds, 58.3);
    final plain = p.film(const WrappedFilmOptions(showAmounts: false));
    final words = plain.chapters.map((e) => e.sentence).join(' ');
    expect(words, contains('Some of it stayed with you.'));
    for (final amount in [
      '561,900',
      '74,300',
      '38,500',
      '46,800',
      '18,500',
      '684,200',
      '122,300'
    ]) {
      expect(words, isNot(contains(amount)));
    }
    expect(plain.cues, same(film.cues));
    expect(film.pulses.length, inInclusiveRange(8, 12));
    for (final size in const [Size(320, 568), Size(440, 1000), Size(1000, 440)]) {
      final rec = PictureRecorder(), canvas = Canvas(rec);
      plain.paintCover(canvas, size);
      plain.paint(canvas, size, 30.25);
      rec.endRecording().dispose();
    }
  });
  test('The year unwinds from a point into the first picture', () async {
    final p = await prepareWrappedFilm(sampleYear());
    const size = Size(390, 844);
    final film = p.film(const WrappedFilmOptions(insets: EdgeInsets.only(top: 70, bottom: 20)));
    Future<Uint8List> picture(void Function(Canvas) paint) async {
      final rec = PictureRecorder();
      paint(Canvas(rec));
      final image = await rec.endRecording().toImage(390, 844);
      final bytes = Uint8List.sublistView((await image.toByteData())!);
      image.dispose();
      return bytes;
    }

    Future<Uint8List> lead(double k) =>
        picture((canvas) => film.paintLead(canvas, size, const Offset(195, 400), k));
    final first = await picture((canvas) => film.paint(canvas, size, 0));
    expect(await lead(1), first);
    // At first there is nothing on the page, not even the title.
    expect((await lead(0)).buffer.asUint32List().toSet(), hasLength(1));
    expect(await lead(.5), isNot(first));
  });
  test('Short year with no optional scenes', () async {
    await sweep(oddYears()['none']!, 'none');
  });
  test('No unrenderable names or unreturned loan scene', () async {
    final y = oddYears()['since October 20']!;
    final modified = WrappedYear(
        year: y.year,
        days: y.days,
        person: WrappedPerson(name: 'ሐና', paid: y.person!.paid),
        loans: const [WrappedLoan(birr: 100, lentOn: 0), WrappedLoan(birr: 200, lentOn: 1)]);
    final f =
        (await prepareWrappedFilm(modified)).film(const WrappedFilmOptions(showAmounts: false));
    expect(f.barsToLastPage, 15);
    expect(f.chapters.map((c) => c.scene), isNot(contains(WrappedScene.person)));
    expect(f.chapters[2].sentence, contains('since 20 October'));
    expect(f.chapters[f.chapters.length - 2].sentence, contains('a flower opened.'));
  });
}

Future<void> sweep(WrappedYear y, String label) async {
  final p = await prepareWrappedFilm(y);
  final f = p.film(const WrappedFilmOptions());
  checkMarks(f);
  final scenes = f.chapters.map((e) => e.scene).toList();
  final loan = y.loans.length > 1 && y.loansBack > 0, income = y.cameIn > 0;
  expect(scenes.contains(WrappedScene.loans), loan, reason: label);
  expect(scenes.contains(WrappedScene.person), y.person != null, reason: label);
  expect(scenes.contains(WrappedScene.income), income, reason: label);
  final beats = 48 +
      (scenes.contains(WrappedScene.smallestDay) ? 8 : 0) +
      (y.categories.isNotEmpty ? 12 : 0) +
      (y.places.isNotEmpty ? 16 : 0) +
      (y.openedAt.isNotEmpty ? 12 : 0) +
      (y.person != null ? 12 : 0) +
      (y.people.isNotEmpty ? 12 : 0) +
      (y.bills.isNotEmpty ? 12 : 0) +
      (loan ? 14 : 0) +
      (y.accounts.isNotEmpty ? 10 : 0) +
      (y.fees > 0 ? 8 : 0) +
      (!income
          ? 0
          : y.payGone.isEmpty
              ? 10
              : y.hasStayed
                  ? 20
                  : 14);
  expect(f.barsToLastPage, (beats / 4).ceil());
  expect(f.chapters.last.start, closeTo(f.barsToLastPage * 4 * 60 / 95.4, .001));
  expect(f.chapters.last.end, f.seconds);
  var time = 0.0;
  for (final chapter in f.chapters) {
    expect(chapter.start, time);
    expect(chapter.stillAt, inInclusiveRange(chapter.start, chapter.end));
    expect(chapter.sentence, isNotEmpty);
    time = chapter.end;
  }
  final words = f.chapters.map((c) => c.sentence).join(' ');
  if (y.leaves != y.days.length) expect(words, contains('${y.leaves} days grew a leaf.'));
  if (y.quietDays != 0) expect(words, contains('${y.quietDays} stayed quiet.'));
  if (y.person != null) expect(words, contains('for ${y.person!.name}.'));
  expect(f.cues.map((c) => c.at), orderedEquals(f.cues.map((c) => c.at).toList()..sort()));
  expect(f.cues.every((c) => c.at >= 0 && c.at <= f.seconds && c.pan.abs() <= 1), isTrue);
  for (var i = 0; i / 4 <= f.seconds; i++) {
    final rec = PictureRecorder();
    f.paint(Canvas(rec), const Size(540, 960), i / 4);
    rec.endRecording().dispose();
    if (wrappedDrawCalls(f) < 2) fail('Empty picture at ${i / 4} in $label');
    final points = wrappedCoordinates(f, i / 4);
    if (points.any((x) => !x.isFinite)) fail('Non-finite coordinate in $label');
  }
}

void checkMarks(WrappedFilm film) {
  final y = film.year, m = wrappedMarks(film);
  expect(m.leaves, y.leaves);
  expect(m.quiet, y.quietDays);
  expect(m.unknown, y.days.where((d) => !d.isKnown).length);
  expect(m.named, y.person?.paid.length ?? 0);
  final lending = y.loans.length >= 2 && y.loansBack > 0;
  expect(m.rings, lending ? y.loans.length : 0);
  expect(m.back, lending ? y.loansBack : 0);
  final monthly = y.days.where((d) => d.cameIn > 0).map((d) => d.date.month).toSet();
  final payMonths = y.paydays.map((i) => y.days[i].date.month).toSet();
  expect(m.blooms, payMonths.length >= 3 ? y.paydays.length : monthly.length);
}
