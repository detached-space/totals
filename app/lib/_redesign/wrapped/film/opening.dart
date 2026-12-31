part of 'film.dart';

class _Dot {
  _Dot(this.i, this.p, this.r, this.c);
  final int i;
  final double p, r;
  final P c;
  final passes = <P>[];
  late final land = _bt(1) - .97 * _pow(i / 364, .42);
  late final knock = _bt(1) + .02 + (_beat - .02) * math.log(1 + i / 7) / math.log(1 + 364 / 7);
  late final dx = math.cos(_Opening.angle + p), dy = math.sin(_Opening.angle + p);
}

class _Opening {
  _Opening() {
    var p = 0.0;
    double size(int i, double q) => far(q) * (.0425 + .0425 * math.exp(-i / 9));
    for (var i = 0; i < 365; i++) {
      dots.add(_Dot(i, p, size(i, p), at(p)));
      var dp = .05;
      for (var j = 0; j < 6; j++) {
        dp = 1.3 * (size(i, p) + size(i + 1, p + dp)) / far(p + dp / 2);
      }
      p += dp;
    }
    var a = 0.0, b = 2 + (1 - 1e-6) / lu;
    for (var i = 0; i < 50; i++) {
      final m = (a + b) / 2;
      if (turns(m) < total) {
        a = m;
      } else {
        b = m;
      }
    }
    start = stop - _beat * b;
    for (final q in dots) {
      for (var n = 1; n <= 2; n++) {
        final z = q.p + 2 * math.pi * n;
        if (z < end) {
          q.passes
              .add((when(z), (n == 1 ? 1 : .45) * math.min(1, .35 + 1.1 * _pow(1 - z / end, 2))));
        }
      }
    }
  }
  static final lu = -math.log(.655), decay = math.log(1.46) / (2 * math.pi);
  static const angle = 136 * deg;
  final dots = <_Dot>[];
  late final double start;
  double get stop => _bt(6) - .03;
  double get end => dots.last.p;
  double get total => end / (2 * math.pi);
  double far(double p) => 236 * math.exp(-decay * p);
  P at(double p) => (280 + math.cos(angle + p) * far(p), 352 + math.sin(angle + p) * far(p));
  double turns(double b) {
    final n = b <= 2 ? b : 2 - math.log(math.max(1e-6, 1 - (b - 2) * lu)) / lu;
    return n +
        .4 *
            (1 - s01((b - 2.1) / 1.1)) /
            (2 * math.pi) *
            (math.sin(2 * math.pi * (n + .128)) - math.sin(2 * math.pi * .128));
  }

  double position(double t) {
    final z = clamp(t - start), q = t - z * (1 + 5 * z) * _pow(1 - z, 5);
    return 2 * math.pi * math.min(total, turns(math.max(0, (stop - q) / _beat)));
  }

  double when(double p) {
    var a = start, b = stop;
    for (var i = 0; i < 34; i++) {
      final m = (a + b) / 2;
      if (position(m) > p) {
        a = m;
      } else {
        b = m;
      }
    }
    return b;
  }

  double ball(double p) => far(p) * mix(.17, .13, _pow(clamp(1 - p / end), .7));
  double stretch(double t) => 1 + math.min(.2, _dist(at(position(t)), at(position(t + .006))) / 66);
  double eaten(_Dot q, double t, double p) {
    if (t <= start) return 1;
    if (p < q.p) return .001;
    if (p > q.p + 1) return 1;
    final e = s01(
        (_dist(at(p), q.c) - ball(p) * math.max(1.2, 1.08 * stretch(math.min(t, stop - .006)))) /
            (q.r * 1.15));
    return e < .4 ? .001 : e;
  }

  (P, double, double) pose(_Dot q, double t, [double? angleAtTime]) {
    final i = q.i, land = q.land, u = clamp((t - land + .4) / .4);
    var m = 1.0, x = 1.0, y = 1.0, ox = 0.0, oy = 0.0;
    if (u < 1) {
      final e = 1 - u * u;
      m = 1 + 1.4 * e;
      x = y = s01(u / .12);
      ox = (q.c.$1 - 280) * 1.4 * e;
      oy = (q.c.$2 - mix(470, 352, math.exp(-i / 7))) * 1.4 * e;
    } else {
      final k = kick(t - land + .01, i == 0 ? .34 : .24, .35, .03, .32);
      x = 1 + k;
      y = 1 - k * .85;
    }
    final knock = q.knock;
    final j = i == 0 ? 0.0 : bump(t - knock + .03, .05, .2);
    final h = i < 7
        ? (1 - i / 8) *
            (kick(t - _bt(4) + .05 - i * .004, .45, .4, .07, .5) +
                kick(t - _bt(5) + .05 - i * .004, .9, .4, .07, .5))
        : 0.0;
    var z = (1 + .18 * j) * (1 + .16 * h), w = 0.0;
    for (final (time, k) in q.passes) {
      final v = bump(t - time + .05, .07, .26) * k;
      z += .16 * v;
      w += v;
    }
    if (i == 0) z *= 1 + .2 * bump(t - _bt(2) + .03, .07, .3);
    z *= eaten(q, t, angleAtTime ?? position(math.min(t, stop)));
    final out = q.r * (.62 * w + .95 * j + h);
    return (_offset(q.c, ox + q.dx * out, oy + q.dy * out), x * z * m, y * z * m);
  }

  // Before the film begins, all its days are still in one dot. The spiral winds
  // out of it, the outer turns first, until it is the first picture.
  (P, double, double) unwind(_Dot q, (P, double, double) pose, (P, double) lead) {
    final (to, x, y) = pose;
    final (from, k) = lead;
    final late = .2 * q.i / 364, u = clamp((k - late) / (1 - late));
    if (x < .01 || u == 0) return (from, 0, 0);
    const middle = (280.0, 352.0);
    final out = 1 - _pow(1 - u, 2.6) + .16 * u * math.sin(math.pi * u);
    final p = _rotate(to, middle, -2.6 * (1 - u) * (1 - u), out);
    final c = _lerp(from, middle, s01(u / .8));
    final seed = math.min(1.0, 6 / q.r), grown = s01(u / .55), shown = math.min(1.0, u / .05);
    return (
      _offset(p, c.$1 - middle.$1, c.$2 - middle.$2),
      mix(seed, x, grown) * shown,
      mix(seed, y, grown) * shown
    );
  }

  _Move drop(double t) {
    if (t < stop) {
      final p = position(t),
          c = at(p),
          n = at(position(t + .006)),
          g = math.atan2(n.$2 - c.$2, n.$1 - c.$1);
      final l = stretch(t), r = mix(dots.last.r, ball(p), spring(t - start + .01, .3, .09));
      return (c, g, l * r, r / math.sqrt(l));
    }
    final launch = _bt(6) + .17, a = dots.first.c, up = a.$2 - 214, h = math.sqrt(up / 216);
    final rise = (_hit - launch) * h / (1 + h), fall = _hit - launch - rise, r = ball(0);
    double down(double q) =>
        math.sin(math.pi / 2 * clamp((q - stop) / .11)) *
        mix(.4, 1, 1 - s01((q - launch + .05) / .05)) *
        (1 + .12 * s01((q - stop - .11) / .05));
    if (t < launch) {
      final k = down(t);
      return (_offset(a, 16 * k, r * .36 * k), 0, r * (1 + .3 * k), r * (1 - .32 * k));
    }
    final u = t - launch, x = mix(a.$1 + 16 * down(launch), 230, clamp(u / (_hit - launch)));
    if (u < rise) {
      final e = 1 - u / rise, k = math.min(1.0, u / .03), v = r * mix(1, 1.22, 1 - e * e);
      return ((x, 214 + up * e * e), 0, v * (1 - .2 * e * k), v * (1 + .36 * e * k));
    }
    final e = (u - rise) / fall, v = mix(r * 1.22, 28, s01(e));
    if (t > _hit - .006) return ((x, 430), 0, 1.32 * v, .62 * v);
    return ((x, 214 + 216 * e * e), 0, v * (1 - .2 * e * e), v * (1 + .36 * e * e));
  }
}
