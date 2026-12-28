import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/sound/arrangement.dart';
import 'package:totals/_redesign/wrapped/sound/levels.dart';
import 'package:totals/_redesign/wrapped/sound/qoa.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_cache.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_soundtrack.dart';

import '../player/fixture.dart';

int _frame(num bar) => (bar * barSeconds * sampleRate).round();

class _Film extends Fake implements WrappedFilm {
  _Film(this.barsToLastPage, this.chapters);

  @override
  final int barsToLastPage;
  @override
  final List<WrappedChapter> chapters;
  @override
  double get seconds => 58.3 + (barsToLastPage - 21) * barSeconds;
  @override
  List<WrappedCue> get cues => const [];
}

WrappedChapter _chapter(WrappedScene scene, num bar) {
  final start = (bar * barSeconds * 1000).round() / 1000;
  return WrappedChapter(
      scene: scene,
      start: start,
      end: start + 5,
      stillAt: start + 3,
      sentence: '');
}

// Identify each part of the recording by its original bar number.
Int16List _labelledSong() {
  final song = Int16List(2 * (approvedFrames + 3200 + _frame(16)));
  for (var bar = 0; bar < 21; bar++) {
    song.fillRange(
        2 * _frame(bar), 2 * _frame(bar + 1), bar == 0 ? 23 : 19 + bar);
  }
  song.fillRange(2 * _frame(21), 2 * approvedFrames, 20);
  const extra = approvedFrames + 1600;
  for (var bar = 0; bar < 16; bar++) {
    song.fillRange(
        2 * (extra + _frame(bar)), 2 * (extra + _frame(bar + 1)), 40 + bar);
  }
  return song;
}

int _source(SongCut cut, int bar) {
  final sample = Float32List(2);
  cut.read(sample, _frame(bar + .25), 1);
  return (sample.first * 16384).round();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final song = _labelledSong();

  test('person wins, otherwise take the nearest whole-bar chapter', () {
    final chapters = [
      _chapter(WrappedScene.loans, 17),
      _chapter(WrappedScene.income, 20.5),
      _chapter(WrappedScene.stayed, 22),
      _chapter(WrappedScene.lastPage, 40),
    ];
    expect(breathBar(_Film(25, chapters)), isNull);
    expect(breathBar(_Film(40, chapters)), 22);
    expect(
        breathBar(_Film(40, [_chapter(WrappedScene.person, 12), ...chapters])),
        12);
    expect(breathBar(_Film(26, [])), 13);
  });

  test('a changed breath cannot take over a pending mix with the same taps',
      () async {
    final waiting = Completer<WrappedAudio?>();
    final opened = <int?>[];
    final first = TestAudio(), second = TestAudio();
    final prepare = WrappedAudioPreparation((score) async {
      opened.add(score.breath);
      if (opened.length == 1) return waiting.future;
      return second;
    });
    final old = prepare.prepare(_Film(40, [_chapter(WrappedScene.person, 12)]));
    final latest =
        prepare.prepare(_Film(40, [_chapter(WrappedScene.person, 18)]));
    waiting.complete(first);
    expect(await old, isNull);
    expect(await latest, same(second));
    expect(opened, [12, 18]);
    expect(first.disposed, isTrue);
    await second.dispose();
  });

  test('every cut keeps the intro, the drum span and the final page', () {
    for (var bars = 5; bars <= 50; bars++) {
      final cut = SongCut(song, bars, _frame(bars + 2.175));
      final actual = [for (var b = 0; b <= bars + 1; b++) _source(cut, b)];
      expect(actual.take(5), [23, 20, 21, 22, 23]);
      final rest = bars >= 26 ? bars ~/ 2 : -10;
      for (var i = 5; i < actual.length; i++) {
        final silent = i == rest || i == rest + 1 || i >= bars;
        final drum = (actual[i] >= 24 && actual[i] < 40) || actual[i] >= 44;
        expect(drum, !silent, reason: '$bars bars at $i');
        if (bars <= 21) continue;
        expect(actual[i] % 4, (i - 5) % 4);
        for (var distance = 1; distance <= 8 && distance + 3 <= i; distance++) {
          expect(actual.sublist(i - 3, i + 1),
              isNot(actual.sublist(i - 3 - distance, i + 1 - distance)));
        }
      }
    }
  });

  test('each possible two-bar breath returns to the right drum phrase', () {
    for (var rest = 6; rest <= 47; rest++) {
      final cut = SongCut(song, 50, _frame(52), breath: rest);
      expect(_source(cut, rest), 40 + (rest - 5) % 4);
      expect(_source(cut, rest + 1), 40 + (rest - 4) % 4);
      final drums = [
        for (var i = 24; i < 40; i++) i,
        for (var i = 44; i < 56; i++) i,
        for (var i = 36; i < 40; i++) i,
        for (var i = 24; i < 37; i++) i
      ];
      expect(_source(cut, rest - 1), drums[rest - 6]);
      expect(_source(cut, rest + 2), drums[rest - 3]);
    }
  });

  test('a crossfade can straddle any block boundary without a step or a gap',
      () {
    final cut = SongCut(song, 46, _frame(48), breath: 27);
    final start = _frame(27) - 1600;
    final full = Float32List(3200);
    cut.read(full, start, 1600);
    final split = Float32List(3200);
    cut.read(split, start, 417);
    cut.read(Float32List.sublistView(split, 834), start + 417, 1183);
    expect(split, full);
    expect(full.first * 16384, 49);
    // The fade lands on the lead-in to bar 42 before its first sample.
    expect(full.last * 16384, 41);
    final beat = Float32List(2);
    cut.read(beat, _frame(27), 1);
    expect(beat.first * 16384, 42);
    for (var i = 2; i < full.length; i += 2) {
      expect((full[i - 2] - full[i]) * 16384, inInclusiveRange(0, .020));
    }
  });

  test('one reusable block, including a partial tail and limiter lookahead',
      () {
    final frames = _frame(52.175);
    var written = 0;
    ByteBuffer? buffer;
    master(
        frames: frames,
        render: (mix, start, count) {
          expect(mix.lengthInBytes, lessThan(260000));
          expect(start + count, lessThanOrEqualTo(frames));
          mix.fillRange(0, count * 2, 0);
          if (start <= blockFrames && start + count > blockFrames) {
            mix[(blockFrames - start) * 2] = 2;
          }
        },
        write: (pcm) {
          buffer ??= pcm.buffer;
          expect(pcm.buffer, buffer);
          expect(pcm.length, lessThanOrEqualTo(blockFrames * 2));
          if (written == blockFrames) {
            expect(pcm[0], inInclusiveRange(26000, 26331));
          }
          written += pcm.length ~/ 2;
        });
    expect(written, frames);
  });

  test('a real two-minute file is complete and evicted on the next open',
      () async {
    final dir = await Directory.systemTemp.createTemp('wrapped-mix-');
    addTearDown(() => dir.delete(recursive: true));
    final film = _Film(46, [_chapter(WrappedScene.person, 27)]);
    final wav = await WrappedCache.audio.next(dir);
    await writeWrappedAudio(wav, film);
    final length = (film.seconds * sampleRate).round() * 4;
    expect(wav.lengthSync(), length + 44);
    final handle = wav.openSync();
    try {
      expect(handle.readSync(44), waveHeader(length));
    } finally {
      handle.closeSync();
    }
    await WrappedCache.audio.next(dir);
    expect(dir.listSync(), isEmpty);
  });

  test('invalid lengths, breath, missing extension and damaged assets fail',
      () {
    for (final bars in [4, 51]) {
      expect(
          () => SongCut(song, bars, _frame(bars + 2)), throwsFormatException);
    }
    expect(
        () => SongCut(song, 40, _frame(42), breath: 38), throwsFormatException);
    expect(() => SongCut(song, 40, _frame(20)), throwsFormatException);
    expect(() => SongCut(Int16List(approvedFrames * 2), 40, _frame(42)),
        throwsFormatException);
    for (final n in [0, 7, 12, 44]) {
      expect(() => decodeSong(ByteData(n)), throwsFormatException);
      expect(() => tapSample(ByteData(n), WrappedCueKind.note),
          throwsFormatException);
    }
    final bad = ByteData(80)
      ..setUint32(0, 0x716f6166)
      ..setUint32(4, 0xffffffff);
    expect(() => decodeSong(bad), throwsFormatException);
  });
}
