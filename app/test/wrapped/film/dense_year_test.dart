import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import 'long_year.dart';
import 'probe.dart';
import 'shots_test.dart' show loadFonts;

WrappedYear _dense(int count, {int guests = 3}) {
  final year = longYear();
  return WrappedYear(
    year: year.year,
    days: year.days,
    categories: year.categories,
    places: year.places,
    people: year.people,
    paydays: year.paydays,
    openedAt: year.openedAt,
    accounts: year.accounts,
    loans: year.loans,
    bills: [
      for (var i = 0; i < count; i++)
        WrappedBill(
          day: i % year.days.length,
          birr: 400 + (i % 23) * 4.0,
          mine: 100 + (i % 23).toDouble(),
          others: {for (var j = 1; j < guests; j++) 'guest$j', 'guest${guests + i % 14}'},
        )
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  for (final (bills, guests, leaves) in [(365, 3, 365 * 4), (550, 29, 366 * 6)]) {
    test('Shared scene for $bills bills keeps exact totals and reuses settled shapes', () async {
      final year = _dense(bills, guests: guests);
      final plan = await prepareWrappedFilm(year);
      final film = plan.film(const WrappedFilmOptions());
      final scene = film.chapters.singleWhere((c) => c.scene == WrappedScene.shared);
      final share = year.bills.fold<double>(0, (a, b) => a + b.mine).round();
      expect(scene.sentence.replaceAll(',', ''),
          'You shared $bills bills with ${guests + 13} friends. your part: $share birr');
      final hidden = plan.film(const WrappedFilmOptions(showAmounts: false));
      expect(hidden.chapters.singleWhere((c) => c.scene == WrappedScene.shared).sentence,
          'You shared $bills bills with ${guests + 13} friends.');

      const size = Size(390, 844);
      final recorder = PictureRecorder();
      film.paint(Canvas(recorder), size, scene.stillAt);
      recorder.endRecording().dispose();
      expect(wrappedShapeCount(film), greaterThanOrEqualTo(3 * leaves));
      expect(wrappedDrawCalls(film), lessThan(300));
      final probe = Probe(film);
      wrappedObserve(film, probe);
      probe.frame(scene.stillAt, size, isStill: true);
      expect(probe.current.keys.where((m) => m.$1 == 'clover'), hasLength(leaves));
      expect(probe.words.map((w) => w.$1).join(), contains('$bills'));
      expect(probe.messages, isEmpty);
    });
  }

  if (Platform.environment['WRAPPED_BENCH'] != null) {
    test('Record the shared bill scene at 60 frames per second', () async {
      for (final count in [23, 225, 365]) {
        final year = _dense(count);
        final timer = Stopwatch()..start();
        final plan = await prepareWrappedFilm(year);
        final preparation = timer.elapsedMilliseconds;
        final film = plan.film(const WrappedFilmOptions());
        final scene = film.chapters.singleWhere((c) => c.scene == WrappedScene.shared);
        final dir = Platform.environment['WRAPPED_SHOTS'];
        if (dir != null && dir.isNotEmpty) {
          Directory(dir).createSync(recursive: true);
          final recorder = PictureRecorder();
          film.paint(Canvas(recorder), const Size(390, 844), scene.stillAt);
          final pic = recorder.endRecording();
          final image = await pic.toImage(390, 844);
          final bytes = await image.toByteData(format: ImageByteFormat.png);
          File('$dir/shared-$count.png').writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
          pic.dispose();
        }
        final times = <int>[];
        var draws = 0;
        for (var frame = 0; scene.start + frame / 60 < scene.end; frame++) {
          final recorder = PictureRecorder();
          final canvas = Canvas(recorder);
          timer.reset();
          film.paint(canvas, const Size(390, 844), scene.start + frame / 60);
          times.add(timer.elapsedMicroseconds);
          draws += wrappedDrawCalls(film);
          recorder.endRecording().dispose();
        }
        times.sort();
        stdout.writeln('RESULT bills=$count prep=${preparation}ms '
            'draws=$draws p50=${times[times.length ~/ 2]}us '
            'p95=${times[times.length * 95 ~/ 100]}us '
            'max=${times.last}us above16ms=${times.where((t) => t > 16666).length}');
      }
    }, timeout: const Timeout(Duration(minutes: 4)));
  }
}
