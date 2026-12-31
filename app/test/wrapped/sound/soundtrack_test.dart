import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/sound/arrangement.dart';
import 'package:totals/_redesign/wrapped/sound/levels.dart';
import 'package:totals/_redesign/wrapped/sound/qoa.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_cache.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_soundtrack.dart';

ByteData asset(String name) =>
    ByteData.sublistView(File('assets/wrapped/sounds/$name').readAsBytesSync());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all release assets load and their credits appear once', () async {
    for (final file in [
      'sounds/song.qoa',
      'sounds/count.wav',
      'sounds/select.wav',
      'sounds/smile-totals-edit.wav',
      'fonts/Fell.ttf',
      'fonts/FellI.ttf',
      'fonts/Caveat-Regular.ttf',
      'fonts/Caveat-Bold.ttf',
    ]) {
      final data = await rootBundle.load('assets/wrapped/$file');
      expect(data.lengthInBytes, greaterThan(0), reason: file);
    }
    registerWrappedLicenses();
    registerWrappedLicenses();
    final credits = await LicenseRegistry.licenses
        .where((entry) =>
            entry.packages.any((name) => name.startsWith('Wrapped ')))
        .toList();
    expect(credits, hasLength(4));
    final text = credits
        .expand((entry) => entry.paragraphs)
        .map((p) => p.text)
        .join(' ');
    expect(text, contains('HoliznaCC0'));
    expect(text, contains('Igino Marini'));
    expect(text, contains('Caveat Project Authors'));
    expect(text, contains('EMS Delight'));
    expect(text, contains('SIL OPEN FONT LICENSE'));
  });

  test('the cache discards old mixes and pictures without touching other files',
      () async {
    final folder = await Directory.systemTemp.createTemp('totals-wrapped-');
    addTearDown(() => folder.delete(recursive: true));
    for (final name in [
      'wrapped-123.wav',
      'Totals-2025-456.png',
      'Totals-receipt.png',
      'wrapped-note.wav'
    ]) {
      await File('${folder.path}/$name').create();
    }
    final wav = await WrappedCache.audio.next(folder);
    await wav.create();
    final picture = await WrappedCache.picture.next(folder);
    expect(picture.uri.pathSegments.last, 'Totals-Wrapped.png');
    await picture.create();
    expect(
        folder.listSync().map((file) => file.uri.pathSegments.last),
        unorderedEquals([
          wav.uri.pathSegments.last,
          picture.uri.pathSegments.last,
          'Totals-receipt.png',
          'wrapped-note.wav'
        ]));
    await WrappedCache.audio.next(folder);
    expect(await wav.exists(), isFalse);
    expect(await picture.exists(), isTrue);
  });

  test('QOA short frame, both channels, signed residuals and LMS feedback', () {
    final frame = ByteData(64)
      ..setUint32(0, 0x716f6166)
      ..setUint32(4, 5)
      ..setUint32(8, 0x02007d00)
      ..setUint16(12, 5)
      ..setUint16(14, 56)
      ..setInt16(30, 8192)
      ..setUint64(48, 0x0053800000000000)
      ..setUint64(56, 0x1fffffffffffffff);
    // Left codes 0, 1, 2, 3, 4. Right code 7 at scale 1.
    expect(decodeSong(frame), [1, -49, 0, -49, 2, -49, -2, -49, 2, -49]);
    frame.setUint16(14, 55);
    expect(() => decodeSong(frame), throwsFormatException);
  });

  test('bundled taps, real song, stereo master and WAV duration', () {
    final source = asset('song.qoa');
    expect(source.lengthInBytes, lessThanOrEqualTo(2600000));
    final song = decodeSong(source);
    // Independent FFmpeg decode spanning the first QOA frame boundary.
    expect(song.sublist(10230, 10246), [
      5478,
      2617,
      5676,
      2886,
      5718,
      3085,
      5709,
      3279,
      5714,
      3512,
      5812,
      3726,
      5944,
      4000,
      6127,
      4343,
    ]);
    expect(song.any((v) => v.abs() >= 32767), isFalse);
    final samples = {
      for (final (i, file) in ['select', 'count', 'smile-totals-edit'].indexed)
        WrappedCueKind.values[i]:
            tapSample(asset('$file.wav'), WrappedCueKind.values[i]),
    };
    expect(samples[WrappedCueKind.note]!.length, 2688);
    final pcm = Int16List(2 * (92.7 * 60 / 95.4 * sampleRate).round());
    var offset = 0;
    wrappedSoundtrack(
        write: (block) {
          pcm.setAll(offset, block);
          offset += block.length;
        },
        song: song,
        samples: samples,
        cues: [
          for (var i = 0; i < 180; i++)
            WrappedCue(
                at: i * .3,
                kind: WrappedCueKind.values[i % 3],
                notes: const [58, 65, 70],
                level: -9,
                pan: .25)
        ],
        barsToLastPage: 21,
        seconds: 92.7 * 60 / 95.4);
    final wav = ByteData.sublistView(waveHeader(pcm.lengthInBytes));
    expect(wav.getUint32(40, Endian.little), pcm.lengthInBytes);
    expect(wav.getUint32(24, Endian.little), sampleRate);
    expect(offset, pcm.length);
    final normalized = Float32List(pcm.length);
    var peak = 0;
    for (var i = 0; i < pcm.length; i++) {
      normalized[i] = pcm[i] / 32768;
      peak = math.max(peak, pcm[i].abs());
    }
    expect(peak, inInclusiveRange(16000, 26331));
    expect(integratedLoudness(normalized), closeTo(-14.2, .4));
  });

  for (final bars in [21, 18, 14, 13, 12, 10]) {
    test('drums from five to $bars and an exact beat after the join', () {
      int frame(double n) => (n * barSeconds * sampleRate).round();
      final song = Int16List(2 * frame(24));
      song.fillRange(2 * frame(5), 2 * frame(21), 8000);
      final end = frame(bars + 2.0);
      final mix = Float32List(end * 2);
      SongCut(song, bars, end).read(mix, 0, end);
      expect(mix[frame(5) * 2 - 1], 0);
      expect(mix[frame(5) * 2], greaterThan(0));
      expect(mix[frame(bars.toDouble()) * 2 - 1], greaterThan(0));
      expect(mix[frame(bars.toDouble()) * 2], 0);
      final at = barSeconds * (bars + .25);
      final pcm = Int16List(2 * end);
      var offset = 0;
      wrappedSoundtrack(
          write: (block) {
            pcm.setAll(offset, block);
            offset += block.length;
          },
          song: song,
          samples: {
            WrappedCueKind.tick: Float32List.fromList([1, 0, 0, 0, 0])
          },
          cues: [
            WrappedCue(at: at, kind: WrappedCueKind.tick, level: -12, pan: -1)
          ],
          barsToLastPage: bars,
          seconds: barSeconds * (bars + 2));
      expect(offset, pcm.length);
      final onset = ((at - .004) * sampleRate).round() * 2;
      expect(pcm[onset - 2], 0);
      expect(pcm[onset], greaterThan(0));
      expect(pcm[onset + 1], 0);
    });
  }
}
