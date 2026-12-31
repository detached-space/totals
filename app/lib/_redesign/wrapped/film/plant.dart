import 'dart:math' as math;
import 'dart:typed_data';

import 'ink.dart';
import 'motion.dart';

const double maxLeaf = 82;
double leafLength(double birr) => math.min(maxLeaf, .3 * math.pow(birr, .55).toDouble());

/// One day of the year, and where its mark sits on the vine (coil) and on its month (stem).
class Day {
  Day(this.i, this.month, this.day, this.spent, {this.quiet = false, this.big = false});
  final int i, month, day;
  final double spent;
  final bool quiet, big;
  double len = 0, width = 0, bend = 0, onCoil = 0, onStem = 0, onMonth = 0;
  late final (P, double) _standing, _coiled;
  double relCoil = 0, relStem = 0, rotCoil = 0, rotStem = 0;
  int side = 1, sideCoil = 1;

  /// When the curl of its month takes this day in, and when it lets it go again.
  double _shuts = 0, _opens = 0;
  double get shuts => _shuts;
  double get opens => _opens;
  double coilSize = 1, stemSize = 1;
  P coil = (0, 0), stem = (0, 0);

  /// A point of the leaf where it is drawn at rest: k = 0 foot, 1 tip.
  P tip({required bool coiled, double k = 1}) {
    final size = coiled ? coilSize : stemSize;
    final b = coiled ? coil : stem, r = coiled ? rotCoil : rotStem;
    final x = bend * len * k * k * size, y = -len * k * size;
    return (b.$1 + x * math.cos(r) - y * math.sin(r), b.$2 + x * math.sin(r) + y * math.cos(r));
  }

  Shape onLetter() => leaf(len, .4 * len + 1, bend, i + 99)..add(slit(len, bend, .031 * len));

  Shape shape() => leafShape(len, width, bend, i + 99);
}

/// A spiral parameterised by distance along the vine.
class Coil {
  Coil(
      {this.count = 365,
      int samples = 6000,
      this.cx = 270,
      this.cy = 354,
      double r0 = 19,
      double r1 = 226,
      double gap = 42,
      double end = 3.36})
      : _n = samples,
        _s = Float64List(samples + 1),
        _x = Float64List(samples + 1),
        _y = Float64List(samples + 1),
        _th = Float64List(samples + 1),
        _r0 = r0,
        _b = gap / (2 * math.pi) {
    final th1 = (r1 - r0) / _b;
    _a0 = end - th1;
    var s = 0.0;
    for (var i = 0; i <= _n; i++) {
      final th = th1 * i / _n, r = r0 + _b * th;
      _x[i] = cx + math.cos(_a0 + th) * r;
      _y[i] = cy + math.sin(_a0 + th) * r;
      if (i > 0) s += hypot(_x[i] - _x[i - 1], _y[i] - _y[i - 1]);
      _s[i] = s;
      _th[i] = th;
    }
    length = s;
    final n = (th1 / (13 * deg)).ceil(), pts = <P>[];
    for (var i = 0; i <= n; i++) {
      final k = jsRound(_n * i / n).toInt();
      pts.add((_x[k], _y[k]));
    }
    line = smooth(pts, closed: false);
  }
  final int count;
  final int _n;
  final double cx, cy, _r0, _b;
  late final double _a0, length;
  late final Shape line;
  final Float64List _s, _x, _y, _th;

  (int, double) _find(double q) {
    final t = clamp(q) * length;
    var lo = 0, hi = _n;
    while (lo < hi) {
      final m = (lo + hi) >> 1;
      if (_s[m] < t) {
        lo = m + 1;
      } else {
        hi = m;
      }
    }
    final i = math.max(1, lo), a = _s[i - 1], b = _s[i];
    return (i, b == a ? 0 : (t - a) / (b - a));
  }

  P at(double q) {
    final (i, k) = _find(q);
    return (_x[i - 1] + (_x[i] - _x[i - 1]) * k, _y[i - 1] + (_y[i] - _y[i - 1]) * k);
  }

  /// Direction of travel. It keeps growing, so it can be unwound.
  double angle(double q) {
    final (i, k) = _find(q);
    final th = _th[i - 1] + (_th[i] - _th[i - 1]) * k;
    return _a0 + th + math.pi / 2 - math.atan2(_b, _r0 + _b * th);
  }

  double q(num day) => (day + 1.15) / (count + 2);
}

/// A month standing on the ground.
class Stem {
  Stem(this.month, this.x, this.h, this.base, List<Day> days) {
    reach = days.fold(0.0, (value, d) => math.max(value, d.len * 1.1));
    final r = Rng(month * 7 + 5);
    _bow = (r() - .5) * 13;
    _lean = (r() - .5) * 5;
    // each day takes room on the stem in step with its leaf, so a tall month is a full month
    final room = [for (final d in days) d.quiet ? 3.4 : 3.4 + .62 * math.min(44, d.len)];
    final sum = room.fold(0.0, (a, b) => a + b) + 3;
    // The densest approved month fits the whole plant at a ratio of .659.
    spacing = math.min(1, h / (.65 * sum));
    var c = 3.0;
    for (var i = 0; i < days.length; i++) {
      days[i].onStem = (c + room[i] * .5) / sum;
      c += room[i];
    }
  }
  final int month;
  final double x, h, base;
  late final double _bow, _lean, spacing, reach;
  P at(double u) => (x + _bow * math.sin(u * math.pi) + _lean * u * u, base - h * u);
  double angle(double t) {
    final a = at(t - .01), b = at(t + .01);
    return math.atan2(b.$2 - a.$2, b.$1 - a.$1);
  }
}

/// Months laid out in calendar order.
class Field {
  Field(List<Day> days, List<double> monthly,
      {double x0 = 34, double x1 = 506, this.base = 600, double height = 455}) {
    final w = (x1 - x0) / monthly.length, top = monthly.reduce(math.max);
    stems = [
      for (var m = 0; m < monthly.length; m++)
        Stem(m, x0 + w * (m + .5), monthly[m] / top * height, base,
            days.where((d) => d.month == m).toList())
    ];
  }
  final double base;
  late final List<Stem> stems;
}

/// Leaves take turns, left and right. Next to a very large leaf the small ones grow on the other side.
void place(List<Day> days, Coil coil, [Field? field]) {
  final n = days.length;
  final len = [for (final d in days) d.quiet ? 0.0 : d.len];
  final sideC = [for (final d in days) d.i.isOdd ? 1 : -1],
      sideS = [...sideC],
      fan = List.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final l = len[i];
    if (l <= 27) continue;
    final near = <int>[];
    for (var j = 1; j <= (l * .95 / 10.3).ceil() && i + j < n; j++) {
      if (len[i + j] < l * .8) near.add(i + j);
    }
    if (l > 50) {
      sideC[i] = -1;
      sideS[i] = days[i].big ? -1 : 1;
    } else {
      sideS[i] = sideC[i];
    }
    var q = 0;
    for (final j in near) {
      sideC[j] = -sideC[i];
      sideS[j] = -sideS[i];
      if (len[j] > 0) fan[j] = q++ % 2 == 1 ? 1 : -1;
    }
  }
  for (final d in days) {
    final l = len[d.i], side = sideC[d.i], sF = sideS[d.i], f = fan[d.i] != 0;
    final tS = d.big
        ? 13 * deg
        : l > 50
            ? 27 * deg
            : f
                ? math.min(80, 58 + l) * deg
                : clamp(52 - (l - 13) * 1.15, 15, 50) * deg;
    d.onCoil = coil.q(d.i);
    d.coil = coil.at(d.onCoil);
    if (field == null && d.quiet) continue;
    final j = ((d.i * 37) % 11 - 5) * .022;
    final far = math.max(30.0, hypot(d.coil.$1 - coil.cx, d.coil.$2 - coil.cy));
    d
      ..len = l
      ..width = l * .40 + 1.1
      ..bend = -side * .2
      ..side = sF
      ..sideCoil = side
      ..relCoil = side * (tS + j + (side > 0 ? math.min(24 * deg, l / 2 / far) : 0))
      ..rotCoil = coil.angle(d.onCoil) + math.pi / 2 + d.relCoil;
    if (field == null) continue;
    final tF = d.big
        ? 26 * deg
        : f
            ? 54 * deg
            : clamp(49 - (l - 14) * .85, 20, 47) * deg;
    final stem = field.stems[d.month];
    d
      ..stem = stem.at(d.onStem)
      ..relStem = sF * (tF + j)
      ..rotStem = stem.angle(d.onStem) + math.pi / 2 + d.relStem;
  }
}

/// A line at one moment: where each part of it is and which way it points.
class Pose {
  Pose(this.k, this._x, this._y, this._th);
  final double k;
  final Float64List _x, _y, _th;
  P at(double v) {
    final e = clamp(v) * (_x.length - 1), i = math.min(_x.length - 2, e.floor()), f = e - i;
    return (_x[i] + (_x[i + 1] - _x[i]) * f, _y[i] + (_y[i + 1] - _y[i]) * f);
  }

  double angle(double v) {
    final e = clamp(v) * (_th.length - 1), i = math.min(_th.length - 2, e.floor());
    return _th[i] + (_th[i + 1] - _th[i]) * (e - i);
  }
}

/// A month that is rolled up, or half unrolled: a stalk with a curl at its end.
class Curl extends Pose {
  Curl(double k, this._out, this.middle,
      {required this.stalk,
      required this.length,
      required this.radius,
      required double gap,
      required double inner,
      required double turn})
      : _gap = gap,
        _inner = inner,
        _turn = turn,
        super(k, _out._x, _out._y, _out._th);

  /// What hangs out.
  final Pose _out;
  final P middle;

  /// The part of the month that hangs out, and the length of the whole month.
  final double stalk, length, radius;
  final double _gap, _inner, _turn;

  double _around(double v) =>
      2 *
      math.pi /
      _gap *
      (radius -
          math.sqrt(
              math.max(_inner * _inner, radius * radius - _gap * (v - stalk) * length / math.pi)));
  P _wound(double a) {
    final r = radius - _gap * a / (2 * math.pi), way = _turn - math.pi / 2 + a;
    return (middle.$1 + r * math.cos(way), middle.$2 + r * math.sin(way));
  }

  @override
  P at(double v) => v <= stalk ? _out.at(v) : _wound(_around(v));
  @override
  double angle(double v) => v <= stalk ? _out.angle(v) : _turn + _around(v);

  /// Points to draw it through, closer together where it winds tighter.
  List<P> line({bool out = true, bool curl = true}) {
    final n = (stalk * length / 13).ceil(),
        whole = _around(1),
        m = math.max(2, (whole / .45).ceil());
    return [
      if (out)
        for (var i = 0; i < n; i++) _out.at(stalk * i / n),
      if (curl)
        for (var i = 0; i <= m; i++) _wound(whole * i / m)
      else
        // It ends a little inside the curl, where the other part covers it.
        for (var i = 0; i <= 2; i++) _wound(whole * i / m),
    ];
  }
}

class _Exact extends Pose {
  _Exact(double k, this._p, this._a) : super(k, Float64List(2), Float64List(2), Float64List(2));
  final P Function(double) _p;
  final Fn _a;
  @override
  P at(double v) => _p(v);
  @override
  double angle(double v) => _a(v);
}

/// A month as something that bends: wound in the coil, rolled up like the head of a young
/// fern, unrolled again where it stands, and wound up at last.
class Month {
  Month(this.m, List<Day> days, Coil coil, Stem stem,
      {required this.out,
      required this.lands,
      required this.home,
      required P waits,
      this.height,
      this.tilt,
      this.bow}) {
    final own = days.where((d) => d.month == m).toList();
    _qa = m == 0 ? 0 : coil.q(own.first.i - .5);
    _qb = m == days.last.month ? 1 : coil.q(own.last.i + .5);
    double q(double v) => _qa + (_qb - _qa) * v;
    _lC = (_qb - _qa) * coil.length;
    _lF = stem.h;
    final c = coil.angle(q(.5));
    var turn = 0.0;
    while (stem.angle(.5) + turn - c > math.pi) {
      turn -= 2 * math.pi;
    }
    while (stem.angle(.5) + turn - c < -math.pi) {
      turn += 2 * math.pi;
    }
    for (var i = 0; i < _n; i++) {
      final v = (i + .5) / _n;
      _coilMid[i] = coil.angle(q(v));
      _stemMid[i] = stem.angle(v) + turn;
    }
    final pc = <P>[], ps = <P>[];
    for (var i = 0; i <= _n; i++) {
      final v = i / _n;
      _coilNod[i] = coil.angle(q(v));
      _stemNod[i] = stem.angle(v) + turn;
      pc.add(coil.at(q(v)));
      ps.add(stem.at(v));
    }
    _pc = pc;
    _ps = ps;
    // A partial year may put several complete turns in a single month.
    // Keep such stems inside the drawing during their long return.
    _shortYear = clamp((_lC - 350) / 260);
    _midC = _mean(pc);
    _midS = _mean(ps);
    _foot = ps.first;
    // the bent line is added up from short pieces; these small differences bring it exactly onto the drawn one
    final (xc, yc) = _run((i) => _coilMid[i], _lC);
    final (xs, ys) = _run((i) => _stemMid[i], _lF);
    _standingX = xs;
    _standingY = ys;
    final ax = _avg(xc), ay = _avg(yc);
    for (var i = 0; i <= _n; i++) {
      _fixCx[i] = pc[i].$1 - (xc[i] - ax + _midC.$1);
      _fixCy[i] = pc[i].$2 - (yc[i] - ay + _midC.$2);
      _fixSx[i] = ps[i].$1 - xs[i] - _foot.$1;
      _fixSy[i] = ps[i].$2 - ys[i] - _foot.$2;
    }
    _answer = 1.05 + .55 * (300 / math.max(200, _lF) - .66);
    _coiled = _Exact(0, (v) => coil.at(q(v)), (v) => coil.angle(q(v)));
    _standing = _Exact(1, stem.at, (v) => stem.angle(v) + turn);
    // It gathers where its part of the circle comes nearest to its place.
    _waits = _offset(waits, _radius((1 - _short) * _lF, _gap, _inner), 0);
    var least = double.infinity;
    for (var i = 0; i <= 40; i++) {
      final middle = _beside(_coiled.at(i / 40), _coiled.angle(i / 40), 24);
      final far = hypot(middle.$1 - _waits.$1, middle.$2 - _waits.$2);
      if (far < least) {
        least = far;
        _gather = i / 40;
      }
    }
    for (final d in own) {
      d.onMonth = (coil.q(d.i) - _qa) / (_qb - _qa);
      d._standing = (d.stem, d.rotStem + turn);
      d._coiled = (d.coil, d.rotCoil);
      final (shuts, opens) = _held(d);
      d
        .._shuts = shuts
        .._opens = opens;
    }
  }
  static const _n = 64;
  static final _ease = bez(.55, 0, .25, 1);
  // All tangents and midpoints use this same half-step grid.
  static final _flex = List.generate(2 * _n + 1, (i) => math.pow(i / (2 * _n), 1.35).toDouble());
  static final _swing = List.generate(2 * _n + 1, (i) => math.pow(i / (2 * _n), 1.4).toDouble());
  static double flex(double v) => _flex[(v * (2 * _n)).toInt()];
  // Rolling up, going to its place, dropping, unrolling, and swaying until it stands still.
  static const double early = .6, fall = .44, rise = .82, settle = 1.1;
  static final _rolling = bez(.42, 0, .35, 1), _going = bez(.45, 0, .3, 1);
  static final _rising = bez(.32, 0, .38, 1);
  // Between the turns of a curl, its middle, and the loose hook it begins and ends as.
  static const double _gap = 5.8, _inner = 4, _hook = 17, _short = .1, _folded = .45, _ahead = .16;
  // winding up
  static const double db = .95, homeLag = .27;

  final int m;

  /// When it begins to roll up, touches the ground, and winds up again.
  final double out, lands, home;

  /// How long it rolls up, and is on the way to its place. Later ones have time to spare.
  late final double roll = clamp(lands - out - .2, 1.02, 1.02 + .5 * _shortYear);
  late final double sort = clamp(lands - out - .55, .62, .74);
  final Fn? height, tilt;
  final Fn? Function(double)? bow;
  late final double _qa, _qb, _lC, _lF, _answer;
  late double _gather;
  late final P _midC, _midS, _foot, _waits;
  late final List<P> _pc, _ps;
  late final double _shortYear;
  late final Pose _coiled, _standing;
  final _coilMid = Float64List(_n), _stemMid = Float64List(_n);
  final _coilNod = Float64List(_n + 1), _stemNod = Float64List(_n + 1);
  late final Float64List _standingX, _standingY;
  final _fixCx = Float64List(_n + 1), _fixCy = Float64List(_n + 1);
  final _fixSx = Float64List(_n + 1), _fixSy = Float64List(_n + 1);
  double get outEnd => lands + rise + settle;
  double get homeEnd => home + db;

  /// Where on the line a day sits: it slides a little while the line changes its length.
  double where(Day d, double k) => d.onMonth + (d.onStem - d.onMonth) * k;

  /// How far it is rolled up. The very long line of a short year draws together first.
  late final double _long = clamp((_lC - 350) / 2500);
  double _done(double t) => _rolling(((t - out) / roll - .25 * _long) / (1 - .25 * _long));

  /// The part of the month that is not rolled up, and how far the line has changed its length.
  (double, double) _hanging(double t) {
    final b = out + roll, u = (t - out) / roll, late = s01((t - b) / math.max(.1, lands - b));
    return (
      math.max(1 - _done(t), _short * s01((t - b + .05) / math.min(.35, lands - b))),
      mix(.6 * s01(u) + .4 * late, .82 * s01(u * (1 + _long)) + .18 * late, _shortYear)
    );
  }

  /// When the curl takes a day in, and when it lets it go again.
  (double, double) _held(Day d) {
    var a = out, b = out + roll;
    for (var i = 0; i < 16; i++) {
      final t = (a + b) / 2;
      final (stalk, k) = _hanging(t);
      stalk > where(d, k) ? a = t : b = t;
    }
    final shuts = math.min(a, mix(a, out + .4 * roll, _long)), end = (d.onStem * _n).ceil() / _n;
    if (d.onStem < .85 * _short) {
      a = out + roll - .05;
      b = a + .35;
      for (var i = 0; i < 16; i++) {
        final t = (a + b) / 2;
        _hanging(t).$1 < d.onStem ? a = t : b = t;
      }
      return (shuts, b);
    }
    a = .2;
    b = 1;
    for (var i = 0; i < 16; i++) {
      final u = (a + b) / 2;
      _stalk(u) < end ? a = u : b = u;
    }
    return (shuts, lands + rise * b);
  }

  /// 1 on the vine, 0 in the curl. A leaf folds up before it is rolled in. Out again, it
  /// takes the time that a leaf of its size needs.
  double open(Day d, double t) {
    if (t <= out - _ahead || t >= outEnd) return 1;
    final slow = .16 + .0045 * d.len;
    final fold = math.min(slow + .4 * _long, d._shuts - out + _ahead);
    return math.max(1 - s01((t - d._shuts) / fold + 1), s01((t - d.opens) / slow));
  }

  /// The hinge needs the foot and tangent at the very same sample.
  (P, double) joint(Day d, double t) {
    if (t <= out - _ahead || t >= homeEnd) return d._coiled;
    return _joint(d, pose(t), t);
  }

  /// In the curl a leaf lies closer to its stem.
  double _turn(Day d, double k, double t) =>
      math.pi / 2 + mix(d.relCoil, d.relStem, k) * mix(_folded, 1, open(d, t));

  (P, double) _joint(Day d, Pose p, double t) {
    if (p == _standing) return d._standing;
    final v = where(d, p.k);
    final turn = _turn(d, p.k, t);
    if (p == _coiled || p is Curl) return (p.at(v), p.angle(v) + turn);
    final u = clamp(v) * _n, i = math.min(_n - 1, u.floor()), k = u - i;
    return (
      (mix(p._x[i], p._x[i + 1], k), mix(p._y[i], p._y[i + 1], k)),
      mix(p._th[i], p._th[i + 1], k) + turn
    );
  }

  // The hinge samples at 240 Hz. Once the month is upright a leaf no
  // longer slides along it. Use the same two knots for the entire span,
  // writing straight into the integrator's buffers instead of allocating
  // a point and tangent for each sample.
  void _track(
      Day d, double a, double t0, double dt, Float64List px, Float64List py, Float64List dir) {
    final u = clamp(where(d, 1)) * _n, j = math.min(_n - 1, u.floor()), k = u - j;
    final turn = math.pi / 2 + mix(d.relCoil, d.relStem, 1);
    // A curl holds its leaves fast. They swing again from where it lets them go.
    final free = d.opens, held = a < out ? out : free;
    for (var i = 0; i < dir.length; i++) {
      var t = math.max(a + (i - 1) * dt, t0);
      if (t > out && t < free) t = held;
      if (t <= out || t >= homeEnd) {
        px[i] = d.coil.$1;
        py[i] = d.coil.$2;
        dir[i] = d.rotCoil;
        continue;
      }
      final p = _pose(t);
      if (identical(p, _standing)) {
        px[i] = d.stem.$1;
        py[i] = d.stem.$2;
        dir[i] = d._standing.$2;
      } else if (p.k == 1 && p._x.length > 2) {
        px[i] = mix(p._x[j], p._x[j + 1], k);
        py[i] = mix(p._y[j], p._y[j + 1], k);
        dir[i] = mix(p._th[j], p._th[j + 1], k) + (t < outEnd ? _turn(d, 1, t) : turn);
      } else {
        final (at, theta) = _joint(d, p, t);
        px[i] = at.$1;
        py[i] = at.$2;
        dir[i] = theta;
      }
    }
  }

  static double _avg(Float64List a) {
    var v = 0.0;
    for (final x in a) {
      v += x;
    }
    return v / a.length;
  }

  static P _mean(List<P> a) {
    var x = 0.0, y = 0.0;
    for (final p in a) {
      x += p.$1;
      y += p.$2;
    }
    return (x / a.length, y / a.length);
  }

  static (Float64List, Float64List) _run(double Function(int) angle, double length) {
    final x = Float64List(_n + 1), y = Float64List(_n + 1);
    for (var i = 1; i <= _n; i++) {
      final a = angle(i - 1);
      x[i] = x[i - 1] + math.cos(a) * length / _n;
      y[i] = y[i - 1] + math.sin(a) * length / _n;
    }
    return (x, y);
  }

  /// All leaves of a month hang on the same line, so a pose is worked out once and shared.
  late final _first = (out * 480).floor();
  late final _memo = List<Pose?>.filled((homeEnd * 480).ceil() - _first + 1, null);
  late final _steady = Uint8List(_memo.length);
  double get endFraction => _qb;
  bool atRest(Pose p) => identical(p, _standing);
  late final _moments = Float64List(_memo.length);
  bool _live = false;
  void release() {
    _live = true;
    // Keep the 60 Hz poses the hinges already sampled. Only scrubbed
    // times off the film grid need to integrate the stem again.
    for (var i = 0; i < _memo.length; i++) {
      if ((i + _first) % 8 != 0 && _memo[i] != _standing) _memo[i] = null;
    }
    _lastTime = null;
  }

  double? _lastTime;
  late Pose _lastPose;
  Pose pose(double t) {
    if (t == _lastTime) return _lastPose;
    final p = _pose(t);
    _lastTime = t;
    return _lastPose = p;
  }

  Pose _pose(double t) {
    final z = t - home, busy = t < outEnd;
    if (t <= out || z >= db) return _coiled;
    final key = (t * 480 + .5).floor() - _first;
    final known = _memo[key];
    if (known != null) {
      if (known != _standing && (busy || z > 0 || _moments[key] == t)) return known;
      if (_steady[key] == 1) return known;
      // A cell straddling the start of a stroke can contain two states.
      if (_steady[key] == 0) {
        final time = (key + _first) / 480;
        final still = known == _standing;
        _steady[key] = _atRest(time - 1 / 960) == still && _atRest(time + 1 / 960) == still ? 1 : 2;
        if (_steady[key] == 1) return known;
      }
    }
    final h = height?.call(t) ?? 1, lean = tilt?.call(t) ?? 0, bend = bow?.call(t);
    if (!busy && z <= 0 && h == 1 && lean == 0 && bend == null) {
      _memo[key] ??= _standing;
      return _standing;
    }
    if (known != null && known != _standing) return known;
    final moment = _moments[key];
    if (_live && moment != 0 && moment != t) return pose(moment);
    final value = _bent(t, z, h, lean, bend);
    if (!_live) {
      _moments[key] = t;
      _memo[key] = value;
    }
    return value;
  }

  bool _atRest(double t) =>
      t >= outEnd &&
      t <= home &&
      (height?.call(t) ?? 1) == 1 &&
      (tilt?.call(t) ?? 0) == 0 &&
      bow?.call(t) == null;

  // Once anchored, the foot and length stop travelling between the two curves.
  Pose _upright(double h, double lean, Fn? bend) {
    final x = Float64List(_n + 1), y = Float64List(_n + 1);
    if (lean == 0 && bend == null) {
      for (var i = 0; i <= _n; i++) {
        x[i] = _standingX[i] * h + _foot.$1 + _fixSx[i];
        y[i] = _standingY[i] * h + _foot.$2 + _fixSy[i];
      }
      return Pose(1, x, y, _stemNod);
    }
    final th = Float64List(_n + 1);
    var dx = 0.0, dy = 0.0;
    final length = _lF * h / _n;
    for (var i = 0; i <= _n; i++) {
      x[i] = dx + _foot.$1 + _fixSx[i];
      y[i] = dy + _foot.$2 + _fixSy[i];
      th[i] = _stemNod[i] + lean + (bend == null ? 0 : bend(i / _n));
      if (i == _n) break;
      final theta = _stemMid[i] + lean + (bend == null ? 0 : bend((i + .5) / _n));
      dx += math.cos(theta) * length;
      dy += math.sin(theta) * length;
    }
    return Pose(1, x, y, th);
  }

  static double _radius(double rest, double gap, double inner) =>
      math.sqrt(inner * inner + gap * rest / math.pi);

  /// The middle of a curl that touches a line at [p], on the inside of the circle.
  static P _beside(P p, double turn, double radius) =>
      (p.$1 - math.sin(turn) * radius, p.$2 + math.cos(turn) * radius);
  static P _offset(P p, double x, double y) => (p.$1 + x, p.$2 + y);

  /// The part of the month that is out of the curl again, a part of [rise] after it landed.
  static double _stalk(double u) =>
      clamp(_short + (1 - _short) * _rising(u) - .03 * math.sin(math.pi * clamp(u / .22)));

  late final double _tall = height?.call(lands) ?? 1;

  /// Where the middle of the curl is as it touches the ground, how it is turned there, and
  /// the whole turns between that and the circle.
  late final (P, double, double) _landing = () {
    final stem = _upright(_tall, 0, null), turn = stem.angle(_short);
    final radius = _radius((1 - _short) * _lF * _tall, _gap, _inner);
    // It goes on turning the way the circle turns.
    final on = turn - _coiled.angle(_gather) + 1.2;
    final rounds = (on / (2 * math.pi)).floorToDouble() * 2 * math.pi;
    return (_beside(stem.at(_short), turn, radius), turn, rounds);
  }();

  /// It rolls up along its own way in the circle, goes to its place above the month, waits
  /// there with the stalk hanging down, and drops.
  Curl _rolled(double t) {
    final b = out + roll, done = _done(t), at = mix(1, _gather, done);
    final (stalk, k) = _hanging(t);
    final length = mix(_lC, _lF * _tall, k), inner = mix(_hook, _inner, s01(done / .7));
    final radius = _radius((1 - stalk) * length, _gap, inner);
    final (down, upright, rounds) = _landing;
    // The long months of a short year draw together around the place where they roll up.
    final small = math.min(1.0, length / _lC), hub = _coiled.at(_gather);
    final end = _coiled.at(at), from = _coiled.angle(at) + rounds;
    final start = _beside((mix(hub.$1, end.$1, small), mix(hub.$2, end.$2, small)), from, radius),
        going = _going((t - b + early) / sort);
    final fell = clamp((t - lands + fall) / fall);
    // It floats a little while it waits, and takes a small breath before it lets go.
    final idle = going * (1 - s01((t - lands + fall + .4) / .3)), wave = math.pi * 1.1 * t - m * .9;
    final breath = 9 * math.sin(math.pi * clamp((t - lands + fall + .17) / .26));
    final middle = (
      mix(start.$1, _waits.$1, going) + (down.$1 - _waits.$1) * fell,
      mix(start.$2, _waits.$2, going) +
          (down.$2 - _waits.$2) * fell * fell -
          breath +
          2.6 * idle * math.sin(wave)
    );
    final turn =
        mix(from, upright, s01((t - b + early + .04) / (sort + .08))) + .07 * idle * math.cos(wave);
    // What still hangs out keeps the bend of the circle, and then straightens to a stalk.
    final straight = s01((t - b + .1) / .3);
    final co = math.cos(turn - from) * small, si = math.sin(turn - from) * small;
    final x = middle.$1 + math.sin(turn) * radius, y = middle.$2 - math.cos(turn) * radius;
    P hangs(double v) {
      final back = stalk - v, p = _coiled.at(at - back);
      final dx = p.$1 - end.$1, dy = p.$2 - end.$2;
      return (
        x + mix(dx * co - dy * si, -math.cos(turn) * back * length, straight),
        y + mix(dx * si + dy * co, -math.sin(turn) * back * length, straight)
      );
    }

    double way(double v) => turn + (_coiled.angle(at - stalk + v) + rounds - from) * (1 - straight);
    return Curl(k, _Exact(k, hangs, way), middle,
        stalk: stalk, length: length, radius: radius, gap: _gap, inner: inner, turn: turn);
  }

  /// It unrolls upwards from the ground. The last of it opens as a loose hook.
  Curl _unrolled(double u, double h, double lean, Fn bend) {
    final stem = _upright(h, lean, bend), stalk = _stalk(u), length = _lF * h;
    final inner = mix(_inner, _hook, s01((stalk - .45) / .55));
    final gap = _gap * mix(1, 1.5, s01((stalk - .3) / .7));
    final radius = _radius((1 - stalk) * length, gap, inner), turn = stem.angle(stalk);
    return Curl(1, stem, _beside(stem.at(stalk), turn, radius),
        stalk: stalk, length: length, radius: radius, gap: gap, inner: inner, turn: turn);
  }

  Pose _bent(double t, double z, double h, double lean, Fn? bend) {
    if (z <= 0) {
      if (t >= outEnd) return _upright(h, lean, bend);
      if (t < lands) return _rolled(t);
      // The tip has come round and swings on.
      final sway =
          ring(t - lands - .62 * rise, -5.5 * deg, _answer, .28) * clamp((outEnd - t) / .4);
      double both(double v) => sway * _swing[(v * (2 * _n)).toInt()] + (bend == null ? 0 : bend(v));
      final u = (t - lands) / rise;
      return u < 1 ? _unrolled(u, h, lean, both) : _upright(h, lean, both);
    }
    final wound = _ease(z / db), body = 1 - homeLag / db, lg = homeLag / db;
    final k = 1 - wound, length = _lF * h + (_lC - _lF * h) * wound, still = 1 - s01(z / .35);
    double angle(double v, double c, double f) =>
        f +
        (c - f) * _ease((z / db - lg * (1 - v)) / body) +
        (bend != null && still > 0 ? bend(v) * still : 0);
    final w1 = 1 - s01((z / db - .10) / .34), w0 = wound;
    final (x, y) = _run((i) => angle((i + .5) / _n, _coilMid[i], _stemMid[i]), length);
    final th = Float64List(_n + 1);
    for (var i = 0; i <= _n; i++) {
      th[i] = angle(i / _n, _coilNod[i], _stemNod[i]);
    }
    // held at its middle in the coil, at its foot on the ground
    final g = 1 - w0;
    final ox = w1 == 1
        ? _foot.$1
        : (_midC.$1 + (_midS.$1 - _midC.$1) * g - _avg(x)) * (1 - w1) + _foot.$1 * w1;
    final oy = w1 == 1
        ? _foot.$2
        : (_midC.$2 + (_midS.$2 - _midC.$2) * g - _avg(y)) * (1 - w1) + _foot.$2 * w1;
    for (var i = 0; i <= _n; i++) {
      x[i] += ox + _fixCx[i] * w0 + _fixSx[i] * w1;
      y[i] += oy + _fixCy[i] * w0 + _fixSy[i] * w1;
      if (_shortYear > 0 && k > 0 && k < 1) {
        final f = _shortYear * s01(math.min(k, 1 - k) * 8);
        x[i] = mix(x[i], mix(_pc[i].$1, _ps[i].$1, k), f);
        y[i] = mix(y[i], mix(_pc[i].$2, _foot.$2 + (_ps[i].$2 - _foot.$2) * h, k), f);
      }
    }
    return Pose(k, x, y, th);
  }
}

/// The first week, close up: a short length of vine that gives under a heavy leaf.
class Week {
  Week(this._coil, this._q1, this._load) : _l = _coil.length * _q1 / _n {
    for (var i = 0; i < _n; i++) {
      _th[i] = _coil.angle((i + .5) / _n * _q1);
    }
  }
  static const _n = 48;
  final Coil _coil;
  final double _q1, _l;
  final Fn _load;
  final _th = Float64List(_n);
  final _memo = <int, double>{};
  double _moment(double t) => _memo.putIfAbsent(jsRound(t * 480).toInt(), () => t);
  double turn(double t, double q) => _load(_moment(t)) * deg * math.pow(clamp(q / _q1), 1.3);
  double? _time;
  late P Function(double) _curve;
  P Function(double) at(double t) {
    if (t == _time) return _curve;
    _time = t;
    final a = _load(_moment(t)) * deg, x = Float64List(_n + 1), y = Float64List(_n + 1);
    final start = _coil.at(0);
    x[0] = start.$1;
    y[0] = start.$2;
    for (var i = 1; i <= _n; i++) {
      final th = _th[i - 1] + a * math.pow((i - .5) / _n, 1.3);
      x[i] = x[i - 1] + math.cos(th) * _l;
      y[i] = y[i - 1] + math.sin(th) * _l;
    }
    return _curve = (q) {
      final u = clamp(q / _q1) * _n, i = math.min(_n - 1, u.floor()), f = u - i;
      return (x[i] + (x[i + 1] - x[i]) * f, y[i] + (y[i + 1] - y[i]) * f);
    };
  }
}

/// A leaf on its stem: a soft hinge with some weight. It stays behind, swings through and settles.
class Hinge {
  Hinge({
    required (P, double) Function(double) sample,
    required Month month,
    required Day day,
    required double onMonthFrom,
    required double len,
    required double f,
    required double t0,
    required List<P> windows,
    double z = .3,
    double shut = 0,
    double air = 1,
    double? rest,
    List<P> kicks = const [],
  }) {
    const stop = 9 * math.pi / 180;
    final w = 2 * math.pi * f, w2 = w * w, le = math.max(6.0, len * .62);
    final cd = .0021 * w2 * air * math.min(1, 14 / math.max(8, len) + .35), mx = 1.15 * w2;
    final tail = clamp(2.1 / (z * w), .45, 1.5);
    final spans = [for (final q in windows) (math.max(t0, q.$1), math.min(1e9, q.$2 + tail))];
    for (final (a, b) in merge(spans.where((q) => q.$2 > q.$1 + .01))) {
      final n = ((b - a) / _dt).ceil() + 1;
      final onMonth = a - _dt >= onMonthFrom;
      final fixed = onMonth && (a - _dt >= month.homeEnd || a + n * _dt < month.out);
      final px = Float64List(fixed ? 0 : n + 2),
          py = Float64List(px.length),
          dir = Float64List(n + 2);
      if (fixed) {
        dir.fillRange(0, n + 2, day.rotCoil);
      } else if (onMonth) {
        month._track(day, a, t0, _dt, px, py, dir);
      } else {
        for (var i = 0; i < n + 2; i++) {
          final t = math.max(a + (i - 1) * _dt, t0);
          final (at, theta) = sample(t);
          px[i] = at.$1;
          py[i] = at.$2;
          dir[i] = theta;
        }
      }
      final table = Float32List(n);
      final hits = kicks.where((k) => k.$1 >= a - 1e-6 && k.$1 < b).toList()
        ..sort((p, q) => p.$1.compareTo(q.$1));
      final sg = rest == null ? 0.0 : (rest.sign == 0 ? 1.0 : rest.sign);
      var next = 0, ph = dir[1] + ((a - t0).abs() < .02 ? shut : 0), v = 0.0;
      for (var i = 0; i < n; i++) {
        final t = a + i * _dt, va = (dir[i + 2] - dir[i]) / 2 / _dt;
        var e = ph - dir[i + 1];
        if (sg != 0 && sg * (rest! + e) < stop) {
          e = sg * stop - rest;
          ph = dir[i + 1] + e;
          if (sg * (v - va) < 0) v = va - (v - va) * .25;
        }
        table[i] = e * (t > b - .25 ? math.max(0, (b - t) / .25) : 1);
        while (next < hits.length && hits[next].$1 <= t) {
          v += hits[next++].$2 * w;
        }
        var push = 0.0;
        if (!fixed) {
          final vx = (px[i + 2] - px[i]) / 2 / _dt, vy = (py[i + 2] - py[i]) / 2 / _dt;
          final ax = (px[i + 2] - 2 * px[i + 1] + px[i]) / _dt / _dt;
          final ay = (py[i + 2] - 2 * py[i + 1] + py[i]) / _dt / _dt;
          if (vx != 0 || vy != 0 || ax != 0 || ay != 0) {
            final co = math.cos(ph), si = math.sin(ph);
            push = clamp(-(ax * co + ay * si) / le - cd * (vx * co + vy * si), -mx, mx);
          }
        }
        v += (-w2 * e * (1 + (e / .85) * (e / .85)) - 2 * z * w * (v - va) + push) * _dt;
        ph += v * _dt;
      }
      _spans.add((a, b, table));
    }
  }
  static const _dt = 1 / 240;
  final _spans = <(double, double, Float32List)>[];
  int get steps => _spans.fold(0, (a, s) => a + s.$3.length);
  double at(double t) {
    for (final (a, b, table) in _spans) {
      if (t < a) break;
      if (t >= b) continue;
      final u = (t - a) / _dt, i = math.min(table.length - 2, u.floor());
      return table[i] + (table[i + 1] - table[i]) * (u - i);
    }
    return 0;
  }
}

/// A leaf that lets go of one stem and is caught by another.
class Flight {
  Flight({
    this.foot,
    this.turn,
    required this.from,
    required this.to,
    required this.qa,
    required this.qb,
    required this.sa,
    required this.sb,
    required this.go,
    required this.land,
    required this.len,
    this.prep = .10,
    this.kickBy = 16,
    double after = .7,
    double high = 1,
  }) : end = land + after {
    final dx = to.$1 - from.$1, dy = to.$2 - from.$2;
    final dist = math.max(1e-9, hypot(dx, dy));
    _short = dist < 44;
    final lift = (_short ? math.min(9.0, dist * .25) : math.min(56.0, 8 + dist * .22)) * high;
    var nx = -dy / dist, ny = dx / dist;
    if (ny > 0) {
      nx = -nx;
      ny = -ny;
    }
    if (ny.abs() < .35) {
      ny = -.94;
      nx *= .35;
    }
    _c1 = (from.$1 + dx * .24 + nx * lift * 1.25, from.$2 + dy * .24 + ny * lift * 1.25);
    _c2 = (
      to.$1 - dx * .14 + nx * lift * .9,
      to.$2 - math.max(0, dy) * .14 + ny * lift * .9,
    );
    _t = land - go;
    _ux = dx / dist;
    _uy = dy / dist;
    // the way the path points, unwrapped once from the leaf's own angle, so that a leaf never swaps ends
    var p = qa;
    for (var i = 0; i <= 60; i++) {
      _way.add(p = _near(_pointing(.97 * i / 60), p));
    }
    _calm = _short ||
        (_near(qb, _wayAt(1)) - qa).abs() > 200 ||
        (_t < .7 && (_wayAt(0) - qa).abs() > 100);
    _qe = _calm ? _near(qb, qa) : _near(qb, _wayAt(1));
    _sg0 = (_qe - qa).sign == 0 ? 1 : (_qe - qa).sign;
    _fl = swings(len * sb);
    endTurn = _rot(land);
    final s = (_rot(land) - _rot(land - .07)).sign;
    _sg = s == 0 ? 1 : s;
  }
  final P Function(double)? foot;
  final Fn? turn;
  final P from, to;
  final double qa, qb, sa, sb, go, land, len, prep, kickBy, end;
  late final double endTurn, _t, _ux, _uy, _qe, _sg0, _sg, _fl;
  late final bool _short, _calm;
  late final P _c1, _c2;
  final _way = <double>[];

  static double _near(double x, double y) {
    while (x - y > 180) {
      x -= 360;
    }
    while (x - y < -180) {
      x += 360;
    }
    return x;
  }

  P _path(double k) {
    final u = 1 - k, a = u * u * u, b = 3 * u * u * k, c = 3 * u * k * k, d = k * k * k;
    return (
      a * from.$1 + b * _c1.$1 + c * _c2.$1 + d * to.$1,
      a * from.$2 + b * _c1.$2 + c * _c2.$2 + d * to.$2,
    );
  }

  double _pointing(double k) {
    final p = _path(math.max(0, k - .03)), q = _path(math.min(1, k + .03));
    return math.atan2(q.$2 - p.$2, q.$1 - p.$1) / deg + 90;
  }

  double _wayAt(double k) {
    final u = clamp(k / .97) * 60, i = math.min(59, u.floor());
    return _way[i] + (_way[i + 1] - _way[i]) * (u - i);
  }

  double _progress(double t) =>
      1 - math.pow(1 - math.pow(clamp((t - go) / _t), 1.4), 1.3).toDouble();

  double _rot(double t) {
    if (t < go) return qa - 9 * _sg0 * math.sin(math.pi / 2 * clamp((t - go + prep) / prep));
    final u = (t - go) / _t, lin = qa + (_qe - qa) * s01(u);
    if (_calm) return lin - 9 * _sg0 * (1 - s01(u * 3));
    final w = s01(u / .3) * (1 - s01((u - .62) / .38));
    return lin +
        (_wayAt(_progress(t)) - lin) * w +
        7 * math.sin(3 * math.pi * (t - go)) * w -
        9 * _sg0 * (1 - s01(u * 4));
  }

  /// Foot, turn in degrees, size.
  (P, double, double) pose(double t) {
    if (t < go) {
      final pre = math.sin(math.pi / 2 * clamp((t - go + prep) / prep));
      final f = foot == null ? from : foot!(t);
      return (
        (f.$1 - _ux * 2.6 * pre, f.$2 - _uy * 2.6 * pre),
        _rot(t) + (turn == null ? 0 : turn!(t) - qa),
        sa * (1 - .09 * pre),
      );
    }
    if (t < land) {
      final p = _path(_progress(t)), back = 2.6 * math.max(0, 1 - (t - go) / .09);
      final u = (t - go) / _t;
      return (
        (p.$1 - _ux * back, p.$2 - _uy * back),
        _rot(t),
        sa * .91 + (sb * 1.05 - sa * .91) * s01(u * 1.1),
      );
    }
    final u = t - land, f = clamp((end - t) / .2);
    return (
      to,
      endTurn + ring(u, (_short ? .5 : 1) * kickBy * _sg, _fl * 1.05, .26) * f,
      sb * (1 + .05 * math.exp(-u * 9) * math.cos(u * 16) * f),
    );
  }
}
