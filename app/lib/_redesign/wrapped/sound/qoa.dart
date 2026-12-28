import 'dart:math' as math;
import 'dart:typed_data';

const sampleRate = 32000;

final _residuals = Int32List.fromList([
  for (var i = 1; i <= 16; i++)
    for (final weight in [.75, -.75, 2.5, -2.5, 4.5, -4.5, 7, -7])
      (math.pow(i, 2.75).round() * weight).round(),
]);

/// Decodes the fixed-rate stereo subset produced by scripts/wrapped/pack.mjs.
Int16List decodeSong(ByteData file, {int? firstFrames}) {
  const invalid = FormatException('Invalid Wrapped song');
  if (file.lengthInBytes < 8 || file.getUint32(0) != 0x716f6166) throw invalid;
  final frames = file.getUint32(4);
  if (frames == 0 ||
      frames > sampleRate * 101 ||
      file.lengthInBytes > 2600000 ||
      frames > (file.lengthInBytes - 8) * 20 ~/ 16) {
    throw invalid;
  }
  final count = firstFrames ?? frames;
  if (count < 1 || count > frames) throw invalid;
  final out = Int16List(count * 2);
  var p = 8;
  var frame = 0;
  while (frame < frames) {
    if (p + 8 > file.lengthInBytes) throw invalid;
    final n = file.getUint16(p + 4);
    final length = file.getUint16(p + 6);
    if (file.getUint32(p) != (2 << 24 | sampleRate) ||
        n == 0 ||
        n > 5120 ||
        frame + n > frames ||
        length != 40 + 16 * ((n + 19) ~/ 20) ||
        p + length > file.lengthInBytes) {
      throw invalid;
    }

    final needed = math.min(n, count - frame);
    for (var ch = 0; needed > 0 && ch < 2; ch++) {
      final offset = p + 8 + ch * 16;
      var a = file.getInt16(offset);
      var b = file.getInt16(offset + 2);
      var c = file.getInt16(offset + 4);
      var d = file.getInt16(offset + 6);
      var w = file.getInt16(offset + 8);
      var x = file.getInt16(offset + 10);
      var y = file.getInt16(offset + 12);
      var z = file.getInt16(offset + 14);
      var slice = p + 40 + ch * 8;
      for (var i = 0; i < needed; slice += 16) {
        var bits = file.getUint64(slice);
        final scale = (bits >>> 60) * 8;
        for (var j = 0; j < 20 && i < needed; j++, i++) {
          final residual = _residuals[scale + ((bits >> 57) & 7)];
          bits <<= 3;
          final prediction = (a * w + b * x + c * y + d * z).toSigned(32) >> 13;
          final v = (prediction + residual).clamp(-32768, 32767);
          out[(frame + i) * 2 + ch] = v;
          final step = residual >> 4;
          w += a < 0 ? -step : step;
          x += b < 0 ? -step : step;
          y += c < 0 ? -step : step;
          z += d < 0 ? -step : step;
          a = b;
          b = c;
          c = d;
          d = v;
        }
      }
    }
    p += length;
    frame += n;
  }
  if (p != file.lengthInBytes) throw invalid;
  return out;
}
