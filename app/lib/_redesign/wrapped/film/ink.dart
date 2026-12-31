import 'dart:math' as math;
import 'dart:typed_data';

import 'motion.dart';

/// One or more smooth curves: the start point, then six numbers for every cubic piece.
class Shape {
  final List<List<double>> curves = [];
  final List<bool> closed = [];
  void add(Shape o) {
    curves.addAll(o.curves);
    closed.addAll(o.closed);
  }

  /// The real edge of the curves, not of their control points (Path.getBounds gives the latter).
  (double, double, double, double) tightBounds() {
    var x0 = 1e18, y0 = 1e18, x1 = -1e18, y1 = -1e18;
    void see(double x, double y) {
      x0 = math.min(x0, x);
      y0 = math.min(y0, y);
      x1 = math.max(x1, x);
      y1 = math.max(y1, y);
    }

    double at(double a, double b, double c, double d, double t) {
      final u = 1 - t;
      return u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;
    }

    for (final c in curves) {
      see(c[0], c[1]);
      for (var i = 2; i < c.length; i += 6) {
        see(c[i + 4], c[i + 5]);
        for (var k = 0; k < 2; k++) {
          final a = c[i - 2 + k], b = c[i + k], e = c[i + 2 + k], d = c[i + 4 + k];
          final qa = -a + 3 * b - 3 * e + d, qb = 2 * (a - 2 * b + e), qc = b - a;
          final roots = <double>[];
          if (qa.abs() < 1e-9) {
            if (qb.abs() > 1e-9) roots.add(-qc / qb);
          } else {
            final disc = qb * qb - 4 * qa * qc;
            if (disc >= 0) {
              final s = math.sqrt(disc);
              roots
                ..add((-qb + s) / (2 * qa))
                ..add((-qb - s) / (2 * qa));
            }
          }
          for (final t in roots) {
            if (t <= 0 || t >= 1) continue;
            see(at(c[i - 2], c[i], c[i + 2], c[i + 4], t),
                at(c[i - 1], c[i + 1], c[i + 3], c[i + 5], t));
          }
        }
      }
    }
    return (x0, y0, x1, y1);
  }
}

/// A smooth curve through points (Catmull-Rom to cubic). A corner keeps its point sharp.
Shape smooth(List<P> pts, {bool closed = true, double k = .5, bool Function(int)? corner}) {
  final n = pts.length, m = closed ? n : n - 1;
  P get(int i) => closed ? pts[(i + n) % n] : pts[i < 0 ? 0 : (i > n - 1 ? n - 1 : i)];
  bool sharp(int i) => corner != null && corner(i % n);
  final d = Float64List(2 + 6 * m)
    ..[0] = r2(pts[0].$1)
    ..[1] = r2(pts[0].$2);
  var j = 2;
  for (var i = 0; i < m; i++) {
    final p0 = get(i - 1), p1 = get(i), p2 = get(i + 1), p3 = get(i + 2);
    final a = sharp(i), b = sharp(i + 1);
    d[j++] = r2(a ? p1.$1 : p1.$1 + (p2.$1 - p0.$1) * k / 3);
    d[j++] = r2(a ? p1.$2 : p1.$2 + (p2.$2 - p0.$2) * k / 3);
    d[j++] = r2(b ? p2.$1 : p2.$1 - (p3.$1 - p1.$1) * k / 3);
    d[j++] = r2(b ? p2.$2 : p2.$2 - (p3.$2 - p1.$2) * k / 3);
    d[j++] = r2(p2.$1);
    d[j++] = r2(p2.$2);
  }
  return Shape()
    ..curves.add(d)
    ..closed.add(closed);
}

P _mid(double len, double bend, double u) =>
    (bend * len * u * u, -len * u * (1 - .06 * bend.abs() * u));

/// Width along a leaf, as a fraction of its widest part.
double leafProfile(double u) {
  final v = math.max(0.0, (u - .1) / .9);
  return math.pow(math.sin(math.pi * math.pow(v, .8)), .9) * (1 - .12 * v) + .045;
}

(List<P>, List<P>, P) _leafPoints(double len, double width, double bend, int seed) {
  final big = len > 28, steps = big ? 8 : 6, rough = big ? .018 : .05;
  final r = Rng(seed);
  P normal(double u) {
    final a = _mid(len, bend, math.max(0, u - .01)), b = _mid(len, bend, math.min(1, u + .01));
    final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
    var h = hypot(dx, dy);
    if (h == 0) h = 1;
    return (-dy / h, dx / h);
  }

  final left = <P>[], right = <P>[];
  for (var i = 1; i < steps; i++) {
    final u = i / steps, p = _mid(len, bend, u), n = normal(u), w = leafProfile(u) * width / 2;
    final a = w * (1 + rough * (r() * 2 - 1) * 2), b = w * (.88 + rough * (r() * 2 - 1) * 2);
    left.add((p.$1 + n.$1 * a, p.$2 + n.$2 * a));
    right.add((p.$1 - n.$1 * b, p.$2 - n.$2 * b));
  }
  return (left, right.reversed.toList(), _mid(len, bend, 1));
}

/// The same cut and paper vein at every stage of the year.
Shape leafShape(double len, double width, double bend, int seed) {
  final s = leaf(len, width, bend, seed);
  if (len > 6) s.add(slit(len, bend, math.min(1.05, .2 + len * .0125)));
  return s;
}

/// A leaf grows upward from the origin.
Shape leaf(double len, double width, double bend, int seed) {
  final (a, b, tip) = _leafPoints(len, width, bend, seed);
  return smooth([(0, 0), ...a, tip, ...b], corner: (i) => i == 0 || i == a.length + 1);
}

/// The leaf's edge without its foot: the rim of page round the largest leaves.
Shape rimOf(double len, double width, double bend, int seed) {
  final (a, b, tip) = _leafPoints(len, width, bend, seed);
  a.removeAt(0);
  b.removeLast();
  return smooth([...a, tip, ...b], closed: false, corner: (i) => i == a.length);
}

/// The thin slit along the middle of a leaf. It runs the other way round, so it is a hole.
Shape slit(double len, double bend, [double w = .55, double a = .17, double b = .86]) {
  const n = 6;
  final left = <P>[], right = <P>[];
  for (var i = 1; i < n; i++) {
    final p = _mid(len, bend, a + (b - a) * i / n);
    final k = w * math.pow(math.sin(math.pi * math.pow(i / n, .85)), .75);
    left.add((p.$1 + k, p.$2));
    right.add((p.$1 - k, p.$2));
  }
  final pts = [_mid(len, bend, a), ...left, _mid(len, bend, b), ...right.reversed];
  return smooth(pts.reversed.toList(), corner: (i) => i == pts.length - 1 || i == n - 1);
}

Shape dot(double radius, int seed) => _round(radius, seed, 7, .24, .94, .5);

/// A rounder drop, for the money that comes back.
Shape bead(double radius, int seed) => _round(radius, seed, 8, .06, .97, .53);

Shape _round(double radius, int seed, int n, double rough, double flat, double k) {
  final r = Rng(seed), o = r() * 6, pts = <P>[];
  for (var i = 0; i < n; i++) {
    final a = o + i / n * 2 * math.pi, q = radius * (1 + (r() - .5) * rough);
    pts.add((math.cos(a) * q, math.sin(a) * q * flat));
  }
  return smooth(pts, k: k);
}

/// A pen ring left open, with room for a bead.
Shape openRing(double radius, int seed, double g, double gap) {
  const n = 13;
  final r = Rng(seed), half = gap / 2 / radius, e = 1 + (r() - .5) * .1, pts = <P>[];
  for (var i = 0; i <= n; i++) {
    final a = g + half + (2 * math.pi - 2 * half) * i / n;
    final q = radius * (1 + (r() - .5) * .045);
    pts.add((math.cos(a) * q * e, math.sin(a) * q / e));
  }
  return smooth(pts, closed: false);
}

/// Adey abeba: eight long petals, each with the way it points in degrees.
List<(Shape, double)> adey(double radius, int seed) {
  final r = Rng(seed), out = <(Shape, double)>[];
  for (var i = 0; i < 8; i++) {
    final a = i / 8 * 360 + (r() - .5) * 9,
        len = radius * (1 + (r() - .5) * .12),
        w = radius * .235;
    final pts = <P>[
      (0, -radius * .2),
      (w * .62, -len * .48),
      (w, -len * .8),
      (w * .55, -len * .985),
      (0, -len),
      (-w * .55, -len * .985),
      (-w, -len * .8),
      (-w * .62, -len * .48),
    ];
    out.add((smooth(pts, corner: (j) => j == 0), a));
  }
  return out;
}

/// A stem close up is a shape, not a line: wide at the ground, thin at the tip.
Shape ribbon(List<P> p0, double wa, double wb) {
  final last = p0.last, lim = math.max(.35, math.max(wa, wb) * .45), p = [p0.first];
  double far(P a, P b) => hypot(a.$1 - b.$1, a.$2 - b.$2);
  for (var i = 1; i < p0.length - 1; i++) {
    if (far(p.last, p0[i]) > lim && far(last, p0[i]) > lim) p.add(p0[i]);
  }
  p.add(last);
  final n = p.length, left = <P>[], right = <P>[];
  for (var i = 0; i < n; i++) {
    final a = p[math.max(0, i - 1)], b = p[math.min(n - 1, i + 1)];
    var h = far(a, b);
    if (h == 0) h = 1;
    final dx = (b.$1 - a.$1) / h, dy = (b.$2 - a.$2) / h, w = (wa + (wb - wa) * i / (n - 1)) / 2;
    left.add((p[i].$1 - dy * w, p[i].$2 + dx * w));
    right.add((p[i].$1 + dy * w, p[i].$2 - dx * w));
  }
  final a = p[n - 2], b = p[n - 1];
  var h = far(a, b);
  if (h == 0) h = 1;
  final tip = (b.$1 + (b.$1 - a.$1) / h * wb * .55, b.$2 + (b.$2 - a.$2) / h * wb * .55);
  final q = [...left, tip, ...right.reversed];
  return smooth(q, corner: (i) => i == 0 || i == n - 1 || i == n + 1 || i == q.length - 1);
}

/// Points in between, on the same smooth curve.
List<P> finer(List<P> pts, int k) {
  final out = <P>[], n = pts.length;
  for (var i = 0; i < n - 1; i++) {
    final a = pts[math.max(0, i - 1)], b = pts[i], c = pts[i + 1], e = pts[math.min(n - 1, i + 2)];
    double at(double a, double b, double c, double e, double u) =>
        .5 *
        (2 * b +
            (c - a) * u +
            (2 * a - 5 * b + 4 * c - e) * u * u +
            (3 * b - a - 3 * c + e) * u * u * u);
    for (var q = 0; q < k; q++) {
      final u = q / k;
      out.add((at(a.$1, b.$1, c.$1, e.$1, u), at(a.$2, b.$2, c.$2, e.$2, u)));
    }
  }
  return out..add(pts.last);
}
