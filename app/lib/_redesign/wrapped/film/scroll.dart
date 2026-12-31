part of 'film.dart';

const _tau = math.pi * 2;

class _Stop {
  _Stop(this.index, this.place, this.main, this.radius);
  final int index;
  final WrappedPlace place;
  final bool main;
  double x = 0, y = 0;
  P get center => (x, y);
  double get side => index.isEven ? 1 : -1;
  int get days => place.paid.length;
  final double radius;
  late final double entry, arrival, start, open;
  double? exit;
  late final P from;
  late final Shape link, coil;
  final leaves = <_Blade>[];
  P get foot => _polar(center, entry, radius);

  void wind(double scale, Rng r, double next, double duration) {
    final z = foot, L = _dist(from, z);
    if (index == 0) {
      final b = _offset(from, L * .42, 26), c = _polar(z, entry + side * math.pi / 2, -L * .45);
      P startAt(double t) {
        final a = _lerp(_offset(from, 0, 34), b, t), m = _lerp(b, c, t), e = _lerp(c, z, t);
        return _lerp(_lerp(a, m, t), _lerp(m, e, t), t);
      }

      link = smooth([for (var i = 0; i < 14; i++) startAt(i / 13)], closed: false);
    } else {
      link = smooth([from, z], closed: false);
    }
    final arc = exit == null ? 0.0 : ((exit! - entry) * side) % _tau;
    final step = math.min(.16, 3.2 / radius),
        mid = math.min(radius * .5, 5.5 * scale),
        gap = 23 * scale;
    final pts = <P>[], cum = <double>[0];
    var a = 0.0, rad = radius;
    while (rad > mid) {
      final p = _polar(center, entry + side * a, rad);
      if (pts.isNotEmpty) cum.add(cum.last + _dist(pts.last, p));
      pts.add(p);
      a += math.min(.22, step * radius / rad);
      if (a <= arc) continue;
      rad = radius - gap * (a - arc) / _tau;
      if (radius < gap * .9) {
        if (a > arc + _tau * 1.05) break;
        rad = radius * (1 - (a - arc) / (_tau * 1.25));
      }
    }
    coil = smooth([
      for (final (i, p) in pts.indexed)
        if (i.isEven || i == pts.length - 1) p
    ], closed: false);
    // The growing tip forks at the outgoing tangent. It crosses to the
    // next stop while the inner turns are still winding at this one.
    arrival = next;
    start = next + math.min(.14, duration * .22);
    final split = 1 - _pow(1 - clamp(arc * radius / cum.last), 1 / 1.85);
    open = next + duration * (exit == null ? 1 : 1 + math.min(.75, (1 - split) * .85));
    var i = 1;
    for (final (j, day) in place.paid.keys.indexed) {
      final u = days == 1 ? 1.0 : .02 + .98 * (j + .5) / days;
      while (i < cum.length - 1 && cum[i] < u * cum.last) {
        i++;
      }
      final p = pts[i], prev = pts[i - 1];
      final dir = math.atan2(p.$2 - prev.$2, p.$1 - prev.$1), sign = j.isEven ? -1 : 1;
      final len = scale * (11 + 6.5 * _pow(r(), 1.6)) * (days == 1 ? 1.4 : 1);
      final rot = dir + math.pi / 2 + sign * (46 + r() * 12) * deg * (days == 1 ? 0 : 1);
      leaves.add(_Blade(
          day, p, rot, len, len * .42 + 1, -sign * .2, main ? _paper : _Page.green.dim,
          seed: j + 5, group: index, land: mix(start, open, 1 - _pow(1 - u, 1 / 1.85))));
    }
  }
}

class _Scroll extends _Order {
  _Scroll(_Story s) {
    final list = s.year.places;
    final days = list.fold<int>(0, (n, p) => n + p.paid.length);
    scale = math.min(2, math.sqrt(496 * 512 * .47 / (days * 12.6 * 23 + list.length * 900)));
    for (final (i, p) in list.indexed) {
      stops.add(_Stop(i, p, p == s.reel.frequented,
          math.max(7, scale * math.sqrt(p.paid.length * 12.6 * 23 / math.pi))));
    }
    _pack();
    final first = stops.first;
    final edge = (-14.0, first.y + first.radius * .4);
    _Stop? prev;
    for (final b in stops) {
      final a = prev?.center ?? edge;
      final angle = math.atan2(b.y - a.$2, b.x - a.$1) +
          b.side * math.acos(math.min(1, ((prev?.radius ?? 0) + b.radius) / _dist(a, b.center)));
      prev?.exit = angle;
      b.entry = angle + math.pi;
      b.from = prev == null ? edge : _polar(prev.center, angle, prev.radius);
      prev = b;
    }
    final r = Rng(9);
    double weight(_Stop q) => 1.4 + math.sqrt(q.days);
    final total = stops.fold<double>(0, (a, q) => a + weight(q));
    var next = 1.0;
    for (final q in stops) {
      final duration = 8 * weight(q) / total;
      q.wind(scale, r, next, duration);
      blades.addAll(q.leaves);
      next += duration;
    }
    // The final coil may be very small after a large one.
    final last = stops.map((q) => q.open).reduce(math.max);
    speed = (last - 1) / 8;
  }
  late final double scale, speed;
  final stops = <_Stop>[];
  @override
  P get origin => stops.firstWhere((q) => q.main).leaves.last.tip;

  // Relax neighbouring circles towards tangency, keeping a little
  // more clearance for the leaves of non-consecutive visits.
  void _pack() {
    final r = Rng(3), m = 13 * scale + 2;
    var best = double.infinity;
    final keep = <P>[];
    for (var trial = 0; trial < 160 && best > 0; trial++) {
      for (final q in stops) {
        final u = stops.length == 1 ? .5 : q.index / (stops.length - 1),
            row = (u * 2.999).floor(),
            v = u * 3 - row;
        q.x = 80 + 380 * (row.isOdd ? 1 - v : v) + (r() - .5) * 190;
        q.y = 170 + 380 * u + (r() - .5) * 190;
      }
      var e = 0.0;
      for (var step = 0; step < 420; step++) {
        e = 0;
        final hot = step < 300 ? 1.0 : .4;
        for (var i = 0; i < stops.length; i++) {
          final a = stops[i];
          for (var j = i + 1; j < stops.length; j++) {
            final b = stops[j], dx = b.x - a.x, dy = b.y - a.y, near = j == i + 1;
            final want = a.radius + b.radius + (near ? 7 * scale : m * 1.5);
            final d2 = dx * dx + dy * dy;
            if (!near && d2 >= want * want) continue;
            final d = d2 == 0 ? 1.0 : math.sqrt(d2);
            var o = want - d;
            if (o < 0) {
              o = math.max(-30.0, o) * .35 * hot;
              if (d - want > 2) e += (d - want) * .5;
            } else {
              e += o * 1.5;
            }
            final w = b.radius / (a.radius + b.radius), f = o * .5 / d;
            a.x -= dx * f * w * 1.2;
            a.y -= dy * f * w * 1.2;
            b.x += dx * f * (1 - w) * 1.2;
            b.y += dy * f * (1 - w) * 1.2;
          }
          final q = a.radius + m;
          a.x = clamp(a.x, 22 + q, 518 - q);
          a.y = clamp(a.y, 100 + q, 612 - q);
        }
      }
      e += math.max(0, stops.first.x - stops.first.radius - 60) * .12;
      if (e < best) {
        best = e;
        keep
          ..clear()
          ..addAll(stops.map((q) => q.center));
      }
    }
    var l = 1e9, t = 1e9, b = 0.0, right = 0.0;
    for (final q in stops) {
      final (x, y) = keep[q.index];
      l = math.min(l, x - q.radius);
      t = math.min(t, y - q.radius);
      b = math.max(b, y + q.radius);
      right = math.max(right, x + q.radius);
    }
    for (final q in stops) {
      q.x = keep[q.index].$1 + 272 - (l + right) / 2;
      q.y = keep[q.index].$2 + 356 - (t + b) / 2;
    }
  }
}
