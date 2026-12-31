import 'dart:math' as math;
import 'dart:typed_data';

import 'qoa.dart';

double db(double level) => math.pow(10, level / 20).toDouble();

const _hop = sampleRate ~/ 10;
const _window = sampleRate ~/ 400;
const blockFrames = sampleRate;

// Keep the two K-weighting filters running across every block boundary.
class _Filter {
  double x1 = 0, x2 = 0, y1 = 0, y2 = 0, z1 = 0, z2 = 0;

  double energy(Float32List mix, int index) {
    var sum = 0.0;
    for (var i = 0; i < _hop; i++) {
      final x = mix[index];
      index += 2;
      final y = 1.5112043877 * x -
          2.4649523819 * x1 +
          1.0416699088 * x2 +
          1.5390563407 * y1 -
          .6269782554 * y2;
      final z = y - 2 * y1 + y2 + 1.9850890556 * z1 - .9851447059 * z2;
      sum += z * z;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = y;
      z2 = z1;
      z1 = z;
    }
    return sum / _hop;
  }
}

class _Meter {
  final _left = _Filter(), _right = _Filter();
  final _slices = <double>[];

  void add(Float32List mix, int frames) {
    for (var i = 0; i + _hop <= frames; i += _hop) {
      _slices.add(_left.energy(mix, i * 2) + _right.energy(mix, i * 2 + 1));
    }
  }

  double get loudness {
    final blocks = <double>[];
    final s = _slices;
    for (var i = 3; i < s.length; i++) {
      final power = (s[i] + s[i - 1] + s[i - 2] + s[i - 3]) * .25;
      if (power > 1.1725e-7) blocks.add(power);
    }
    if (blocks.isEmpty) return -14.2;
    final gate = blocks.reduce((a, b) => a + b) / blocks.length * .1;
    final audible = blocks.where((value) => value >= gate);
    return -.691 +
        10 *
            math.log(audible.reduce((a, b) => a + b) / audible.length) /
            math.ln10;
  }
}

/// Integrated loudness with the absolute and relative gates of BS.1770.
double integratedLoudness(Float32List mix) =>
    (_Meter()..add(mix, mix.length ~/ 2)).loudness;

// Linked stereo ceiling with 2.5 ms lookahead and 70 ms release.
class _Limiter {
  _Limiter(this.gain) : ceiling = db(-1.9) / gain;

  final double gain, ceiling;
  final release = math.exp(-1 / (.07 * sampleRate));
  final peaks = Float32List(blockFrames + _window);
  final positions = Int32List(blockFrames + _window);
  double envelope = 1, before = 0, after = 0;

  double get compensation => after == 0 ? 1 : math.sqrt(before / after);

  void apply(Float32List mix, int count, int available, Int16List? out) {
    // The extra frames seed the next block's lookahead without advancing its envelope.
    var head = 0, tail = 0;
    var level = envelope;
    var input = 0.0, output = 0.0;
    for (var i = 0; i < count + _window - 1; i++) {
      final start = i - _window + 1;
      if (tail > head && positions[head] < start) head++;
      if (i < available) {
        final peak = math.max(mix[2 * i].abs(), mix[2 * i + 1].abs());
        while (tail > head && peaks[tail - 1] <= peak) {
          tail--;
        }
        peaks[tail] = peak;
        positions[tail++] = i;
      }
      if (start < 0) continue;
      final peak = peaks[head];
      final target = peak > ceiling ? ceiling / peak : 1.0;
      level = target < level
          ? level + (target - level) * .09
          : 1 - (1 - level) * release;
      final offset = start * 2;
      final left = mix[offset], right = mix[offset + 1];
      final scale =
          math.min(level, ceiling / math.max(left.abs(), right.abs()));
      if (out == null) {
        final power = left * left + right * right;
        input += power;
        output += power * scale * scale;
      } else {
        final factor = scale * gain * 32767;
        out[offset] = (left * factor).round();
        out[offset + 1] = (right * factor).round();
      }
    }
    envelope = level;
    before += input;
    after += output;
  }
}

/// Measure the complete programme, compensate for limiting, then emit each
/// block once. The caller consumes the PCM synchronously before it is reused.
void master({
  required int frames,
  required void Function(Float32List, int, int) render,
  required void Function(Int16List) write,
}) {
  final mix = Float32List((blockFrames + _window - 1) * 2);
  final meter = _Meter();
  for (var i = 0; i < frames; i += blockFrames) {
    final count = math.min(blockFrames, frames - i);
    render(mix, i, count);
    meter.add(mix, count);
  }

  double limit(double gain, Int16List? out) {
    final limiter = _Limiter(gain);
    for (var i = 0; i < frames; i += blockFrames) {
      final count = math.min(blockFrames, frames - i);
      final available = math.min(count + _window - 1, frames - i);
      render(mix, i, available);
      limiter.apply(mix, count, available, out);
      if (out != null) write(Int16List.sublistView(out, 0, count * 2));
    }
    return limiter.compensation;
  }

  final gain = db(-14.2 - meter.loudness);
  final lost = limit(gain, null);
  limit(gain * (lost > 1.02 ? math.min(lost, db(2)) : 1),
      Int16List(blockFrames * 2));
}
