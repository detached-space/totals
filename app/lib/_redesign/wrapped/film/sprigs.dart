part of 'film.dart';

// Distance along a curved stem drives both its growing tip and its branches.
class _Arc {
  _Arc(List<P> knots, {int detail = 6}) : points = finer(knots, detail) {
    for (var i = 1; i < points.length; i++) {
      distances.add(distances.last + _dist(points[i - 1], points[i]));
    }
  }
  final List<P> points;
  final distances = <double>[0];
  double get length => distances.last;
  P at(double t) {
    if (t <= 0) return points.first;
    if (t >= 1) return points.last;
    final d = t * length;
    var lo = 0, hi = points.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (distances[mid] < d) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return _lerp(points[lo], points[hi],
        (d - distances[lo]) / math.max(1e-6, distances[hi] - distances[lo]));
  }

  double angle(double t) {
    final a = at(t - .012), b = at(t + .012);
    return math.atan2(b.$2 - a.$2, b.$1 - a.$1);
  }
}

P _rotate(P p, P about, double a, [double k = 1]) {
  final x = (p.$1 - about.$1) * k, y = (p.$2 - about.$2) * k;
  return _offset(about, x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a));
}

// A sprig takes the place of a sum. Its width, leaf count and timing never
// depend on the digits. The finished drawing is reused on every page.
class _AmountSprig with _PathTransform {
  final stem = Path()
    ..moveTo(1, 2)
    ..cubicTo(21, -5, 43, 5, 66, -1);
  late final metric = stem.computeMetrics().first;
  static const tips = [
    // Distance along the stem, turn, length, width and curl.
    (.12, 42, 16.0, 8.6, -.16),
    (.19, 132, 15.0, 8.0, .12),
    (.37, 47, 18.0, 9.5, -.13),
    (.46, 128, 16.0, 8.6, .08),
    (.64, 43, 17.0, 9.0, -.16),
    (.73, 122, 15.0, 8.2, .09),
    (.96, 83, 20.0, 10.0, -.17),
  ];
  late final leaves = [
    for (final (i, (at, turn, len, w, bend)) in tips.indexed)
      (
        metric.getTangentForOffset(metric.length * at)!.position,
        turn * deg,
        _path(leaf(len, w, bend, 31 + i)..add(slit(len, bend, .79)))
      )
  ];
  late final grown = unfold(1);

  Path unfold(double u) {
    final path = Path();
    for (final (i, (p, angle, blade)) in leaves.indexed) {
      final k = s01((u - tips[i].$1 * .58) / .42);
      if (k == 0) break;
      add(path, blade, (p.dx, p.dy), mix(1.48, angle, k), k, k);
    }
    return path;
  }
}

final _amountSprig = _AmountSprig();

extension _Sprigs on _Frame {
  void hiddenAmount(double x, double y, double start, double end, Color color, {double scale = 1}) {
    if (t <= start || t >= end + .2) return;
    final out = exit(end);
    final ink = _fade(color, 1 - out);
    final sprig = _amountSprig, u = clamp((t - start) / .4);
    canvas.save();
    canvas.translate(x, y - 8 * scale - 6 * out);
    canvas.scale(scale);
    drawPath(_trim(sprig.stem, 0, clamp(u / .58), sprig.metric), ink, 1.9);
    drawPath(u == 1 ? sprig.grown : sprig.unfold(u), ink);
    canvas.restore();
  }

  void groundLine(double k, Color ink) {
    if (k <= 0) return;
    canvas.save();
    canvas.translate(0, 3.1);
    drawPath(_trim(art.ground, 0, k), ink, 1.1);
    canvas.restore();
  }

  void writing(_Cut c, Color ink, double start, {double? finish}) {
    final copy = s.reel.copy(c.scene, amounts);
    final end = finish ?? c.end - .29;
    line(copy.first, 706, c.start + _bt(start), end, ink);
    line(copy.second, 756, c.start + _bt(start + .43), end, ink);
    note(copy.note, 35, 802, c.start + _bt(start + 1.04), end, ink, max: 468);
  }

  String labelWidth(String name, double max, double size, bool bold) {
    final face = bold ? _Face.bold : _Face.hand;
    if (width(name, face, size) < max * 1.20) return name;
    final chars = name.runes.toList();
    while (chars.length > 1 && width('${String.fromCharCodes(chars)}…', face, size) > max * 1.14) {
      chars.removeLast();
    }
    return '${String.fromCharCodes(chars)}…';
  }
}
