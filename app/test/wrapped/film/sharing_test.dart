import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import '../support/odd_years.dart';
import 'long_year.dart';
import 'probe.dart';
import 'shots_test.dart' show loadFonts;

Future<Uint8List> _share(WrappedFilm film, WrappedChapter? chapter) async {
  final rec = PictureRecorder();
  final canvas = Canvas(rec);
  const size = Size(270, 480);
  if (chapter == null) {
    film.paintCover(canvas, size);
  } else {
    film.paintPage(canvas, size, chapter);
  }
  final pic = rec.endRecording();
  final im = await pic.toImage(270, 480);
  final bytes = await im.toByteData();
  im.dispose();
  pic.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  test('The name still is the original drawing after the clock', () async {
    final original = (await prepareWrappedFilm(sampleYear())).film(const WrappedFilmOptions());
    final extended = (await prepareWrappedFilm(longYear())).film(const WrappedFilmOptions());
    WrappedChapter name(WrappedFilm f) =>
        f.chapters.singleWhere((c) => c.scene == WrappedScene.person);
    final originalImage = await _share(original, name(original));
    final extendedImage = await _share(extended, name(extended));
    // The final leaves still rock very slightly in the direction they arrived from.
    // Compare the ink on the two drawings, giving each edge one pixel of play.
    int lostInk(Uint8List before, Uint8List after) {
      var lost = 0;
      for (var i = 4 * 271; i < before.length - 4 * 271; i += 4) {
        if (before[i] < 150 || after[i] >= 110) continue;
        var adjacent = false;
        for (final offset in const [-271, -270, -269, -1, 1, 269, 270, 271]) {
          if (after[i + 4 * offset] >= 110) adjacent = true;
        }
        if (!adjacent) lost++;
      }
      return lost;
    }

    expect(lostInk(originalImage, extendedImage), lessThan(12));
    expect(lostInk(extendedImage, originalImage), lessThan(12));
  });
  test('Every shared picture is signed and independent of the playback amount switch', () async {
    for (final year in [longYear(), roughYear(0)]) {
      final plan = await prepareWrappedFilm(year);
      final visible = plan.film(const WrappedFilmOptions());
      final private = plan.film(const WrappedFilmOptions(showAmounts: false));
      final probe = Probe(visible);
      wrappedObserve(visible, probe);
      for (final (i, c) in visible.chapters.indexed) {
        probe.words.clear();
        final frame = await _share(visible, c);
        final plain = await _share(private, private.chapters[i]);
        expect(listEquals(frame, plain), isTrue, reason: c.scene.name);
        final words = probe.words.map((v) => v.$1).join().replaceAll('telebirr', '');
        if (c.scene != WrappedScene.firstWeek) expect(words, isNot(contains('birr')));
        for (final account in year.accounts) {
          if (account.ending != null) expect(words, isNot(contains(account.ending!)));
        }
        expect(words.contains('Wrapped'),
            !{WrappedScene.biggestDay, WrappedScene.smallestDay}.contains(c.scene));
        // Count actual ink in the Totals lockup, even when the year gives way.
        var pixels = 0;
        for (var y = 20; y < 36; y++) {
          for (var x = 16; x < 78; x++) {
            final k = 4 * (y * 270 + x);
            if ((frame[k] - frame[0]).abs() + (frame[k + 1] - frame[1]).abs() > 80) pixels++;
          }
        }
        expect(pixels, greaterThan(110), reason: c.scene.name);
        if (c.scene == WrappedScene.lastPage) {
          expect(listEquals(frame, await _share(visible, null)), isTrue);
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
