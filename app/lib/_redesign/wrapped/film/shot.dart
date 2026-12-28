import 'dart:math' as math;
import 'dart:typed_data';

import 'ink.dart';
import 'motion.dart';

const double _cx = 270, _cy = 480;

/// size, then the point of the drawing, then where that point sits on the screen
typedef View = (double, double, double, double, double);

/// A camera move towards a changing subject.
class Shot {
  Shot(this.t0, this.t1, this.to, [Fn? ease]) : ease = ease ?? bez(.65, 0, .25, 1);
  final double t0, t1;
  final View Function(double) to;
  final Fn ease;
}

/// Rotation about a point in the drawing.
class Roll {
  Roll(this.a, this.b, this.turn, this.wx, this.wy);
  final double a, b, wx, wy;
  final Fn turn;
}

/// A continuous view sampled twice per frame.
class Camera {
  Camera(this.shots, {required double dur, required View from, this.punch, this.rolls = const []})
      : _from = from,
        _n = (dur * 60).ceil() * 2 + 3 {
    _tab = Float64List(_n * 4);
    for (var i = 0; i < _n; i++) {
      final (s, x, y, r) = _raw(i / 120);
      _tab
        ..[i * 4] = s
        ..[i * 4 + 1] = x
        ..[i * 4 + 2] = y
        ..[i * 4 + 3] = r;
    }
  }
  final List<Shot> shots;
  final List<Roll> rolls;
  final (double, double, double) Function(double)? punch;
  final View _from;
  final int _n;
  late final Float64List _tab;

  static (double, double, double) _t(View v) =>
      (v.$1, v.$4 - _cx - v.$1 * (v.$2 - _cx), v.$5 - _cy - v.$1 * (v.$3 - _cy));

  static (double, double, double) _mix(
      (double, double, double) a, (double, double, double) b, double k) {
    if (k <= 0) return a;
    if (k >= 1) return b;
    final s = math.exp(math.log(a.$1) + (math.log(b.$1) - math.log(a.$1)) * k);
    final w = math.log(b.$1 / a.$1).abs() < .02 ? k : (s - a.$1) / (b.$1 - a.$1);
    return (s, a.$2 + (b.$2 - a.$2) * w, a.$3 + (b.$3 - a.$3) * w);
  }

  (double, double, double, double) _raw(double t) {
    var c = _t(_from);
    for (final m in shots) {
      if (t < m.t0) break;
      c = _mix(c, _t(m.to(t)), t >= m.t1 ? 1 : m.ease((t - m.t0) / (m.t1 - m.t0)));
    }
    var (s, x, y) = c;
    var r = 0.0;
    for (final m in rolls) {
      if (t < m.a || t > m.b) continue;
      final g = m.turn(t);
      if (g == 0) continue;
      r += g;
      final px = _cx + s * (m.wx - _cx) + x, py = _cy + s * (m.wy - _cy) + y;
      final co = math.cos(g * deg), si = math.sin(g * deg), u = x + _cx - px, v = y + _cy - py;
      x = co * u - si * v + px - _cx;
      y = si * u + co * v + py - _cy;
    }
    if (punch != null) {
      final (k, sx, sy) = punch!(t);
      if (k != 1) {
        s *= k;
        x = (x + _cx - sx) * k + sx - _cx;
        y = (y + _cy - sy) * k + sy - _cy;
      }
    }
    return (s, x, y, r);
  }

  (double, double, double, double) state(double t) {
    final u = clamp(t * 120, 0, _n - 2), i = u.floor(), k = u - i, a = i * 4;
    double v(int j) => k < 1e-6 ? _tab[a + j] : _tab[a + j] + (_tab[a + 4 + j] - _tab[a + j]) * k;
    return (v(0), v(1), v(2), v(3));
  }

  /// Ease back before a growing tip reaches the edge, then rejoin the
  /// planned zoom. The two curves meet with zero relative velocity.
  void protect(double start, double stop, P? Function(double) tip) {
    final a = (start * 120).ceil(), b = (stop * 120).floor();
    final scale = List<double>.filled(b - a + 1, 1);
    for (var i = a; i <= b; i++) {
      final p = tip(i / 120);
      if (p == null) continue;
      final (x, y) = see(p, i / 120);
      final k = math.max(1.0, math.max((x - 270).abs() / 242, (y - 354).abs() / 324));
      if (k == 1) continue;
      for (var j = math.max(a, i - 38); j <= math.min(b, i + 48); j++) {
        final u = s01((j - i).abs() / (j < i ? 38 : 48));
        scale[j - a] = math.min(scale[j - a], mix(1 / k, 1, u));
      }
    }
    for (var i = a; i <= b; i++) {
      final k = mix(1, scale[i - a], s01((i - a) / 18) * s01((b - i) / 18));
      _tab[i * 4] *= k;
      _tab[i * 4 + 1] *= k;
      _tab[i * 4 + 2] = (_tab[i * 4 + 2] + 126) * k - 126;
    }
  }

  /// From the drawing to the screen.
  P see(P p, double t) {
    final (s, x, y, r) = state(t);
    final c = math.cos(r * deg) * s, n = math.sin(r * deg) * s, u = p.$1 - _cx, v = p.$2 - _cy;
    return (_cx + c * u - n * v + x, _cy + n * u + c * v + y);
  }

  /// And back.
  P back(P q, double t) {
    final (s, x, y, r) = state(t);
    final c = math.cos(r * deg) / s, n = math.sin(r * deg) / s;
    final u = q.$1 - _cx - x, v = q.$2 - _cy - y;
    return (_cx + c * u + n * v, _cy - n * u + c * v);
  }
}

/// A page of a new colour that grows out of the mark that mattered.
class ColourPage {
  ColourPage({
    required this.t0,
    required this.dur,
    required this.middle,
    this.radius = 1080,
    Fn? ease,
    this.seed = 3,
  }) : _go = ease ?? bez(.5, 0, .35, 1) {
    final (a, b, c, d) = blob().tightBounds();
    _mx = (a + c) / 2;
    _my = (b + d) / 2;
  }
  final double t0, dur, radius;
  final P Function(double) middle;
  final int seed;
  final Fn _go;
  static const _turn = -28.0, _s0 = .008;
  static final _turnGo = bez(.2, .6, .3, 1);
  late final double _mx, _my;
  P get origin => (_mx, _my);
  double get t1 => t0 + dur;

  double _edge(double a) =>
      radius * (1 + .032 * math.sin(a * 3 + seed) + .022 * math.sin(a * 5 + seed * 2));

  Shape blob() {
    const n = 14;
    double r1(double v) => double.parse(v.toStringAsFixed(1));
    final p = [
      for (var i = 0; i < n; i++)
        (
          math.cos(i / n * 2 * math.pi) * _edge(i / n * 2 * math.pi),
          math.sin(i / n * 2 * math.pi) * _edge(i / n * 2 * math.pi)
        )
    ];
    P g(int i) => p[(i + n) % n];
    final d = [r1(p[0].$1), r1(p[0].$2)];
    for (var i = 0; i < n; i++) {
      final a = g(i - 1), b = g(i), c = g(i + 1), e = g(i + 2);
      d.addAll([
        b.$1 + (c.$1 - a.$1) / 6,
        b.$2 + (c.$2 - a.$2) / 6,
        c.$1 - (e.$1 - b.$1) / 6,
        c.$2 - (e.$2 - b.$2) / 6,
        c.$1,
        c.$2
      ].map(r1));
    }
    return Shape()
      ..curves.add(d)
      ..closed.add(true);
  }

  double size(double t) => t < t0 ? 0 : math.max(_s0, _go((t - t0) / dur));
  P mid(double t) => t < t0 ? middle(t0) : middle(math.min(t, t0 + dur));
  double angle(double t) => _turn * (1 - _turnGo((t - t0) / dur)) * deg;

  /// Is this point of the screen on the page? Measured on its real, uneven edge.
  bool has(P q, double t) {
    final k = size(t);
    if (k <= 0) return false;
    if (k >= 1) return true;
    final c = mid(t), dx = (q.$1 - c.$1) / k, dy = (q.$2 - c.$2) / k, far = dx * dx + dy * dy;
    if (far < radius * .93 * radius * .93) return true;
    if (far > radius * 1.08 * radius * 1.08) return false;
    final g = -angle(t), co = math.cos(g), si = math.sin(g);
    final x = dx * co - dy * si + _mx, y = dx * si + dy * co + _my;
    return hypot(x, y) <= _edge(math.atan2(y, x));
  }

  /// That same edge as points of the screen.
  List<P> edge(double t, [int n = 120]) {
    final k = size(t), c = mid(t), g = -angle(t), co = math.cos(g), si = math.sin(g);
    return [
      for (var i = 0; i < n; i++)
        () {
          final w = i / n * 2 * math.pi, q = _edge(w);
          final x = math.cos(w) * q - _mx, y = math.sin(w) * q - _my;
          return (c.$1 + (x * co + y * si) * k, c.$2 + (-x * si + y * co) * k);
        }()
    ];
  }
}

/// One stroke of the pen, and the same curve walked in small steps.
class Stroke {
  Stroke(this.shape, this._w, this._t);
  final Shape shape;
  final List<P> _w;
  final List<double> _t;
  double get length => _t.last;
  P at(double l) {
    final t = clamp(l, 0, length);
    var lo = 1, i = _t.length - 1;
    while (lo < i) {
      final mid = (lo + i) ~/ 2;
      if (_t[mid] < t) {
        lo = mid + 1;
      } else {
        i = mid;
      }
    }
    final f = (t - _t[i - 1]) / math.max(1e-6, _t[i] - _t[i - 1]);
    return (
      _w[i - 1].$1 + (_w[i].$1 - _w[i - 1].$1) * f,
      _w[i - 1].$2 + (_w[i].$2 - _w[i - 1].$2) * f
    );
  }
}

typedef Dot3 = (double, double, bool);

/// A name written with one pen: strokes in, places along the writing out.
class NameVine {
  NameVine(List<List<Dot3>> strokes, List<P> bowlCentres,
      {List<int>? letters,
      this.xHeight = 114,
      double x = 37,
      double y = 478,
      double s = .834,
      double sy = 1.14,
      double tilt = -3}) {
    final co = math.cos(tilt * deg), si = math.sin(tilt * deg);
    P put(double px, double py) {
      final u = (px + 13) * s, v = py * sy;
      return (x + u * co - v * si, y + u * si + v * co);
    }

    this.letters = letters ?? List.generate(strokes.length, (i) => i);
    for (final pts in strokes) {
      final p = [for (final q in pts) put(q.$1, q.$2)];
      this.strokes.add(_walk(p, [for (final q in pts) q.$3]));
    }
    for (final q in this.strokes) {
      from.add(from.last + q.length);
    }
    for (final b in bowlCentres) {
      final (bx, by) = put(b.$1, b.$2);
      bowls.add((bx, by, 36 * s, 50 * sy));
    }
  }
  final double xHeight;
  double get penWidth => 4.2 * xHeight / 114;
  late final List<int> letters;
  final strokes = <Stroke>[], from = <double>[0], bowls = <(double, double, double, double)>[];
  double get total => from.last;

  static Stroke _walk(List<P> p, List<bool> sharp) {
    const n = 36, k = .5;
    P g(int i) => p[i < 0 ? 0 : (i > p.length - 1 ? p.length - 1 : i)];
    final w = <P>[], t = <double>[0];
    for (var i = 0; i < p.length - 1; i++) {
      final p0 = g(i - 1), p1 = g(i), p2 = g(i + 1), p3 = g(i + 2);
      final c1 = sharp[i] ? p1 : (p1.$1 + (p2.$1 - p0.$1) * k / 3, p1.$2 + (p2.$2 - p0.$2) * k / 3);
      final c2 =
          sharp[i + 1] ? p2 : (p2.$1 - (p3.$1 - p1.$1) * k / 3, p2.$2 - (p3.$2 - p1.$2) * k / 3);
      for (var j = i > 0 ? 1 : 0; j <= n; j++) {
        final e = j / n, u = 1 - e;
        final a = u * u * u, b = 3 * u * u * e, c = 3 * u * e * e, d = e * e * e;
        final q = (
          a * p1.$1 + b * c1.$1 + c * c2.$1 + d * p2.$1,
          a * p1.$2 + b * c1.$2 + c * c2.$2 + d * p2.$2
        );
        if (w.isNotEmpty) t.add(t.last + hypot(q.$1 - w.last.$1, q.$2 - w.last.$2));
        w.add(q);
      }
    }
    return Stroke(smooth(p, closed: false, corner: (i) => sharp[i]), w, t);
  }

  int on(double l) {
    var i = 0;
    while (i < strokes.length - 1 && l > from[i + 1]) {
      i++;
    }
    return i;
  }

  P at(double l) {
    final i = on(l);
    return strokes[i].at(l - from[i]);
  }

  double angle(double l) {
    final i = on(l), b = from[i], p = strokes[i].at(l - b - 2.5), q = strokes[i].at(l - b + 2.5);
    return math.atan2(q.$2 - p.$2, q.$1 - p.$1);
  }
}

/// Where a leaf lands on a stroke.
class NameLeaf {
  NameLeaf(this.p, this.u, this.len, this.side, this.t, this.q, this.l);
  final P p, u;
  final double len, side, t, q, l;
}

/// Each leaf takes its turn along the writing and looks for clear paper.
List<NameLeaf> nameLeaves(NameVine v, List<double> lens) {
  final n = lens.length, step = v.total / n, out = <NameLeaf>[];
  final line = <(double, double, double, int)>[];
  for (var l = 0.0; l < v.total; l += 3) {
    final p = v.at(l);
    line.add((p.$1, p.$2, l, v.on(l)));
  }
  var last = 1.0;
  for (var j = 0; j < n; j++) {
    final len = lens[j];
    NameLeaf? best;
    var score = -1e9;
    for (var o = -.46; o <= .46; o += .115) {
      final l = (j + .5 + o) * step, p = v.at(l), a = v.angle(l), st = v.on(l);
      final e = math.min(l - v.from[st], v.from[st + 1] - l);
      // Beyond seven units extra clearance no longer affects the choice.
      final reach = len * 1.2 + 9;
      final nearby = [
        for (final w in line)
          if ((w.$1 - p.$1).abs() <= reach &&
              (w.$2 - p.$2).abs() <= reach &&
              !(w.$4 == st && (w.$3 - l).abs() < len * 1.25 + 4))
            w
      ];
      final neighbours = [
        for (final z in out)
          if ((z.p.$1 - p.$1).abs() <= reach + z.len * 1.2 &&
              (z.p.$2 - p.$2).abs() <= reach + z.len * 1.2)
            z
      ];
      for (final sd in const [1.0, -1.0]) {
        for (final t in const [38.0, 50.0, 62.0, 76.0]) {
          final q = a + sd * t * deg, u = (math.cos(q), math.sin(q));
          P pt(double k) => (p.$1 + u.$1 * len * k, p.$2 + u.$2 * len * k);
          var c = 7.0;
          for (final k in const [.45, .75, 1.0]) {
            final m = pt(k);
            for (final w in nearby) {
              if ((w.$1 - m.$1).abs() > c + (k == 1 ? 1 : len * .2)) continue;
              c = math.min(c, hypot(w.$1 - m.$1, w.$2 - m.$2) - (k == 1 ? 1 : len * .2));
            }
            for (final z in neighbours) {
              for (final zk in const [.3, .65, 1.0]) {
                final d =
                    hypot(z.p.$1 + z.u.$1 * z.len * zk - m.$1, z.p.$2 + z.u.$2 * z.len * zk - m.$2);
                c = math.min(c, d - (k == 1 ? 2 : len * .2) - z.len * .2);
              }
            }
          }
          final mm = pt(.55), tip = pt(1);
          final inside = v.bowls.any((b) {
            final x = (mm.$1 - b.$1) / b.$3, y = (mm.$2 - b.$2) / b.$4;
            return x * x + y * y < 1;
          });
          final edge = math.max(0, math.max(22 - tip.$1, tip.$1 - 518));
          final s = math.min(7, c) * 3 -
              (inside ? 9 : 0) -
              edge * 4 -
              o.abs() * 5 -
              (t - 52).abs() * .05 +
              (sd != last ? 3.2 : 0) -
              (e < 3 ? 6 : 0);
          if (s > score) {
            score = s;
            best = NameLeaf(p, u, len, sd, t, q, l);
          }
        }
      }
    }
    last = best!.side;
    out.add(best);
  }
  return out;
}
