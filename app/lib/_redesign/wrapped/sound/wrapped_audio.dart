import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart' as session;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:path_provider/path_provider.dart';

import '../film/wrapped_film.dart';
import 'arrangement.dart';
import 'qoa.dart';
import 'wrapped_cache.dart';
import 'wrapped_soundtrack.dart';

part 'wrapped_audio_preparation.dart';

const _assets = 'assets/wrapped/sounds/';
bool _registered = false;

void registerWrappedLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    final credits = await rootBundle.loadString('${_assets}LICENSE.txt');
    yield LicenseEntryWithLineBreaks(const ['Wrapped audio'], credits);
    for (final name in ['Fell', 'Caveat', 'Delight']) {
      final license =
          await rootBundle.loadString('assets/wrapped/fonts/$name-OFL.txt');
      yield LicenseEntryWithLineBreaks(['Wrapped $name'], license);
    }
  });
}

/// The player owns a prepared file from Watch until the route closes.
abstract interface class WrappedAudio {
  set interrupted(VoidCallback? callback);
  Future<void> play(double at);
  Future<void> pause();
  Future<double?> position();
  Future<void> dispose();
}

typedef PrepareAudio = Future<WrappedAudio?> Function(WrappedFilm film);

bool get _foreground {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

final _preparation = WrappedAudioPreparation(_prepareAudio);

Future<WrappedAudio?> prepareAudio(WrappedFilm film) =>
    _preparation.prepare(film);

Future<WrappedAudio?> _prepareAudio(WrappedAudioScore score) async {
  File? file;
  AndroidWrappedAudio? audio;
  bool wanted() => _foreground && _preparation._wanted(score);
  try {
    if (!wanted()) return null;
    final folder = await getTemporaryDirectory();
    if (!wanted()) return null;
    file = await WrappedCache.audio.next(folder);
    if (!wanted()) return null;
    await _writeScore(file, score, wanted: wanted);
    if (!wanted()) {
      await _delete(file);
      return null;
    }
    final focus =
        await session.AudioSession.instance.timeout(const Duration(seconds: 2));
    if (!wanted()) {
      await _delete(file);
      return null;
    }
    audio =
        AndroidWrappedAudio(file, focus, AudioPlayer()..positionUpdater = null);
    await audio.open().timeout(const Duration(seconds: 5));
    if (!wanted()) {
      await audio.dispose();
      return null;
    }
    return audio;
  } catch (_) {
    if (audio != null) {
      await audio.dispose();
    } else if (file != null) {
      await _delete(file);
    }
    return null;
  }
}

/// Only the score crosses the isolate boundary, never the payment history.
Future<void> writeWrappedAudio(File file, WrappedFilm film) =>
    _writeScore(file, WrappedAudioScore(film));

Future<void> _writeScore(File file, WrappedAudioScore score,
    {bool Function()? wanted}) async {
  // Asset bundles may return SynchronousFuture, including under flutter_test.
  Future<ByteData> read(String name) async => rootBundle.load('$_assets$name');
  final assets = await Future.wait([
    for (final name in const [
      'song.qoa',
      'select.wav',
      'count.wav',
      'smile-totals-edit.wav'
    ])
      read(name),
  ]);
  if (wanted != null && !wanted()) return;
  await compute(_writeTrack, (
    file.path,
    assets,
    score.cues,
    score.barsToLastPage,
    score.seconds,
    score.breath
  ));
}

void _writeTrack(
    (String, List<ByteData>, List<WrappedCue>, int, double, int?) input) {
  final (path, assets, cues, bars, seconds, breath) = input;
  final song =
      decodeSong(assets.first, firstFrames: bars <= 21 ? approvedFrames : null);
  final file = File(path).openSync(mode: FileMode.write);
  try {
    file.writeFromSync(waveHeader((seconds * sampleRate).round() * 4));
    wrappedSoundtrack(
      song: song,
      samples: {
        for (final kind in WrappedCueKind.values)
          kind: tapSample(assets[kind.index + 1], kind)
      },
      cues: cues,
      barsToLastPage: bars,
      seconds: seconds,
      breath: breath,
      write: (pcm) => file.writeFromSync(Uint8List.sublistView(pcm)),
    );
  } finally {
    file.closeSync();
  }
}

Uint8List waveHeader(int length) {
  final header = ByteData(44)
    ..setUint32(0, 0x52494646)
    ..setUint32(4, length + 36, Endian.little)
    ..setUint32(8, 0x57415645)
    ..setUint32(12, 0x666d7420)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 2, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 4, Endian.little)
    ..setUint16(32, 4, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461)
    ..setUint32(40, length, Endian.little);
  return header.buffer.asUint8List();
}

Future<void> _delete(File file) async {
  try {
    await file.delete();
  } on FileSystemException {/* Cache may already be gone. */}
}

/// Owns the Android media player, audio focus and one temporary mix.
class AndroidWrappedAudio implements WrappedAudio {
  AndroidWrappedAudio(this.file, this.focus, this._player);
  final File file;
  final session.AudioSession focus;
  final AudioPlayer _player;
  final _listeners = <StreamSubscription<dynamic>>[];
  var _active = false;
  var _requested = false;
  var _disposed = false;
  static AndroidWrappedAudio? _owner;
  Future<void>? _closing;
  var _failed = false;
  @override
  VoidCallback? interrupted;

  Future<void> open() async {
    // One focus owner, so a transient loss cannot restart playback by itself.
    await _player.setAudioContext(AudioContext(
      android: const AudioContextAndroid(audioFocus: AndroidAudioFocus.none),
    ));
    if (_disposed) return;
    await _player.setReleaseMode(ReleaseMode.stop);
    if (_disposed) return;
    await _player.setSourceDeviceFile(file.path);
    if (_disposed) return;
    _listeners.add(focus.interruptionEventStream.listen((event) {
      if (event.begin) _interrupt();
    }));
    _listeners.add(focus.becomingNoisyEventStream.listen((_) {
      _interrupt();
    }));
    _listeners.add(_player.eventStream.listen((_) {}, onError: (Object _) {
      _failed = true;
    }));
  }

  void _interrupt() {
    if (_disposed || !_requested) return;
    _requested = false;
    interrupted?.call();
  }

  bool get _canPlay => !_disposed && _requested && _foreground && !_failed;

  @override
  Future<void> play(double at) async {
    if (_disposed || _failed || !_foreground) {
      throw StateError('Playback unavailable');
    }
    _requested = true;
    // Popping a route starts disposal without waiting for Android to stop.
    while (_owner != null && _owner != this) {
      await _owner!.dispose();
      if (!_canPlay) return;
    }
    if (!_active) {
      _owner = this;
      _active = await focus.setActive(true, androidWillPauseWhenDucked: true);
      if (!_active) throw StateError('Audio focus unavailable');
      if (!_canPlay || _owner != this) {
        await _abandon();
        return;
      }
    }
    if (_player.state == PlayerState.playing) await _player.pause();
    if (!_canPlay) return;
    await _player.seek(Duration(milliseconds: (at * 1000).round()));
    if (_canPlay) await _player.resume();
  }

  @override
  Future<double?> position() async {
    if (_failed || _disposed) throw StateError('Playback unavailable');
    if (_player.state == PlayerState.completed) return null;
    final position = await _player.getCurrentPosition();
    return position == null ? null : position.inMilliseconds / 1000;
  }

  Future<void> _abandon() async {
    // Android audio_session also caches denied requests until abandoned.
    if (!_active && _owner != this) return;
    _active = false;
    if (_owner != null && _owner != this) return;
    if (!_disposed) _owner = null;
    await focus.setActive(false);
  }

  @override
  Future<void> pause() async {
    _requested = false;
    if (_disposed) return;
    try {
      if (_player.state == PlayerState.playing || _active) {
        await _player.pause().timeout(const Duration(milliseconds: 800));
      }
    } finally {
      await _abandon();
    }
  }

  @override
  Future<void> dispose() => _closing ??= _close();

  Future<void> _close() async {
    _disposed = true;
    _requested = false;
    interrupted = null;
    for (final listener in _listeners) {
      listener.cancel().ignore();
    }
    final release = _abandon();
    try {
      await Future.wait([release, _player.dispose()])
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // A failed backend must not prevent cache cleanup.
    } finally {
      if (_owner == this) _owner = null;
      await _delete(file);
    }
  }
}
