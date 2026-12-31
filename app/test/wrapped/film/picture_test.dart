import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import '../support/odd_years.dart';
import 'shots_test.dart' show loadFonts;

// Six columns of 180 x 320 pictures, rendered by Small Marks 03 before video compression.
// Only 21 and 22.5 seconds are this film's own: there the months roll up on their way.
const _times = <double>[
  0,
  1.5,
  4,
  7.5,
  10.5,
  13,
  14,
  16,
  18.5,
  21,
  22.5,
  25,
  28.5,
  32,
  34.5,
  36,
  39.5,
  41,
  43,
  46,
  49.5,
  52,
  55,
  57.5
];

Future<Uint8List> _pixels(Image image) async {
  final bytes = await image.toByteData();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<Uint8List> _fixture(String file) async {
  final codec = await instantiateImageCodec(File('test/wrapped/film/$file.png').readAsBytesSync());
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  return _pixels(image);
}

Future<Uint8List> _draw(WrappedFilm film, double t) async {
  final recorder = PictureRecorder();
  film.paint(Canvas(recorder)..scale(3), const Size(180, 320), t);
  final picture = recorder.endRecording();
  final image = await picture.toImage(540, 960);
  picture.dispose();
  return _pixels(image);
}

// Average the same nine samples per pixel as the reference. A missing mark
// matters even when its ink accounts for less than 0.1% of the picture.
String? _difference(Uint8List approved, Uint8List actual, double t) {
  final index = _times.indexOf(t);
  final offset = (index ~/ 6 * 320 * 1080 + index % 6 * 180) * 4;
  final sums = Int32List(181 * 321);
  for (var y = 0; y < 320; y++) {
    var row = 0;
    for (var x = 0; x < 180; x++) {
      final pixel = (y * 3 * 540 + x * 3) * 4;
      final ref = offset + (y * 1080 + x) * 4;
      var error = 0;
      for (var c = 0; c < 3; c++) {
        var sum = 0;
        for (var j = pixel + c; j < pixel + 3 * 2160; j += 2160) {
          sum += actual[j] + actual[j + 4] + actual[j + 8];
        }
        error = math.max(error, ((sum + 4) ~/ 9 - approved[ref + c]).abs());
      }
      // The app leaves out the teaching notes and uses dates instead of holidays.
      final note = t == 10.5 && x >= 52 && x < 108 && y >= 148 && y < 181;
      final dates = t == 25 && x >= 124 && x < 177 && y > 48 && y < 151;
      if (!note && !dates) row += math.max(0, error - 12);
      sums[(y + 1) * 181 + x + 1] = sums[y * 181 + x + 1] + row;
    }
  }
  // Overlapping squares keep an amount from escaping between tiles. Font
  // hinting is more visible in the titles than in the drawing.
  for (var y = 0; y <= 308; y += 4) {
    for (var x = 0; x <= 168; x += 4) {
      final a = y * 181 + x, b = a + 12 * 181;
      final loss = sums[b + 12] - sums[b] - sums[a + 12] + sums[a];
      final limit = y >= 208
          ? 3800
          : t == 43
              ? 3300
              : 2100;
      if (loss > limit) return '$t s, tile ($x, $y), difference $loss exceeds $limit';
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WrappedFilm film;
  late Uint8List approved;
  setUpAll(() async {
    await loadFonts();
    film = (await prepareWrappedFilm(sampleYear())).film(const WrappedFilmOptions());
    approved = await _fixture('approved');
  });

  test('Paint matches 24 approved pictures across all nine scenes', () async {
    final failures = <String>[];
    for (final t in _times) {
      final issue = _difference(approved, await _draw(film, t), t);
      if (issue != null) failures.add(issue);
    }
    expect(failures, isEmpty);
  });

  test('A hidden sum draws the same sprig for different digit counts', () async {
    Future<Uint8List> sprig(double daily) async {
      final plan = await prepareWrappedFilm(WrappedYear(year: 2026, days: [
        for (var i = 0; i < 365; i++)
          WrappedDay(date: DateTime(2026, 1, i + 1), spent: i.isOdd ? daily : 0),
      ]));
      final hidden = plan.film(const WrappedFilmOptions(showAmounts: false));
      final at = hidden.chapters.singleWhere((c) => c.scene == WrappedScene.run).stillAt;
      // First show the amount, then hide it at exactly the same instant.
      await _draw(plan.film(const WrappedFilmOptions()), at);
      final pixels = await _draw(hidden, at);
      final ink = BytesBuilder();
      for (var y = 778; y < 811; y++) {
        final start = (y * 540 + 32) * 4;
        ink.add(Uint8List.sublistView(pixels, start, start + 92 * 4));
      }
      return ink.toBytes();
    }

    final small = await sprig(1);
    expect(small.toSet().length, greaterThan(10), reason: 'The sprig must be visible');
    expect(await sprig(123456), orderedEquals(small));
  });

  test('One missing amount, one tiny flower or one cleared ring each fails the comparison',
      () async {
    // Three local crops of the previous broken render, in the same order.
    final patches = await _fixture('regressions');
    for (final (i, (t, x, y)) in [(41.0, 18, 390), (49.5, 195, 255), (57.5, 147, 144)].indexed) {
      final pixels = await _draw(film, t);
      expect(_difference(approved, pixels, t), isNull);
      for (var j = 0; j < 60; j++) {
        if (i == 0 && (j < 15 || j >= 42)) continue;
        final start = ((y + j) * 540 + x) * 4;
        pixels.setRange(start, start + (i == 0 ? 45 : 60) * 4, patches, (j * 180 + i * 60) * 4);
      }
      expect(_difference(approved, pixels, t), isNotNull, reason: '$t s');
    }
  });
}
