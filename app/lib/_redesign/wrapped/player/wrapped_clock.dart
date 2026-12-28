import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../film/wrapped_film.dart';
import '../sound/wrapped_audio.dart';

enum _Playback { playing, paused, interrupted }

/// Only a long press hides the chapter line.
enum WrappedHold { press, pull }

/// A monotonic picture clock. Only deliberate chapter seeks can go backwards.
class WrappedClock extends ChangeNotifier {
  WrappedClock(this.film, this.audio, this.changed, {required this.sound}) {
    audio?.interrupted = interrupt;
    SchedulerBinding.instance.addTimingsCallback(_measure);
  }

  final WrappedFilm film;
  final WrappedAudio? audio;
  final VoidCallback changed;
  late final Ticker _ticker = Ticker(_tick);
  double time = 0;
  int chapter = 0;
  bool sound;
  _Playback _playback = _Playback.paused;
  WrappedHold? _hold;
  bool _disposed = false;
  bool _failed = false;
  bool _ready = false;
  bool _polling = false;
  int _generation = 0;
  Future<void> _queue = Future.value();
  double? _anchor;
  double? _lastReport;
  double _reportTime = 0;
  double _lastPoll = -1;
  double _elapsed = 0;
  double _painted = 0;
  int _slot = -1;
  int _fps = 60;
  int _frames = 0;
  int _slow = 0;

  bool get ended => time >= film.seconds;
  bool get held => _hold != null;
  bool get playing => _playback == _Playback.playing && !held;
  bool get interrupted => _playback == _Playback.interrupted;
  bool get pressing => _hold == WrappedHold.press;
  bool get lightInk => film.pageColorAt(time).computeLuminance() < .35;
  bool get available => audio != null && !_failed;
  bool get _audible => playing && sound && available;

  void _measure(List<FrameTiming> frames) {
    if (_disposed || !playing || _fps == 30 || _frames >= 150) return;
    for (final frame in frames) {
      if (math.max(frame.buildDuration.inMicroseconds,
              frame.rasterDuration.inMicroseconds) >
          18000) {
        _slow++;
      }
      _frames++;
    }
    if (_frames >= 24 && _slow * 4 > _frames) _fps = 30;
  }

  void _tick(Duration stamp) {
    if (_disposed || !playing || (_audible && !_ready)) return;
    _elapsed = stamp.inMicroseconds / 1e6;
    final slot = (_elapsed * _fps + .08).floor();
    if (slot == _slot) return;
    _slot = slot;
    if (_audible && !_polling && _elapsed - _lastPoll >= .08) {
      _poll(_generation);
    }
    final step = _elapsed - _painted;
    _painted = _elapsed;
    var next = time + step;
    if (_audible && _anchor != null) {
      final target = _anchor! + _elapsed;
      final drift = target - next;
      next += drift.abs() > .15 ? drift : drift * .18;
    }
    final before = lightInk;
    final oldChapter = chapter;
    final previous = time;
    time = next.clamp(time, film.seconds);
    if (film.pulses.any(
        (pulse) => pulse > previous && pulse <= time && time - pulse < .1)) {
      HapticFeedback.lightImpact().ignore();
    }
    while (chapter + 1 < film.chapters.length &&
        film.chapters[chapter + 1].start <= time) {
      chapter++;
    }
    if (ended) {
      pause();
    } else if (oldChapter != chapter || before != lightInk) {
      changed();
    }
    notifyListeners();
  }

  Future<void> _poll(int generation) async {
    _polling = true;
    _lastPoll = _elapsed;
    try {
      final at = await audio!.position().timeout(const Duration(seconds: 1));
      if (generation != _generation) return;
      if (at == null) {
        _anchor = null;
      } else if (!at.isFinite || at < 0 || at > film.seconds + .1) {
        _silence();
      } else if (_lastReport != null && at <= _lastReport!) {
        if (_elapsed - _reportTime > 1) _silence();
      } else {
        _reportTime = _elapsed;
        _lastReport = at;
        _anchor = at - _elapsed;
      }
    } catch (_) {
      if (generation == _generation) _silence();
    } finally {
      _polling = false;
    }
  }

  void _silence() {
    if (_disposed || _failed) return;
    _failed = true;
    audio?.interrupted = null;
    audio?.dispose().ignore();
    _anchor = null;
    _sync();
    changed();
  }

  void _resetTicker() {
    if (_ticker.isActive) _ticker.stop();
    _elapsed = _painted = 0;
    _lastPoll = -1;
    _slot = -1;
    _anchor = _lastReport = null;
    if (playing) _ticker.start();
  }

  void _sync() {
    final generation = ++_generation;
    _ready = false;
    _resetTicker();
    if (!available) return;
    if (!_audible) {
      // Cancel any in-flight focus request or seek before it can resume playback.
      _queue = Future.wait([_queue, _pause()]).then((_) {});
      return;
    }
    _queue = _queue.then((_) async {
      if (generation != _generation) return;
      try {
        await audio!.play(time).timeout(const Duration(seconds: 2));
        if (generation == _generation) {
          _ready = true;
          _resetTicker();
        } else if (!_audible && !_disposed && available) {
          await _pause();
        }
      } catch (_) {
        if (generation == _generation) _silence();
      }
    });
  }

  Future<void> _pause() async {
    try {
      await audio!.pause().timeout(const Duration(seconds: 1));
    } catch (_) {
      _silence();
    }
  }

  void setSound(bool enabled) {
    if (_disposed || !available || sound == enabled) return;
    sound = enabled;
    _sync();
    changed();
  }

  void play() {
    if (_disposed) return;
    if (ended) seek(0);
    _setPlayback(_Playback.playing);
  }

  void pause() => _setPlayback(_Playback.paused);

  void interrupt() {
    if (!ended) _setPlayback(_Playback.interrupted, _hold);
  }

  void hold(WrappedHold kind) => _setPlayback(_playback, kind);

  void release(WrappedHold kind) {
    if (_hold == kind) _setPlayback(_playback);
  }

  void _setPlayback(_Playback value, [WrappedHold? hold]) {
    if (_disposed || (_playback == value && _hold == hold)) return;
    final wasPlaying = playing;
    _playback = value;
    _hold = hold;
    if (playing != wasPlaying) {
      _sync();
      _wake(playing);
    }
    changed();
  }

  void seek(int index) {
    if (_disposed) return;
    chapter = index.clamp(0, film.chapters.length - 1);
    time = index >= film.chapters.length
        ? film.seconds
        : film.chapters[chapter].start;
    if (ended && playing) {
      pause();
    } else {
      if (ended) _playback = _Playback.paused;
      _sync();
      changed();
    }
    notifyListeners();
  }

  void back() =>
      seek(time - film.chapters[chapter].start > 1 ? chapter : chapter - 1);

  Future<void> _wake(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } catch (_) {/* Unsupported host. */}
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    audio?.interrupted = null;
    SchedulerBinding.instance.removeTimingsCallback(_measure);
    if (playing) _wake(false);
    _playback = _Playback.paused;
    _ticker.dispose();
    if (available) audio!.dispose().ignore();
    super.dispose();
  }
}
