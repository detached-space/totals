import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';

import '../player/fixture.dart';

class _Score extends Fake implements WrappedFilm {
  _Score(int note)
      : cues = [
          WrappedCue(kind: WrappedCueKind.note, at: 1, level: -9, notes: [note])
        ];
  @override
  final List<WrappedCue> cues;
  @override
  int get barsToLastPage => 21;
  @override
  double get seconds => 58;
}

void main() {
  test('a quick reopening takes over the unfinished mix for the same score',
      () async {
    final pending = Completer<WrappedAudio?>();
    var renders = 0;
    final mixer = WrappedAudioPreparation((_) {
      renders++;
      return pending.future;
    });
    final closed = mixer.prepare(_Score(60));
    final reopened = mixer.prepare(_Score(60));
    final audio = TestAudio();
    pending.complete(audio);
    expect(await closed, isNull);
    expect(await reopened, same(audio));
    expect(renders, 1);
    expect(audio.disposed, isFalse);
    await audio.dispose();
  });

  test('a changed score waits for cleanup and skips superseded work', () async {
    final pending = Completer<WrappedAudio?>();
    final old = TestAudio();
    final fresh = TestAudio();
    final notes = <int>[];
    final mixer = WrappedAudioPreparation((film) async {
      notes.add(film.cues.single.notes.single);
      if (notes.length == 1) return pending.future;
      expect(old.disposed, isTrue);
      return fresh;
    });
    final first = mixer.prepare(_Score(60));
    final middle = mixer.prepare(_Score(63));
    final last = mixer.prepare(_Score(65));
    expect(notes, [60]);
    pending.complete(old);
    expect(await first, isNull);
    expect(await middle, isNull);
    expect(await last, same(fresh));
    expect(notes, [60, 65]);
    await fresh.dispose();
  });

  testWidgets('a stalled mix releases the queue and disposes its late player',
      (tester) async {
    final waiting = Completer<WrappedAudio?>();
    final fresh = TestAudio();
    final notes = <int>[];
    const limit = Duration(milliseconds: 100);
    final mixer = WrappedAudioPreparation((score) async {
      notes.add(score.cues.single.notes.single);
      if (notes.length == 1) return waiting.future;
      return fresh;
    }, limit: limit);
    final first = mixer.prepare(_Score(60));
    final latest = mixer.prepare(_Score(65));
    expect(await first, isNull);
    await tester.pump(limit);
    expect(notes, [60, 65]);
    expect(await latest, same(fresh));
    final late = TestAudio();
    waiting.complete(late);
    await tester.pump();
    expect(late.disposed, isTrue);
    expect(fresh.disposed, isFalse);
    await fresh.dispose();
  });

  testWidgets('the same score can retry after a timeout', (tester) async {
    final stalled = Completer<WrappedAudio?>();
    final fresh = TestAudio();
    var calls = 0;
    final mixer = WrappedAudioPreparation((_) async {
      if (++calls == 1) return stalled.future;
      return fresh;
    });
    final first = mixer.prepare(_Score(60));
    await tester.pump(const Duration(seconds: 10));
    expect(await first, isNull);
    expect(await mixer.prepare(_Score(60)), same(fresh));
    stalled.completeError(StateError('Closed'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await fresh.dispose();
  });
}
