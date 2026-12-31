part of 'film.dart';

// A stroke has two distances. Ink follows physical length, while the
// writer spends more time turning the nib than crossing a straight.
class _PenLine {
  _PenLine(List<P> p, {double spacing = 2.2}) {
    final corners = <int>{};
    for (var i = 1; i < p.length - 1; i++) {
      final a = p[i - 1], q = p[i], b = p[i + 1];
      final dot = (q.$1 - a.$1) * (b.$1 - q.$1) + (q.$2 - a.$2) * (b.$2 - q.$2);
      if (dot < .05 * _dist(a, q) * _dist(q, b)) corners.add(i);
    }
    path = smooth(p, closed: false, corner: corners.contains);
    for (var i = 0; i < p.length - 1; i++) {
      final a = p[i],
          b = p[i + 1],
          prev = p[math.max(0, i - 1)],
          next = p[math.min(p.length - 1, i + 2)];
      final c = corners.contains(i) ? a : _offset(a, (b.$1 - prev.$1) / 6, (b.$2 - prev.$2) / 6);
      final d =
          corners.contains(i + 1) ? b : _offset(b, (a.$1 - next.$1) / 6, (a.$2 - next.$2) / 6);
      final n = math.max(2, (_dist(a, b) / spacing).ceil());
      for (var j = i == 0 ? 0 : 1; j <= n; j++) {
        final t = j / n, u = 1 - t;
        double at(double x, double v, double w, double y) =>
            u * u * u * x + 3 * u * u * t * v + 3 * u * t * t * w + t * t * t * y;
        final point = (at(a.$1, c.$1, d.$1, b.$1), at(a.$2, c.$2, d.$2, b.$2));
        if (points.isNotEmpty) lengths.add(lengths.last + _dist(points.last, point));
        points.add(point);
      }
    }
    for (var i = 1; i < points.length; i++) {
      final a = direction(i - 1), b = direction(i);
      final bend = math.min(1.4, ((a - b + math.pi) % _tau - math.pi).abs());
      work.add(work.last + lengths[i] - lengths[i - 1] + 3.9 * bend);
    }
  }
  late final Shape path;
  final points = <P>[], lengths = <double>[0], work = <double>[0];
  double from = 0;
  double get length => lengths.last;
  double get to => from + work.last;
  double direction(int i) {
    final a = points[math.max(0, i - 1)], b = points[math.min(points.length - 1, i + 1)];
    return math.atan2(b.$2 - a.$2, b.$1 - a.$1);
  }

  double progress(double at) {
    if (at <= from) return 0;
    if (at >= to) return 1;
    var lo = 0, hi = work.length - 1;
    while (hi - lo > 1) {
      final i = (lo + hi) ~/ 2;
      if (work[i] + from < at) {
        lo = i;
      } else {
        hi = i;
      }
    }
    return mix(lengths[lo], lengths[hi], (at - from - work[lo]) / (work[hi] - work[lo])) / length;
  }
}

class _Sprout {
  _Sprout(this.line, this.index, this.turn, this.side, this.room, this.score);
  final _PenLine line;
  final int index, side;
  final double turn, room, score;
  late final double length;
  P get foot => line.points[index];
  late final mid = _polar(foot, turn, length * .55);
}

// Score both sides of every other pen sample. A nearby stroke obstructs
// the entire widening cone of a leaf, including the counters of letters.
List<_Sprout> _onLetters(List<_PenLine> lines, int want, double em, Rng r, P base) {
  final points = [
    for (final line in lines)
      for (final (i, p) in line.points.indexed) (line, i, p)
  ];
  final options = <_Sprout>[];
  final nearby = <P>[];
  for (var k = 0; k < points.length; k += 2) {
    final (line, i, p) = points[k];
    if (line.length < em * .22) continue;
    final angle = line.direction(i);
    nearby.clear();
    for (final (other, j, q) in points) {
      final x = q.$1 - p.$1, y = q.$2 - p.$2;
      if (x.abs() > em * .5 || y.abs() > em * .5) continue;
      if (line == other && (line.lengths[i] - line.lengths[j]).abs() < 9) continue;
      nearby.add((x, y));
    }
    for (final side in [1, -1]) {
      for (final tilt in [42, 54, 66]) {
        final a = angle + side * tilt * deg, x = math.cos(a), y = math.sin(a);
        var room = em * .34;
        for (final (dx, dy) in nearby) {
          final along = dx * x + dy * y;
          if (along <= 0 || along > em * .4) continue;
          if ((dx * y - dy * x).abs() < 2.6 + along * .42) room = math.min(room, along - 2.5);
        }
        room = math.min(room, x < 0 ? (p.$1 - 20) / -x : (520 - p.$1) / x);
        final ty = (p.$2 + y * em * .15 - base.$2 + (p.$1 - base.$1) * math.tan(1.6 * deg)) / em;
        final outside = ty < -.52
            ? 6.5 + math.min(3.0, (-.52 - ty) * 18)
            : ty > .035
                ? 5.5
                : 0.0;
        final score = math.min(room, em * .24) * .7 + outside - (tilt - 54).abs() * .04 + r() * 1.2;
        options.add(_Sprout(line, i, a, side, room, score));
      }
    }
  }
  options.sort((a, b) => b.score.compareTo(a.score));
  final leaves = <_Sprout>[];
  for (final o in options) {
    if (leaves.length >= want) break;
    final len = math.min(o.room * .86, em * (.135 + .075 * r()));
    if (len < em * .098) continue;
    o.length = len;
    if (leaves.any((z) =>
        _dist(z.mid, o.mid) < (z.length + len) * .5 + em * .03 ||
        _dist(z.foot, o.foot) < em * .115)) {
      continue;
    }
    leaves.add(o);
  }
  return leaves;
}

_PenLine _flourish(P start, int left, double em, double len, List<_Sprout> leaves, Rng r) {
  final t = em / 102;
  final knots = [start, _offset(start, 10 * t, -13 * t), _offset(start, 25 * t, -18 * t)];
  final density =
      left <= 2 || left * t * 5.2 <= len + 6 * t ? 1.0 : left * t * 5.2 / math.max(1, len);
  final folds = clamp(density, 1, 4.6);
  if (len > 14 * t) {
    final n = math.max(1, (len / (62 * t)).round()) * 2;
    for (var i = 1; i <= n; i++) {
      final u = i / n;
      final reach = folds <= 1 ? 1.0 : .86 + .26 * math.sin(i * 1.9);
      knots.add(_offset(start, 25 * t + len * u,
          (-15 + (i.isOdd ? 6.5 : -4.5) * folds * reach * (1 - .35 * u) - u * 7) * t));
    }
  }
  final end = knots.last, radius = 9.5 * t;
  for (var j = 1; j <= 9; j++) {
    knots.add(
        _polar(_offset(end, 12 * t, -radius * .55), (90 - j * 52) * deg, radius * (1 - j * .082)));
  }
  final line = _PenLine(knots, spacing: density > 1.2 ? .55 : 2.2);
  final straight = line.length - 5.1 * radius;
  var i = 1;
  for (var j = 0; j < left; j++) {
    final at = left < 3 ? (14 + j * 11) * t : 9 * t + (straight - 9 * t) * (j + .2) / left;
    while (i < line.points.length - 1 && line.lengths[i] < at) {
      i++;
    }
    final a = line.points[i - 1], b = line.points[i], side = j.isOdd ? 1 : -1;
    final dir = math.atan2(b.$2 - a.$2, b.$1 - a.$1);
    leaves.add(_Sprout(line, i, dir + side * (50 + r() * 12) * deg, side, 0, 0)
      ..length = math.max(2.3, em * (.112 + .05 * r()) / math.max(1.0, math.sqrt(density))));
  }
  return line;
}
