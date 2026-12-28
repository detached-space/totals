part of 'film.dart';

const _horizon = 404.0;
double _whenOpen(int minute) => 1.5 + 5 * minute / 1440;

enum _Sky {
  night(_ink, _paper, Color(0xff3a443e), _paper, _paper),
  day(_paper, _green, _pale, _sun, _ink),
  dusk(_sun, _ink, _ink, _paper, _ink);

  const _Sky(this.paper, this.plant, this.shade, this.disc, this.ink);
  final Color paper, plant, shade, disc, ink;
}

class _Light {
  _Light(this.hour, this.x, this.radius, this.lift, this.k, this.far, this.advance);
  final double hour, x, radius, lift, k, far, advance;
  P get center => (x, _horizon - lift);

  // Let the light start the next sheet earlier during the fast search.
  // A stop just before the boundary must keep its own paper.
  (_Sky, _Sky, double) get sky {
    for (final (at, from, to) in const [
      (6, _Sky.night, _Sky.day),
      (16, _Sky.day, _Sky.dusk),
      (20, _Sky.dusk, _Sky.night)
    ]) {
      if (hour >= at) continue;
      final u = 1 - (at - hour) / advance;
      return u <= 0 ? (from, from, 1) : (from, to, u);
    }
    return (_Sky.night, _Sky.night, 1);
  }

  Color get top {
    final (was, now, u) = sky;
    return _dist(center, (270, 0)) > 1150 * s01(u) ? was.paper : now.paper;
  }
}

class _SilhouetteMonth {
  _SilhouetteMonth(Stem stem)
      : foot = 270 + (stem.at(0).$1 - 270) * .97,
        base = stem.at(0).$1 {
    line = smooth([for (var j = 0; j < 10; j++) here(stem.at(j / 9))], closed: false);
  }
  final double foot, base;
  late final Shape line;
  final leaves = <_Blade>[];
  final dots = <(int, P)>[];
  P here(P p) => (foot + (p.$1 - base) * .64, _horizon + (p.$2 - 600) * .64);
}

class _Daylight extends _Order {
  _Daylight(_Story s) : target = s.reel.hour {
    for (final st in s.field.stems) {
      months.add(_SilhouetteMonth(st));
    }
    var high = s.field.stems.map((m) => m.h * .64).reduce(math.max);
    for (final d in s.days) {
      final m = months[d.month], p = m.here(d.stem);
      final when = s.year.openedAt[d.i];
      if (when == null) {
        if (d.quiet) m.dots.add((d.i, p));
        continue;
      }
      final b = _Blade(d.i, p, d.rotStem, d.len * .64, d.width * .64, d.bend, _green,
          land: _whenOpen(when));
      blades.add(b);
      m.leaves.add(b);
      // Only the uppermost leaves can extend beyond the top of a stem.
      // Bound their projected cubic control points in the light's plane.
      if (_horizon - p.$2 + b.length * 1.1 > high) {
        final co = math.cos(b.angle) * .64, si = math.sin(b.angle) * .64;
        final edge = d.shape().curves.first;
        for (var i = 0; i < edge.length; i += 2) {
          high = math.max(high, _horizon - p.$2 - si * edge[i] - co * edge[i + 1]);
        }
      }
    }
    maximum = math.min(.8, 235.85 / math.max(1, high));
  }
  final int target;
  final months = <_SilhouetteMonth>[];
  late final double maximum;
  static const keys = <(double, double, double, double, double, double)>[
    (0, 106, 42, 212, .46, 318),
    (5, 128, 72, 38, .74, 157),
    (6, 152, 104, 14, .8, 138),
    (9, 96, 62, 150, .62, 190),
    (13, 300, 52, 262, .2, 420),
    (18, 388, 104, 14, .8, 138),
    (19, 415, 77, 8, .77, 154),
    (22, 150, 40, 236, .5, 300),
    (24, 106, 42, 212, .46, 318)
  ];

  _Light light(double beat) {
    // One sweep in real minute order. Continue into the following day,
    // brake to a stop and let only the shadows swing past their mark.
    final u = clamp((beat - 6.5) / 1.5);
    final distance = target.toDouble();
    final h = beat < 6.5
        ? 24 * clamp((beat - 1.5) / 5)
        : distance * u * u * (3 - 2 * u) + math.min(distance * 2, 7.2) * u * (1 - u) * (1 - u);
    final boundary = h < 6
        ? 6
        : h < 16
            ? 16
            : 20;
    final advance = beat > 6.5 && target >= boundary ? clamp(distance * .16, 1, 3.1) : 1.0;
    var i = 1;
    while (i < keys.length - 1 && h > keys[i].$1) {
      i++;
    }
    final a = keys[i - 1], b = keys[i], f = clamp((h - a.$1) / (b.$1 - a.$1));
    double v(double x, double y) => mix(x, y, f);
    final echo = kick((beat - 8) * _beat, 1, .46, .087, .72);
    return _Light(
        h,
        v(a.$2, b.$2),
        v(a.$3, b.$3),
        v(a.$4, b.$4),
        math.min(maximum, v(a.$5, b.$5) * (1 + .046 * echo)),
        v(a.$6, b.$6) * (1 - .083 * echo),
        advance);
  }
}

// One irregular rim for the high disc. The flattened edge of the low
// sun is cut by the horizon, so nothing sticks through the ground.
Shape _disc() {
  final pts = <P>[];
  for (var i = 0; i < 16; i++) {
    final a = i * _tau / 16;
    final r = 100 *
        (1 +
            .011 * math.sin(a * 2 + 2) +
            .008 * math.sin(a * 3 + 4.6) +
            .005 * math.sin(a * 5 + 2));
    pts.add(_polar((0, 0), a, r));
  }
  return smooth(pts);
}

Shape _rising() {
  final pts = <P>[];
  for (var i = 0; i < 72; i++) {
    final a = i * _tau / 72;
    final r = 100 * (1 + .010 * math.sin(a * 2 + 2) + .007 * math.sin(a * 3 + 4.6));
    pts.add(_polar((0, 0), a, r));
  }
  return smooth(pts);
}
