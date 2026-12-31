part of 'film.dart';

double _advance(String ch) => (_alphabet[ch]?.$1 ?? 180) + 64;

// Beyond three times the usual height-to-width ratio the narrow counters close.
bool _fitsLine(String name) => name.split('').fold<double>(0, (w, ch) => w + _advance(ch)) <= 8600;

NameVine _name(String name) {
  if (name == 'Hana') return NameVine(_hana, [(191, -51), (443, -51)]);
  final strokes = <List<Dot3>>[], letters = <int>[];
  var x = 0.0;
  for (final (i, ch) in name.split('').indexed) {
    final glyph = _alphabet[ch];
    if (glyph != null) {
      final paths = glyph.$2.split('M').skip(1);
      for (final path in ch == 't' ? paths.toList().reversed : paths) {
        final v = path.trim().split(RegExp(r'\s+')).map(double.parse).toList();
        final pts = <P>[];
        for (var j = 0; j < v.length - 1; j += 2) {
          // Leave the bowls as drawn, with a little more reach above them.
          final h = v[j + 1];
          final y = ch.toUpperCase() == ch
              ? h * 1.24
              : 'ij'.contains(ch)
                  ? h
                  : h + .77 * math.max(h - 445, 0);
          final p = (x + v[j] + .044 * y, 11 * math.sin(i * 2.3) - y);
          if (pts.isEmpty || pts.last != p) pts.add(p);
        }
        if (pts.length < 2) continue;
        if (ch == 'l' || ch == 'T' && path == paths.last || ch == 'K' && path == paths.first) {
          // Lift the pen off a bare downstroke with a short, open turn.
          final (end, base) = pts.removeLast();
          final side = ch == 'l' ? 1 : -1;
          pts.addAll([
            (end, base - 65),
            (end + 10 * side, base - 18),
            (end + 35 * side, base),
            (end + 62 * side, base - 6)
          ]);
        }
        if (i == 0 && strokes.isEmpty && ch == 'E') {
          pts.insertAll(0, _curl(pts.first, 1, false, false).reversed);
        }
        if (i == 0 && strokes.isEmpty && 'ABHIKLMNPRSTUWXYZ'.contains(ch)) {
          final tail = _curl(pts.first, -1, pts.first.$2 < -400, !'BISTXYZ'.contains(ch));
          pts.insertAll(0, tail.reversed);
        }
        if (i == name.length - 1 &&
            'acehmntuxz'.contains(ch) &&
            (ch == 't' ? path == paths.first : path == paths.last)) {
          if ('cet'.contains(ch)) pts.removeLast();
          pts.addAll(_curl(pts.last, 1, false, false));
        }
        strokes.add(_penStroke(pts, strokes.length));
        letters.add(i);
      }
    }
    x += _advance(ch);
  }
  var left = 1e9, right = -1e9, top = 1e9, bottom = -1e9;
  for (final (x, y, _) in strokes.expand((p) => p)) {
    left = math.min(left, x);
    right = math.max(right, x);
    top = math.min(top, y);
    bottom = math.max(bottom, y);
  }
  final sx = math.min(.48, 460 / (right - left));
  // Keep some height in longer words even as the pen gets narrower.
  final sy =
      clamp(math.min(114 / 430 * _pow(sx / .148, .65), 298 / (bottom - top)), 68.4 / 430, .36);
  final cx = ((left + right) / 2 + 13) * sx, cy = (bottom + top) * sy / 2;
  final co = math.cos(-3 * deg), si = math.sin(-3 * deg);
  return NameVine(strokes, [],
      letters: letters,
      x: 270 - cx * co + cy * si,
      y: 353 - cy * co - cx * si,
      s: sx,
      sy: sy,
      xHeight: 430 * sy);
}

List<P> _curl(P p, int side, bool high, bool vertical) {
  const sweep = <P>[
    (52, -5),
    (112, -36),
    (142, -84),
    (126, -117),
    (87, -115),
    (74, -89),
    (95, -70)
  ];
  const hook = <P>[(12, 40), (65, 65), (117, 45), (131, 4), (105, -23), (65, -17), (60, 9)];
  return [for (final (x, y) in vertical ? hook : sweep) (p.$1 + x * side, p.$2 + (high ? -y : y))];
}

List<Dot3> _penStroke(List<P> points, int index) {
  final line = <Dot3>[];
  for (final (i, p) in points.indexed) {
    if (i > 0) {
      final a = points[i - 1], x = p.$1 - a.$1, y = p.$2 - a.$2, len = hypot(x, y);
      if (len > 245) {
        // Long pen strokes follow a shallow bow between their original joins.
        final bow = ((index + i).isEven ? 1 : -1) * math.min(25, len * .044) / len;
        for (final k in const [.33, .69]) {
          final turn = bow * (k < .5 ? 1 : .25);
          line.add((a.$1 + x * k - y * turn, a.$2 + y * k + x * turn, false));
        }
      }
    }
    line.add((p.$1, p.$2, false));
  }
  // Preserve the pen's corners where a smooth spline would loop back.
  for (var j = 1; j < line.length - 1; j++) {
    final (x, y, _) = line[j];
    final a = line[j - 1], b = line[j + 1];
    final u = x - a.$1, v = y - a.$2, dx = b.$1 - x, dy = b.$2 - y;
    final turn = hypot(u, v) * hypot(dx, dy);
    if (u * dx + v * dy < (turn < 3900 ? -.18 : .38) * turn) line[j] = (x, y, true);
  }
  return line;
}
