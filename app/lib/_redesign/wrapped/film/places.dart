part of 'film.dart';

class _Stop {
  _Stop(this.index, this.place, this.where, this.main, this.arrive, this.far, double unit)
      : center = where {
    final days = place.paid.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    final r = Rng(121 + index), sign = index % 3 == 0 ? 1 : -1;
    final turn = main
        ? 27 * deg
        : far
            ? 157 * deg
            : math.atan2(where.$2 - 345, where.$1 - 262);
    final amount = math.min(1.0, (days.length - 1) / 16);
    final winding = .21 + .79 * math.sqrt(amount);
    var area = 0.0, reach = 0.0;
    double gaussian() =>
        math.sqrt(-2 * math.log(math.max(.000001, r()))) * math.cos(2 * math.pi * r());
    for (final (i, day) in days.indexed) {
      final length = clamp(18 * _pow(day.value * unit / 1700, .41), 4, 70);
      final a = turn + sign * (i - days.length + 1) * math.pi * (3 - math.sqrt(5));
      final distance = math.sqrt(area / math.pi) * winding;
      final bend = sign * (.21 + .16 * (r() - .5));
      final q = a +
          sign *
              (-.19 +
                  .15 * (2 * r() - 1) -
                  .10 * math.sin(3 * a + index) -
                  .06 * math.cos(a * 2) +
                  .12 * (i / days.length - .5));
      final wind = 1 + .021 * math.cos(2 * a + 2) + .027 * math.sin(3 * a + index + .5);
      final p = _polar((0, 0), a + .009 * gaussian(), distance * wind * (1 + .01425 * gaussian()));
      final b = _Blade(day.key, p, q + math.pi / 2, length, length * .415 + .8, bend,
          main ? _paper : _Page.green.dim,
          group: index, land: open - (1 - (i + 1) / days.length) * (main ? .86 : .21));
      rosette.add(b);
      reach = math.max(reach, _dist((0, 0), b.tip));
      area += length * length * .498;
    }
    heart = math.sqrt(area / math.pi) * winding * .75;
    scale = math.min(1.0, (main ? 128 : 91) / math.max(1, reach));
    radius = math.max(9, math.min(reach, math.max(heart * 1.27, reach * .73)) * scale);
  }
  final List<_Blade> rosette = [];
  final int index;
  final WrappedPlace place;
  final P where;
  P center;
  final bool main, far;
  final double arrive;
  late final double radius, heart;
  double scale = 1;
  double get bud => 2.6 + .91 * math.sqrt(place.paid.length);
  double get open => main
      ? 8
      : far
          ? 11.5
          : arrive + .5;
  late final Shape runner;
  void seat(_Order order) {
    for (final b in rosette) {
      final tip = b.tip;
      scale = math.min(
          scale,
          math.min((tip.$1 < 0 ? center.$1 - 17 : 523 - center.$1) / math.max(.01, tip.$1.abs()),
              (tip.$2 < 0 ? center.$2 - 89 : 619 - center.$2) / math.max(.01, tip.$2.abs())));
    }
    for (final b in rosette) {
      order.blades.add(_Blade(b.day, _offset(center, b.p.$1 * scale, b.p.$2 * scale), b.angle,
          math.max(1.4, b.length * scale), math.max(.77, b.width * scale), b.bend, b.color,
          land: b.land, group: index));
    }
  }
}

class _MapGarden extends _Order {
  _MapGarden(_Story s) {
    var spots = s.year.places, where = _mapVisits(spots);
    if (spots.length > 16) {
      final provisional = [
        for (final (j, p) in spots.indexed)
          _Stop(
              j, p, where[j], p == s.reel.frequented, 0, false, 1800 * s.year.leaves / s.year.spent)
      ];
      _makeRoom(provisional);
      final order = _itinerary([for (final p in provisional) p.center]);
      spots = [for (final i in order) spots[i]];
      where = [for (final i in order) provisional[i].center];
    }
    final main = spots.indexOf(s.reel.frequented);
    final n = spots.length;
    // The main bud needs 1.38 beats to unroll. If the runner reaches
    // it late in the itinerary, shorten the gaps leading up to it.
    final early = main / (n - 1) > (6.5 - 1.25) / 8.25;
    for (final (i, place) in spots.indexed) {
      final far = i == n - 1 && i != main && n <= 16;
      final t = 1.25 + 8.25 * i / math.max(n - 1, 1);
      // Keep first visits in order, reserving the eighth beat for the large crown.
      final arrive = far
          ? 11.0
          : early
              ? i <= main
                  ? mix(1.25, 6.5, i / main)
                  : mix(6.5, 10, (i - main) / (n - 1 - main))
              : t >= 6.5
                  ? t + .50
                  : t;
      stops.add(
          _Stop(i, place, where[i], main == i, arrive, far, 1800 * s.year.leaves / s.year.spent));
    }
    _makeRoom(stops);
    for (final (i, b) in stops.indexed) {
      b.seat(this);
      if (i == 0) continue;
      final a = stops[i - 1].center, z = b.center;
      final dir = math.atan2(z.$2 - a.$2, z.$1 - a.$1);
      final r = math.min(102.0, _dist(a, z) * .59);
      P handle(P p, double v) {
        final inward = v > 1.8 ? math.pi : 0.0;
        final q = _polar(p, dir + (n > 16 ? mix(inward, v, .36) : v), n > 16 ? r * .7 : r);
        return (clamp(q.$1, 27, 509), clamp(q.$2, 99, 613));
      }

      final left = handle(
          a,
          b.far
              ? -1.22
              : i % 4 == 2
                  ? -.8
                  : 1.02);
      final right = handle(
          z,
          math.pi +
              (b.far
                  ? -.09
                  : i % 3 == 2
                      ? 1.34
                      : -1.08));
      b.runner = Shape()
        ..curves.add([a.$1, a.$2, left.$1, left.$2, right.$1, right.$2, z.$1, z.$2])
        ..closed.add(false);
    }
  }
  final stops = <_Stop>[];
  late final first = stops.firstWhere((a) => a.main);
  @override
  late final P origin = blades.where((b) => b.group == first.index).last.tip;

  List<_Label> tags(_Type type) {
    final labels = _Labels(type, this);
    final ranked = [...stops]..sort((a, b) => b.place.paid.length.compareTo(a.place.paid.length));
    for (final b in stops.skip(1)) {
      final a = b.runner.curves[0];
      for (var i = 0; i < 40; i++) {
        final k = i / 40;
        double at(int j) =>
            _pow(1 - k, 3) * a[j] +
            3 * k * (1 - k) * (1 - k) * a[j + 2] +
            3 * k * k * (1 - k) * a[j + 4] +
            k * k * k * a[j + 6];
        labels.dot((at(0), at(1)), 1.6);
      }
    }
    for (final b in {...ranked.take(5), stops.last}) {
      final (x, y) = b.center;
      final name = b.place.name, face = b.main ? _Face.bold : _Face.hand;
      final size = b.main ? 33.0 : 29.0, width = type.width(name, face, size);
      final angle = b.main
          ? .83
          : b.far
              ? math.pi
              : y < 245
                  ? x > 300
                      ? -.49
                      : -1.65
                  : x > 320
                      ? .69
                      : x < 140
                          ? 1.9
                          : 1.48;
      final p = _polar(b.center, angle, b.radius + (b.main ? 35 : 25));
      final tag = _offset(p, -math.min(73.0, width * (b.far ? .93 : .5)), 8);
      labels.place(name, tag, _paper, math.max(b.open + .23, 8.85 + ranked.indexOf(b) * .13),
          bold: b.main, size: size, max: 155, reach: 72, required: b.main);
    }
    return labels.labels;
  }
}
