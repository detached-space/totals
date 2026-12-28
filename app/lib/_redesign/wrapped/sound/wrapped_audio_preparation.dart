part of 'wrapped_audio.dart';

/// The mixer only needs timing and sound cues. Keeping a film here would also
/// retain the entire payment snapshot, motion simulation and native drawings.
class WrappedAudioScore {
  WrappedAudioScore(WrappedFilm film)
      : cues = film.cues,
        barsToLastPage = film.barsToLastPage,
        seconds = film.seconds,
        breath = breathBar(film);

  final List<WrappedCue> cues;
  final int barsToLastPage;
  final double seconds;
  final int? breath;

  bool matches(WrappedAudioScore other) {
    if (identical(this, other)) return true;
    if (seconds != other.seconds ||
        barsToLastPage != other.barsToLastPage ||
        breath != other.breath ||
        cues.length != other.cues.length) {
      return false;
    }
    for (var i = 0; i < cues.length; i++) {
      final a = cues[i];
      final b = other.cues[i];
      if (a.kind != b.kind ||
          a.at != b.at ||
          a.pan != b.pan ||
          a.level != b.level ||
          a.alone != b.alone ||
          !listEquals(a.notes, b.notes)) {
        return false;
      }
    }
    return true;
  }
}

/// One mix at a time across routes, with the result owned by the newest open.
class WrappedAudioPreparation {
  WrappedAudioPreparation(this._mix,
      {this.limit = const Duration(seconds: 10)});

  final Future<WrappedAudio?> Function(WrappedAudioScore) _mix;
  final Duration limit;
  WrappedAudioScore? _running;
  ({WrappedAudioScore score, Completer<WrappedAudio?> result})? _pending;

  Future<WrappedAudio?> prepare(WrappedFilm film) {
    final previous = _pending;
    final result = Completer<WrappedAudio?>();
    _pending = (score: WrappedAudioScore(film), result: result);
    if (previous == null) {
      unawaited(_run());
    } else {
      previous.result.complete(null);
    }
    return result.future;
  }

  Future<void> _run() async {
    while (_pending != null) {
      final score = _running = _pending!.score;
      WrappedAudio? audio;
      try {
        final mixing = _mix(score);
        audio = await mixing.timeout(limit, onTimeout: () {
          // Timing out a future cannot cancel platform calls or an isolate.
          mixing.then((lateAudio) => lateAudio?.dispose()).ignore();
          return null;
        });
      } catch (_) {
        // The film is still available when sound preparation fails.
      }
      _running = null;
      if (score.matches(_pending!.score)) {
        _pending!.result.complete(audio);
        _pending = null;
        return;
      }
      try {
        await audio?.dispose().timeout(const Duration(seconds: 2));
      } catch (_) {
        // A broken player must not strand the next request in the queue.
      }
    }
  }

  // An expired request must not take over a later mix of the same score.
  bool _wanted(WrappedAudioScore score) =>
      identical(_running, score) && score.matches(_pending!.score);
}
