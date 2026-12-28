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

extension _Sprigs on _Frame {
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
