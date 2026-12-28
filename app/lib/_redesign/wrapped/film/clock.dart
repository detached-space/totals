part of 'film.dart';

const _radius = 94.0;
double _ray(double hour) => (hour - 18) * math.pi / 12;
typedef _Circle = (double, double, double);

class _Minute {
  _Minute(this.day, this.time, this.turn, this.bend, this.jitter, this.rank);
  final Day day;
  final double time, turn, bend, jitter, rank;
  double get ray => _ray(time);
  bool get daylight => time >= 6 && time < 18;
}

class _Clock extends _Order {
  _Clock(_Story s)
      : peak = s.reel.hour,
        center = (270 - 46 * math.cos(_ray(s.reel.hour.toDouble())), 352) {
    final moments = s.year.openedAt.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    final marks = <_Minute>[];
    final r = Rng(726);
    for (var i = 1; i < moments.length; i++) {
      r();
    }
    final byHour = List.filled(24, 0);
    for (final m in moments) {
      byHour[m.value ~/ 60]++;
    }
    for (var i = 0; i < moments.length;) {
      var j = i + 1;
      final minute = moments[i].value;
      while (j < moments.length && moments[j].value == minute) {
        j++;
      }
      for (var k = i; k < j; k++) {
        final d = s.days[moments[k].key];
        final u = (k - i + .5) / (j - i);
        final spread = math.min(49.0, math.sqrt(j - i) * 2.9);
        // Identical timestamps open as one fan. At the horizon keep the
        // entire fan on the day or night side to which the timestamp belongs.
        final h = minute ~/ 60;
        final low = minute < 360
            ? 0
            : minute < 1080
                ? 360
                : 1080;
        final high = minute < 360
            ? 360
            : minute < 1080
                ? 1080
                : 1440;
        final mid = clamp(minute.toDouble(), low + spread / 2, high - spread / 2);
        final v = clamp(mid + spread * (u - .5), low + (low == 0 ? 0.0 : 4.1),
            high - (high == 1440 ? .01 : 4.1));
        r();
        final turn = r() * .276 - .138,
            bend = (r() < .5 ? 1 : -1) * (.14 + .09 * r()),
            jitter = .7 + 2.5 * r(),
            rank = r();
        if (!d.quiet && byHour[h] > 0) {
          marks.add(_Minute(d, v / 60, turn, bend, jitter, d.big ? .46 : rank));
        }
      }
      i = j;
    }
    marks.sort((a, b) => a.rank.compareTo(b.rank));
    final occupied = <_Circle>[];
    final unit = 1800 * s.year.leaves / s.year.spent;
    var fit = 1.0;
    for (final m in marks) {
      final a = m.ray, u = math.cos(a), v = math.sin(a);
      final tilt = (m.time - 18).abs() < .25 ? (m.time - 18).sign * .1 + m.turn * .41 : m.turn;
      final angle = a + tilt - .78 * m.bend;
      final crowd = math.max(1, byHour[m.time.floor()]);
      final density = math.min(1.0, math.sqrt(52 / crowd));
      final length = clamp(14.8 * _pow(m.day.spent * unit / 1500, .398), 5, 56) * density;
      final w = length * .395 + .92 * density;
      final hull = <_Circle>[];
      for (var i = 1; i <= 10; i++) {
        final t = i / 10, h = (t - .10) / .90;
        final p = _polar(_polar((0, 0), angle, length * t * (1 - .06 * m.bend.abs() * t)),
            angle + math.pi / 2, m.bend * length * t * t);
        final r = _pow(math.max(0, math.sin(math.pi * _pow(h, .80))), .9) * (1 - .12 * h) + .045;
        hull.add((p.$1, p.$2, w * .495 * r));
      }
      final depth = _firstSpace(occupied, hull, u, v, length, density, _radius + m.jitter);
      for (final (x, y, r) in hull) {
        occupied.add((x + depth * u, y + depth * v, r));
        final edge = _polar(center, a, _radius);
        final dx = x + (depth - _radius) * u, dy = y + (depth - _radius) * v;
        final fx = (dx < 0 ? edge.$1 - 20 : 520 - edge.$1) / (dx.abs() + r);
        final fy = (dy < 0 ? edge.$2 - 91 : 612 - edge.$2) / (dy.abs() + r);
        fit = math.min(fit, math.min(fx, fy));
      }
      final lit = (m.time - peak + 24.5) % 24 < 1;
      final color = lit ? (m.daylight ? _green : _paper) : _pale;
      blades.add(_Blade(
          m.day.i, _polar(center, a, depth), angle + math.pi / 2, length, w, m.bend, color,
          value: m.time, land: 1.5 + m.time / 6));
    }
    for (final (i, b) in blades.indexed) {
      final foot = _polar(center, _ray(b.value), _radius);
      blades[i] = _Blade(b.day, _lerp(foot, b.p, fit), b.angle, math.max(1.35, b.length * fit),
          math.max(.78, b.width * fit), b.bend, b.color,
          value: b.value, land: b.land);
    }
    blades.sort((a, b) => a.value.compareTo(b.value));
  }

  final P center;
  final int peak;
  @override
  late final P origin = blades
      .fold(
          longest, (a, b) => b.color != _pale && (a.color == _pale || b.length > a.length) ? b : a)
      .tip;
  late final Shape horizon =
      smooth([(-60, 350), (92, 351.7), center, (391, 351.2), (604, 350.7)], closed: false);

  // Project neighbouring blade silhouettes onto this ray. Each collision
  // excludes one interval, leaving the nearest unoccupied depth.
  static double _firstSpace(List<_Circle> used, List<_Circle> hull, double u, double v,
      double length, double density, double depth) {
    final blocked = <P>[];
    if (v.abs() < .14) {
      for (final (_, y, r) in hull) {
        depth = math.max(depth, (1.58 + r - y * v.sign) / v.abs());
      }
    }
    for (final (x, y, r) in used) {
      final b = x * u + y * v, c = y * u - x * v;
      if (b < 0 || c.abs() > r + length * .48 + 4) continue;
      for (final (px, py, r2) in hull) {
        final dr = r + r2 + 1.48 * density, dy = c - (py * u - px * v);
        if (dy.abs() >= dr) continue;
        final x0 = b - px * u - py * v, dx = math.sqrt(dr * dr - dy * dy);
        if (x0 + dx > depth) blocked.add((x0 - dx, x0 + dx));
      }
    }
    blocked.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (a, b) in blocked) {
      if (a > depth) break;
      if (depth < b) depth = b + .13;
    }
    return depth;
  }
}
