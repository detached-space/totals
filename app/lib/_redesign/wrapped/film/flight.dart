part of 'film.dart';

P _polar(P p, double angle, double r) => _offset(p, r * math.cos(angle), r * math.sin(angle));
double _turn(double a, double b, double k) => a + ((b - a + math.pi) % (2 * math.pi) - math.pi) * k;
double _ease(double u) => bez(.4, 0, .2, 1)(u);

/// The same day can have several destinations, for example rent and a meal.
class _Blade {
  _Blade(this.day, this.p, this.angle, this.length, this.width, this.bend, this.color,
      {int? seed, this.group = 0, this.land = 0, this.value = 0})
      : seed = seed ?? day + 99;
  final int day, seed, group;
  final P p;
  final double angle, length, width, bend, land, value;
  final Color color;
  P point(double u) =>
      _polar(_polar(p, angle - math.pi / 2, u * length), angle, bend * length * u * u);
  P get tip => point(1);
  Shape shape() => leafShape(length, width, bend, seed);
}

class _Order {
  final blades = <_Blade>[];
  late final byDay = _group();
  Map<int, List<_Blade>> _group() {
    final groups = <int, List<_Blade>>{};
    for (final b in blades) {
      (groups[b.day] ??= []).add(b);
    }
    return groups;
  }

  late final longest = blades.reduce((a, b) => a.length >= b.length ? a : b);
  P get origin => longest.tip;
}

// Match by day, then by occurrence. Copies that have no destination
// fold away. A day missing on the earlier sheet enters folded shut.
class _Flight {
  _Flight(this.from, this.to) {
    final index = <int, int>{};
    for (final b in to.blades) {
      final sources = from.byDay[b.day], j = index[b.day] ?? 0;
      index[b.day] = j + 1;
      if (sources != null) origins[b] = sources[j % sources.length];
    }
    final kept = origins.values.toSet();
    for (final b in from.blades) {
      if (!kept.contains(b)) leaving.add(b);
    }
  }
  final _Order from, to;
  final origins = <_Blade, _Blade>{};
  final leaving = <_Blade>[];
}

extension _Flying on _Frame {
  void blade(_Blade b,
      {P? at,
      double? turn,
      double scale = 1,
      double breadth = 1,
      Color? color,
      int layer = 4,
      int? group}) {
    if (b.length * scale < 1.2 || breadth <= 0 || color?.a == 0) return;
    final p = at ?? b.p, a = turn ?? b.angle, ink = color ?? b.color;
    probe?.mark('blade', (group ?? b.group) * 1000 + b.day, p, a, b.length * scale,
        b.width * scale * breadth, ink);
    put(layer, art.cached(b, b.shape), ink, p, a, scale * breadth, scale);
  }

  void waitDot(int i, P p, double radius, Color color, {String kind = 'bud'}) {
    if (radius * 2 < 1.2 || color.a == 0) return;
    probe?.mark(kind, i, p, 0, radius * 2, radius * 2, color);
    put(3, art.cached(('bud', i % 17), () => dot(1, i % 17 + 7)), color, p, 0, radius);
  }

  // A leaf folds as it flies into a bud. A day missing from the
  // source page starts in the bud itself.
  void collect(_Blade? from, _Blade to, P dest, double u, Color color, {double lift = 49}) {
    if (from == null || u >= 1) return;
    final k = s01(u), swing = math.sin(to.day * 2.43 + to.group);
    final p = _offset(_lerp(from.p, dest, k), swing * 113 * k * (1 - k), -lift * 4 * k * (1 - k));
    final turn = from.angle + (.9 + swing) * k;
    final fold = s01((u - .46) / .54);
    blade(from,
        at: p, turn: turn, scale: 1 - fold, breadth: 1 - .75 * fold, color: color, group: to.group);
  }

  void resting(_Order order) {
    if (probe != null) {
      for (final b in order.blades) {
        blade(b);
      }
      flush();
      return;
    }
    final groups = art.resting.putIfAbsent(order, () {
      final paths = <Color, Path>{};
      for (final b in order.blades) {
        if (b.length < 1.2) continue;
        add(paths.putIfAbsent(b.color, Path.new), art.cached(b, b.shape), b.p, b.angle, 1, 1);
      }
      return paths;
    });
    shapes += order.blades.length;
    for (final e in groups.entries) {
      drawPath(e.value, e.key);
    }
  }

  void fly(_Blade? a, _Blade b, double progress, Color color,
      {P? origin,
      P? target,
      double? endAngle,
      double lift = 50,
      double size = 1,
      double twist = 1}) {
    final k = s01(progress);
    final start = origin ?? a?.p ?? s.days[b.day].stem;
    final end = target ?? b.p;
    final wave = 4 * k * (1 - k), swing = math.sin(b.day * 2.43 + b.group);
    final p = _offset(_lerp(start, end, k), swing * wave * math.min(38, lift),
        -wave * lift * (.62 + .34 * swing));
    // Unwrap about a fixed destination. A rotating bud can pass 180 degrees
    // while its leaf is in the air without suddenly reversing the flight.
    final angle = _turn(a?.angle ?? 0, b.angle, k) +
        ((endAngle ?? b.angle) - b.angle) * k +
        wave * twist * (swing + .25);
    final face = k < .5 && a != null ? a : b;
    final scale = mix(a?.length ?? 0, b.length * size, k) / face.length;
    blade(face,
        at: p,
        turn: angle,
        scale: scale,
        breadth: 1 - .94 * _pow(wave, 5),
        color: color,
        group: b.group);
  }

  _Blade? takeOff(_Cut c, _Flight route, _Blade b) {
    if (route.from != s.standing) return route.origins[b];
    final a = s.closeBefore(c).byDay[b.day]?.first;
    if (a == null || a.p.$2 < 65 || a.p.$2 > 650) return null;
    return a;
  }

  void signedHeader(Color color, double opacity) {
    final ink = _fade(color, opacity);
    if (ink.a == 0) return;
    drawPath(_logo, ink);
    text('Wrapped ${s.year.year}', 506, 69, ink, size: 23, align: 1);
  }
}
