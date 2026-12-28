part of 'film.dart';

P _polar(P p, double angle, double r) => _offset(p, r * math.cos(angle), r * math.sin(angle));
double _turn(double a, double b, double k) => a + ((b - a + math.pi) % (2 * math.pi) - math.pi) * k;
double _ease(double u) => bez(.4, 0, .2, 1)(u);

/// The same day can have several destinations, for example rent and a meal.
class _Blade {
  _Blade(this.day, this.p, this.angle, this.length, this.width, this.bend, this.color,
      {int? seed, this.group = 0, this.land = 0})
      : seed = seed ?? day + 99;
  final int day, seed, group;
  final P p;
  final double angle, length, width, bend, land;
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

  void restingBlades(Object key, List<_Blade> blades, Color ink) {
    final path = art.cache.putIfAbsent(key, () {
      final combined = Path();
      for (final b in blades) {
        add(combined, art.cached(b, b.shape), b.p, b.angle, 1, 1);
      }
      return combined;
    });
    shapes += blades.length;
    drawPath(path, ink);
  }

  void fly(_Blade? a, _Blade b, double progress, Color color,
      {required double lift, double ease = 1}) {
    final k = mix(clamp(progress), s01(progress), ease);
    final start = a?.p ?? s.days[b.day].stem;
    final end = b.p;
    final wave = 4 * k * (1 - k), swing = math.sin(b.day * 2.43 + b.group);
    final p = _offset(_lerp(start, end, k), swing * wave * math.min(38, lift),
        -wave * lift * (.62 + .34 * swing));
    final angle = _turn(a?.angle ?? 0, b.angle, k) + wave * (swing + .25);
    final face = k < .5 && a != null ? a : b;
    final scale = mix(a?.length ?? 0, b.length, k) / face.length;
    blade(face,
        at: p,
        turn: angle,
        scale: scale,
        breadth: 1 - .94 * _pow(wave, 5),
        color: color,
        group: b.group);
  }

  void signedHeader(Color color, double opacity) {
    final ink = _fade(color, opacity);
    if (ink.a == 0) return;
    drawPath(_logo, ink);
    text('Wrapped ${s.year.year}', 506, 69, ink, size: 23, align: 1);
  }
}
