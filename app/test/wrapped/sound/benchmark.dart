// Run this test explicitly to measure the full asset-to-WAV path in a fresh VM.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_soundtrack.dart';

class _Film extends Fake implements WrappedFilm {
  _Film(this.barsToLastPage);

  @override
  final int barsToLastPage;
  @override
  double get seconds => 58.3 + (barsToLastPage - 21) * barSeconds;
  @override
  late final chapters = [
    const WrappedChapter(
        scene: WrappedScene.person,
        start: 27 * barSeconds,
        end: 30 * barSeconds,
        stillAt: 28 * barSeconds,
        sentence: '')
  ];
  @override
  late final cues = [
    for (var i = 0; i * .3 < seconds; i++)
      WrappedCue(
          at: i * .3,
          kind: WrappedCueKind.values[i % 3],
          notes: const [58, 65, 70],
          level: -9,
          pan: .25)
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('mix wall time and peak growth of the process working set', () async {
    const bars = int.fromEnvironment('BARS', defaultValue: 21);
    final film = _Film(bars);
    final folder = await Directory.systemTemp.createTemp('wrapped-bench-');
    addTearDown(() => folder.delete(recursive: true));
    final wav = File('${folder.path}/bench.wav');
    final timings = <int>[];
    final base = ProcessInfo.currentRss;
    var peak = base;
    final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
      peak = math.max(peak, ProcessInfo.currentRss);
    });
    addTearDown(timer.cancel);
    for (var i = 0; i < 6; i++) {
      final watch = Stopwatch()..start();
      await writeWrappedAudio(wav, film);
      watch.stop();
      peak = math.max(peak, ProcessInfo.currentRss);
      if (i == 0) {
        stdout.writeln('RESULT cold ${watch.elapsedMilliseconds} ms, '
            'RSS +${peak - base} bytes, WAV ${wav.lengthSync()} bytes');
        timer.cancel();
      } else {
        timings.add(watch.elapsedMicroseconds);
      }
    }
    timings.sort();
    stdout.writeln(
        'RESULT $bars bars, ${film.seconds} s, ${film.cues.length} taps, '
        'warm us $timings, ${timings[2] / 1000 / film.seconds} ms/s');
  });
}
