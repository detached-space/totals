import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';

// audio_session on Android reuses any outstanding request, even a denied one.
class _Session extends Fake implements AudioSession {
  bool pending = false;
  int requests = 0;
  final response = Completer<bool>();

  @override
  Future<bool> setActive(bool active,
      {AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
      AndroidAudioFocusGainType? androidAudioFocusGainType,
      AndroidAudioAttributes? androidAudioAttributes,
      bool? androidWillPauseWhenDucked,
      AudioSessionConfiguration fallbackConfiguration =
          const AudioSessionConfiguration.music()}) async {
    if (!active) {
      pending = false;
      return true;
    }
    if (pending) return true;
    pending = true;
    requests++;
    return response.future;
  }
}

class _Player extends Fake implements AudioPlayer {
  int starts = 0;
  Completer<void>? closing;
  @override
  PlayerState get state => PlayerState.stopped;
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> resume() async => starts++;
  @override
  Future<void> dispose() async {
    await closing?.future;
  }
}

class _Mix extends Fake implements File {
  bool deleted = false;
  @override
  Future<File> delete({bool recursive = false}) async {
    deleted = true;
    return this;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reopening after denied focus must ask Android again', () async {
    final session = _Session()..response.complete(false);
    final player = _Player();
    for (var i = 0; i < 2; i++) {
      final mix = _Mix();
      final audio = AndroidWrappedAudio(mix, session, player);
      await expectLater(audio.play(0), throwsStateError);
      await audio.dispose();
      expect(mix.deleted, isTrue);
    }
    expect(session.requests, 2);
    expect(player.starts, 0);
    expect(session.pending, isFalse);
  });

  test('closing during a focus request releases a late grant', () async {
    final session = _Session();
    final player = _Player();
    final mix = _Mix();
    final audio = AndroidWrappedAudio(mix, session, player);
    final playing = audio.play(0);
    await audio.dispose();
    session.response.complete(true);
    await playing;
    expect(player.starts, 0);
    expect(mix.deleted, isTrue);
    expect(session.pending, isFalse);
  });

  test('a new player waits for the previous player to stop', () async {
    final session = _Session()..response.complete(true);
    final closing = Completer<void>();
    final previous = _Player()..closing = closing;
    final first = AndroidWrappedAudio(_Mix(), session, previous);
    await first.play(0);
    final release = first.dispose();
    final player = _Player();
    final next = AndroidWrappedAudio(_Mix(), session, player);
    final playing = next.play(0);
    await Future<void>.delayed(Duration.zero);
    expect(player.starts, 0);
    closing.complete();
    await release;
    await playing;
    expect(player.starts, 1);
    await next.dispose();
  });
}
