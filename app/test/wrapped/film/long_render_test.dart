import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';

import '../support/odd_years.dart';
import 'long_year.dart';
import 'plates.dart';
import 'shots_test.dart' show loadFonts;

const _new = [
  WrappedScene.smallestDay,
  WrappedScene.categories,
  WrappedScene.places,
  WrappedScene.hour,
  WrappedScene.people,
  WrappedScene.shared,
  WrappedScene.accounts,
  WrappedScene.fees,
  WrappedScene.pay
];
const _ff = 'C:/Program Files/Krita (x64)/bin/ffmpeg.exe';
final _dir = Platform.environment['FILM_LONG'];
final _which = Platform.environment['LONG_SCENE'];

Future<Image> _frame(WrappedFilm f, double time, int w) async {
  final recorder = PictureRecorder();
  final h = w * 16 ~/ 9;
  f.paint(Canvas(recorder), Size(w.toDouble(), h.toDouble()), time);
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();
  return image;
}

Future<void> _still(WrappedFilm f, double t, String file, {int w = 540}) async {
  final im = await _frame(f, t, w);
  final data = await im.toByteData(format: ImageByteFormat.png);
  File('$_dir/$file.png').writeAsBytesSync(data!.buffer.asUint8List());
  im.dispose();
}

Future<void> _film(WrappedFilm f, String output, double start, double end, {int w = 540}) async {
  final p = await Process.start(_ff, [
    '-v',
    'error',
    '-f',
    'rawvideo',
    '-pix_fmt',
    'rgba',
    '-s',
    '${w}x${w * 16 ~/ 9}',
    '-r',
    '30',
    '-i',
    'pipe:0',
    '-an',
    '-c:v',
    'libopenh264',
    '-g',
    _which == 'movie' || _which == 'deliver' ? '3' : '1',
    // Constant quantization preserves the fine slits during fast camera moves.
    if (_which == 'movie' || _which == 'deliver') ...[
      '-profile:v',
      'high',
      '-rc_mode',
      'off',
      '-threads:v',
      '1',
    ] else ...[
      '-b:v',
      w == 540 ? '15M' : '4M',
    ],
    '-pix_fmt',
    'yuv420p',
    '-movflags',
    '+faststart',
    '-y',
    output
  ]);
  final errors = p.stderr.transform(utf8.decoder).join();
  for (var i = 0; i / 30 < end - start; i++) {
    final im = await _frame(f, start + i / 30, w);
    final bytes = await im.toByteData();
    p.stdin.add(bytes!.buffer.asUint8List());
    await p.stdin.flush();
    im.dispose();
  }
  await p.stdin.close();
  expect(await p.exitCode, 0, reason: await errors);
}

void main() {
  if (_dir == null) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  test('The long film, plates and motion', () async {
    await loadFonts();
    final ethiopic = Platform.environment['ETHIOPIC_FONT'];
    if (ethiopic != null) {
      final loader = FontLoader('Noto Sans Ethiopic');
      loader.addFont(File(ethiopic).readAsBytes().then((b) => ByteData.sublistView(b)));
      await loader.load();
    }
    if (_which == 'deliver') {
      for (final which in ['redesign', 'odd', 'pages', 'movie']) {
        await _render(which);
      }
    } else {
      await _render(_which);
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}

Future<void> _render(String? which) async {
  const revised = {
    WrappedScene.categories,
    WrappedScene.places,
    WrappedScene.hour,
    WrappedScene.people
  };
  if (which == 'redesign') {
    for (final (hour, count, tag) in [
      (18, 84, 'hour'),
      (9, 61, 'hour-morning'),
      (13, 70, 'hour-afternoon'),
      (22, 58, 'hour-night')
    ]) {
      final other = hour == 9;
      final y = plateYear(hour, count, other: other);
      expect((y.peakLeaves, y.peakFromHour), (count, hour - 1));
      final f = (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());
      for (final c in f.chapters.where((c) => revised.contains(c.scene))) {
        if (hour != 18 && !other && c.scene != WrappedScene.hour) continue;
        final name = switch (c.scene) {
          WrappedScene.hour => tag,
          WrappedScene.places => other ? 'places-six' : 'places',
          WrappedScene.categories => other ? 'categories-rent' : 'categories',
          _ => other ? 'people' : 'people-sample',
        };
        await _still(f, c.stillAt, 'ref-$name');
      }
    }
    return;
  }
  if (which == 'odd') {
    for (var i = 0; i < 8; i++) {
      final f = (await prepareWrappedFilm(roughYear(i))).film(const WrappedFilmOptions());
      for (final c in f.chapters.where((c) => revised.contains(c.scene))) {
        await _still(f, c.stillAt, '$i-${c.scene.name}', w: 324);
      }
    }
    return;
  }
  final f = (await prepareWrappedFilm(longYear())).film(const WrappedFilmOptions());
  if (which == 'detail' || which == 'passages') {
    for (final c in f.chapters) {
      if (which == 'detail' && c.scene == WrappedScene.smallestDay) {
        await _still(f, c.stillAt, 'smallest');
        await _film(f, '$_dir/close.mp4', c.start - .27, c.end + .78);
        for (final (tag, day) in [
          ('up', 85),
          ('down', 59),
          ('across', 120),
          ('below', 71),
          ('last', 89)
        ]) {
          final g = (await prepareWrappedFilm(travelYear(day))).film(const WrappedFilmOptions());
          final shot = g.chapters.firstWhere((v) => v.scene == c.scene);
          await _still(g, shot.stillAt, tag);
          await _film(g, '$_dir/$tag.mp4', shot.start - .27, shot.end + .65, w: 270);
        }
      }
      if (which == 'passages' && {WrappedScene.people, WrappedScene.accounts}.contains(c.scene)) {
        await _film(f, '$_dir/${c.scene.name}.mp4', c.start - .25, c.start + 2.61);
      }
    }
    return;
  }
  if (which == 'sound' || which == 'movie') {
    await writeWrappedAudio(File('$_dir/sound.wav'), f);
    if (which == 'movie') {
      await _film(f, '$_dir/silent.mp4', 0, f.seconds);
    }
    return;
  }
  if (which == 'pages') {
    for (final (i, c) in f.chapters.indexed) {
      final recorder = PictureRecorder();
      f.paintPage(Canvas(recorder), const Size(540, 960), c);
      final pic = recorder.endRecording();
      final im = await pic.toImage(540, 960);
      final data = await im.toByteData(format: ImageByteFormat.png);
      File('$_dir/page$i.png').writeAsBytesSync(data!.buffer.asUint8List());
      im.dispose();
      pic.dispose();
    }
    return;
  }
  if (which == 'timing') {
    final old = (await prepareWrappedFilm(sampleYear())).film(const WrappedFilmOptions());
    final results = StringBuffer();
    void measure(WrappedFilm f, String label, double start, double end) {
      final frames = ((end - start) * 60).round();
      for (var trial = -1; trial < 3; trial++) {
        final samples = <int>[];
        for (var i = 0; i < frames; i += trial < 0 ? 4 : 1) {
          final r = PictureRecorder(), c = Canvas(r);
          final tick = Stopwatch()..start();
          f.paint(c, const Size(540, 960), start + i / 60);
          tick.stop();
          samples.add(tick.elapsedMicroseconds);
          r.endRecording().dispose();
        }
        if (trial >= 0) {
          samples.sort();
          results.writeln(
              '$label $trial ${samples[samples.length ~/ 2]} ${samples[(samples.length * .99).floor()]} ${samples.last}');
        }
      }
    }

    measure(old, 'original', 0, old.seconds);
    for (final ch in f.chapters.where((c) =>
        _new.contains(c.scene) ||
        c.scene == WrappedScene.person ||
        c.scene == WrappedScene.stayed)) {
      measure(f, ch.scene.name, ch.start, ch.end);
    }
    File('$_dir/timing.txt').writeAsStringSync(results.toString());
    return;
  }
  WrappedChapter chapter(WrappedScene scene) => f.chapters.firstWhere((c) => c.scene == scene);
  final log = StringBuffer();
  for (final c in f.chapters) {
    log.writeln('${c.scene.name} ${c.start} ${c.end} ${c.stillAt} ${c.sentence}');
  }
  File('$_dir/cuts.txt').writeAsStringSync(log.toString());
  for (final scene in _new) {
    if (which != null && which != scene.name && which != 'all') continue;
    final c = chapter(scene);
    await _still(f, c.stillAt, scene.name);
    if (which == scene.name || which == 'all') {
      await _film(f, '$_dir/${scene.name}.mp4', c.start, c.end, w: 270);
    }
  }
  if (which == 'late') {
    await _film(f, '$_dir/late.mp4', chapter(WrappedScene.person).end - 1, f.seconds, w: 270);
  }
}
