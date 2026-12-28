import 'dart:math' as math;
import 'dart:typed_data';

import '../film/wrapped_film.dart';
import 'arrangement.dart';
import 'levels.dart';
import 'qoa.dart';

export 'arrangement.dart' show barSeconds;

/// Trims and normalises the mono 48 kHz SND taps before transposition.
Float32List tapSample(ByteData wav, WrappedCueKind kind) {
  if (wav.lengthInBytes < 46 ||
      wav.lengthInBytes.isOdd ||
      wav.getUint32(24, Endian.little) != 48000 ||
      wav.getUint16(22, Endian.little) != 1 ||
      wav.getUint16(34, Endian.little) != 16) {
    throw const FormatException('Unexpected tap format');
  }
  final data = Int16List.sublistView(wav, 44);
  final peak = data.fold<int>(0, (m, v) => math.max(m, v.abs()));
  if (peak == 0) throw const FormatException('Missing tap');
  final start = math.max(0, data.indexWhere((v) => v.abs() >= peak * .02) - 8);
  final end = kind == WrappedCueKind.note
      ? start + 2688
      : data.lastIndexWhere((v) => v.abs() >= peak * .001) + 1;
  if (end > data.length || end < start + 4) {
    throw const FormatException('Truncated tap');
  }
  final sample = Float32List(end - start);
  for (var i = 0; i < sample.length; i++) {
    sample[i] = data[start + i] / peak;
  }
  if (kind == WrappedCueKind.note) {
    for (var i = 0; i < 240; i++) {
      sample[sample.length - 1 - i] *= i / 240;
    }
  }
  return sample;
}

Float32List _pitch(Float32List clip, double ratio) {
  final step = 48000 / sampleRate * ratio;
  final out = Float32List(((clip.length - 3) / step).floor());
  for (var i = 0; i < out.length; i++) {
    final pos = i * step;
    final k = pos.floor();
    final f = pos - k;
    final a = clip[math.max(0, k - 1)],
        b = clip[k],
        d = clip[k + 1],
        e = clip[k + 2];
    out[i] = b +
        .5 *
            f *
            (d -
                a +
                f * (2 * a - 5 * b + 4 * d - e + f * (3 * (b - d) + e - a)));
  }
  return out;
}

double _level(WrappedCue cue, double top) {
  if (cue.kind == WrappedCueKind.tick) {
    return top < -40 ? cue.level : math.min(cue.level, top - 6);
  }
  final (under, low, high) = cue.level >= -8
      ? (2.5, -13.0, -6.5)
      : cue.level >= -11.5
          ? (7.0, -18.0, -10.0)
          : (9.5, -20.0, -12.0);
  final want = cue.alone ?? (top - under).clamp(low, high);
  return cue.kind == WrappedCueKind.smile ? want - 3 : want;
}

// Measure each one-second window before adding any neighbouring taps.
Float64List _levels(SongCut cut, List<WrappedCue> cues) {
  final peaks = Float64List(cues.length)..fillRange(0, cues.length, 1e-6);
  if (cues.isEmpty) return peaks;
  final music = Float32List(blockFrames * 2);
  var firstCue = 0;
  for (var at = 0; at < cut.frames; at += blockFrames) {
    final count = math.min(blockFrames, cut.frames - at);
    cut.read(music, at, count);
    for (var i = firstCue; i < cues.length; i++) {
      final cue = cues[i];
      final from = ((cue.at - .5) * sampleRate).floor() - at;
      if (from >= count) break;
      final end = ((cue.at + .5) * sampleRate).ceil() - at;
      if (end <= count) firstCue = i + 1;
      final limit = math.min(end, count) * 2;
      var peak = peaks[i];
      for (var j = math.max(0, from) * 2; j < limit; j++) {
        peak = math.max(peak, music[j].abs());
      }
      peaks[i] = peak;
    }
  }
  for (var i = 0; i < cues.length; i++) {
    peaks[i] = _level(cues[i], 20 * math.log(peaks[i]) / math.ln10);
  }
  return peaks;
}

class _Tap {
  _Tap(this.chord, this.start, this.left, this.right);
  final Float32List chord;
  final int start;
  final double left, right;

  void add(Float32List mix, int first, int count) {
    final end = math.min(chord.length, first + count - start);
    for (var j = math.max(0, first - start); j < end; j++) {
      final at = (start + j - first) * 2;
      mix[at] += chord[j] * left;
      mix[at + 1] += chord[j] * right;
    }
  }
}

/// Renders stereo PCM16 in reusable blocks. Cues are in film time order.
void wrappedSoundtrack({
  required Int16List song,
  required Map<WrappedCueKind, Float32List> samples,
  required List<WrappedCue> cues,
  required int barsToLastPage,
  required double seconds,
  required void Function(Int16List) write,
  int? breath,
}) {
  final cut = SongCut(song, barsToLastPage, (seconds * sampleRate).round(),
      breath: breath);
  final levels = _levels(cut, cues);
  final pitches = <(WrappedCueKind, int), Float32List>{};
  final chords = <(WrappedCueKind, String), Float32List>{};
  final taps = <_Tap>[];
  for (var i = 0; i < cues.length; i++) {
    final cue = cues[i];
    final notes = cue.kind == WrappedCueKind.note ? cue.notes : const [0];
    final chord = chords.putIfAbsent((cue.kind, notes.join(',')), () {
      final voices = <Float32List>[];
      var length = 0;
      for (final note in notes) {
        final voice = pitches.putIfAbsent((cue.kind, note), () {
          final ratio = switch (cue.kind) {
            WrappedCueKind.note => math.pow(2, (note - 89) / 12).toDouble(),
            WrappedCueKind.tick => 1.08,
            WrappedCueKind.smile => 1.0,
          };
          return _pitch(samples[cue.kind]!, ratio);
        });
        voices.add(voice);
        length = math.max(length, voice.length);
      }
      final chord = Float32List(length);
      for (final voice in voices) {
        for (var j = 0; j < voice.length; j++) {
          chord[j] += voice[j] / voices.length;
        }
      }
      return chord;
    });
    final peak = chord.fold<double>(0, (m, v) => math.max(m, v.abs()));
    if (peak == 0) continue;
    final gain = db(levels[i]) * math.sqrt2 / peak;
    final angle = (cue.pan + 1) * math.pi / 4;
    // Lead the beat by the four milliseconds of attack in the original mix.
    final start = ((cue.at - .004) * sampleRate).round();
    taps.add(
        _Tap(chord, start, gain * math.cos(angle), gain * math.sin(angle)));
  }
  master(
    frames: cut.frames,
    render: (out, first, count) {
      cut.read(out, first, count);
      for (final tap in taps) {
        if (tap.start >= first + count) break;
        if (tap.start + tap.chord.length > first) tap.add(out, first, count);
      }
    },
    write: write,
  );
}
