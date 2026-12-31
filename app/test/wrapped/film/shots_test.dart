import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import '../support/odd_years.dart';

Future<void> loadFonts() async {
  for (final e in {
    'WrappedFell': ['Fell', 'FellI'],
    'WrappedCaveat': ['Caveat-Regular', 'Caveat-Bold']
  }.entries) {
    final font = FontLoader(e.key);
    for (final f in e.value) {
      font.addFont(rootBundle.load('assets/wrapped/fonts/$f.ttf'));
    }
    await font.load();
  }
}

void main() {
  final dir = Platform.environment['WRAPPED_SHOTS'];
  if (dir == null || dir.isEmpty) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Render review frames', () async {
    await loadFonts();
    Directory(dir).createSync(recursive: true);
    final calls = <int>[];
    Future<void> sheet(String name, int columns, List<String> files, {int width = 216}) async {
      final h = (width * 16 / 9).round(), rows = (files.length / columns).ceil();
      final rec = PictureRecorder(), canvas = Canvas(rec);
      canvas.drawColor(const Color(0xff292827), BlendMode.src);
      for (final (i, file) in files.indexed) {
        final codec = await instantiateImageCodec(File('$dir/$file.png').readAsBytesSync(),
            targetWidth: width);
        final image = (await codec.getNextFrame()).image;
        final x = (i % columns) * (width + 4.0), y = (i ~/ columns) * (h + 23.0);
        final label = (ParagraphBuilder(ParagraphStyle(fontFamily: 'WrappedFell', fontSize: 15))
              ..addText(file))
            .build()
          ..layout(ParagraphConstraints(width: width.toDouble()));
        canvas.drawParagraph(label, Offset(x, y));
        canvas.drawImage(image, Offset(x, y + 19), Paint());
        image.dispose();
        codec.dispose();
        label.dispose();
      }
      final pic = rec.endRecording();
      final image = await pic.toImage(columns * (width + 4), rows * (h + 23));
      final data = await image.toByteData(format: ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
      pic.dispose();
    }

    Future<void> save(WrappedFilm film, String file, double time,
        {int width = 270, bool cover = false}) async {
      final rec = PictureRecorder(), size = Size(width.toDouble(), width * 16 / 9);
      final canvas = Canvas(rec);
      if (cover) {
        film.paintCover(canvas, size);
      } else {
        film.paint(canvas, size, time);
      }
      final pic = rec.endRecording();
      final img = await pic.toImage(width, size.height.round());
      final data = await img.toByteData(format: ImageByteFormat.png);
      File('$dir/$file.png').writeAsBytesSync(data!.buffer.asUint8List());
      img.dispose();
      pic.dispose();
    }

    Future<WrappedFilm> make(WrappedYear y) async =>
        (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
    final year = sampleYear();
    final film = await make(year);
    for (var i = 0; i < 117; i++) {
      await save(film, 'sample-$i', i / 2, width: 540);
    }
    for (var i = 0; i < (film.seconds * 60).round(); i++) {
      final rec = PictureRecorder();
      film.paint(Canvas(rec), const Size(540, 960), i / 60);
      rec.endRecording().dispose();
      calls.add(wrappedDrawCalls(film));
    }
    await sheet('sample', 9, List.generate(117, (i) => 'sample-$i'), width: 180);
    calls.sort();
    File('$dir/calls.txt').writeAsStringSync('${calls[calls.length ~/ 2]} ${calls.last}');
    await save(film, 'cover', film.seconds, width: 1080, cover: true);
    final odd = oddYears();
    final labels = [
      '20 leaves',
      '365 leaves',
      'since October 20',
      'biggest in first week',
      '600000',
      'open loan',
      'weekly pay',
      '90 days'
    ];
    File('$dir/labels.txt').writeAsStringSync(labels.join('\n'));
    for (final (i, label) in labels.indexed) {
      final q = await make(odd[label]!);
      for (final (j, t) in [13.08, 18.8, 24.9, 28.6, 35.8, 41.4, 46.0, 49.8, 52.1, 58.0].indexed) {
        await save(q, 'odd-$i-$j', t);
      }
    }
    for (var i = 0; i < 4; i++) {
      await sheet('odd-sheet-$i', 5, [
        for (final j in [2 * i, 2 * i + 1])
          for (var k = 0; k < 10; k++) 'odd-$j-$k'
      ]);
    }
    final short = await make(odd['none']!);
    for (final (i, t) in [
      1.5,
      3.0,
      5.8,
      8.5,
      11.0,
      12.8,
      14.0,
      16.0,
      18.8,
      21.1,
      24.9,
      28.6,
      30.4,
      31.2,
      32.6,
      35.0
    ].indexed) {
      await save(short, 'short-$i', t);
    }
    await sheet('short', 4, List.generate(16, (i) => 'short-$i'));
    final next = <String>[];
    for (final kind in ['person + income', 'person', 'income', 'loans']) {
      final q = await make(odd[kind]!);
      final start = q.chapters[kind.startsWith('person') ? 6 : 5].start;
      for (var j = 0; j < 10; j++) {
        final id = 'join-${next.length}';
        await save(q, id, start + j * .25);
        next.add(id);
      }
    }
    await sheet('joins', 10, next, width: 164);
    final drop = await make(odd['quiet January 1']!);
    for (var i = 0; i <= 45; i++) {
      await save(drop, 'drop-$i', 12.45 + i / 60, width: 243);
    }
    await sheet('drop', 8, List.generate(46, (i) => 'drop-$i'));
    final names =
        'Hana Meron Bethlehem Eyob Dawit Tigist Abebe Kidus Meseret Al Christopher'.split(' ');
    for (final name in names) {
      final y = WrappedYear(
          year: year.year,
          days: year.days,
          person: WrappedPerson(name: name, paid: year.person!.paid));
      await save(await make(y), 'name-$name', 35.75, width: 450);
    }
    await sheet('names', 4, [for (final name in names) 'name-$name']);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
