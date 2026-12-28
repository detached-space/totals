part of 'film.dart';

extension _Glide on _Frame {
  void smallest(_Cut c, double beat) {
    final small = s.small;
    canvas.drawColor(_paper, BlendMode.src);
    final far = s.big.month != small.focus.month;
    final jump = kick((beat - 3.16) * _beat, 1, .30, .10, .57);
    if (small.reveal) {
      final k = bez(.56, 0, .29, 1)((beat - .5) / 1.54);
      final sway = kick((beat - 1.85) * _beat, .083, .27, .15, .75);
      release(small, 0, swing: k + sway, open: s01((beat - 1.03) / .73), jump: jump);
    } else if (far && beat < 1.14) {
      release(s.large, s01(beat / 1.14));
    } else {
      final k = s01((beat - (far ? 1.14 : .12)) / (far ? 1.31 : 2.33));
      final pass = (small.below && !far ? -1 : 1) * 49 * k * (1 - s01((beat - 2.45) / .55));
      final (x, y) = small.journey;
      release(small, far ? 1 - k : 0,
          open: far ? 1 : s01((beat - .18) / .88),
          shift: far ? (0, pass) : (x * (k - 1), y * (k - 1) + pass),
          jump: jump);
    }
    if (beat < 3) return;
    final copy = s.reel.copy(c.scene, amounts), end = c.end - .27;
    if (signed) drawPath(_logo, _ink);
    final tiny = small.byDay[small.focus.i]!.first;
    final dest = tiny.point(.82);
    final base = clamp(dest.$2 - 76, 165, 285);
    note(copy.note, 40, base, c.start + _bt(3.86), end, _ink, max: 184);
    final start = c.start + _bt(4.20);
    if (amounts) {
      note(copy.detail, 40, base + 36, start, end, _green, size: 34, bold: true, max: 175);
    } else {
      hiddenAmount(40, base + 36, start, end, _green, scale: 1.14);
    }
    final w = amounts ? math.min(175.0, width(copy.detail, _Face.bold, 34)) : 96.0;
    final x = math.max(139.0, 51 + w);
    final y = base + 36 - 9;
    pen(
        Path()
          ..moveTo(x, y)
          ..cubicTo(x + 66, y - 4, dest.$1 - 96, dest.$2 + 19, dest.$1 - 12, dest.$2 - 3),
        c.start + _bt(3.47),
        end,
        _ink);
    line(copy.first, 706, c.start + _bt(4.64), end, _ink);
    line(copy.second, 756, c.start + _bt(5.04), end, _ink);
  }
}
