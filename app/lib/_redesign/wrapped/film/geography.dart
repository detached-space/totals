part of 'film.dart';

// North stays up. Unwrap longitude about the visits themselves, so two
// neighbours on different sides of the date line remain neighbours.
List<P> _mapVisits(List<WrappedPlace> places) {
  final n = places.length;
  final lon = places.first.longitude;
  final lat = places.fold<double>(0, (a, p) => a + p.latitude) / n;
  final dots = <P>[
    for (final p in places)
      (((p.longitude - lon + 180) % 360 - 180) * math.cos(lat * deg), lat - p.latitude)
  ];
  final xs = dots.map((p) => p.$1).toList()..sort(), ys = dots.map((p) => p.$2).toList()..sort();
  final center = (xs[n ~/ 2], ys[n ~/ 2]);
  final radii = [for (final p in dots) _dist(center, p)]..sort();
  final middle = radii[(n * .58).floor()];
  final inner = dots.where((p) => _dist(center, p) <= math.max(.000001, middle * 2.42)).toList();
  final town = inner.length >= 3 ? inner : dots;
  final left = town.map((p) => p.$1).reduce(math.min),
      right = town.map((p) => p.$1).reduce(math.max);
  final top = town.map((p) => p.$2).reduce(math.min),
      bottom = town.map((p) => p.$2).reduce(math.max);
  final width = right - left, height = bottom - top;
  final compact = town.length < n;
  final xScale = (compact ? 394 : 382) / math.max(.000001, math.max(width, height * .68));
  final yScale = (compact ? 354 : 368) / math.max(.000001, math.max(height, width * .68));
  final x = (left + right) / 2, y = (top + bottom) / 2;
  P projection(P p) {
    if (town.contains(p)) {
      return (265 + (p.$1 - x) * xScale, (compact ? 318 : 350) + (p.$2 - y) * yScale);
    }
    // A distant trip takes a shorter stretch of paper than the same
    // distance in town. The last little plant still gets a long runner.
    final a = math.atan2(p.$2 - y, p.$1 - x);
    final r = _dist((x, y), p) / math.max(.000001, radii.last);
    final dx = math.cos(a) * (180 + 90 * math.sqrt(r));
    final dy = math.sin(a) * (186 + 76 * math.sqrt(r));
    return (clamp(266 + dx, 56, 480), clamp(327 + dy, 123, 584));
  }

  return [
    for (final (i, p) in dots.indexed)
      if (width < 1e-7 && height < 1e-7 && town.contains(p))
        _polar((267, 351), i * 2.39996, 182 * math.sqrt(i / n))
      else if (n > 16)
        _polar(projection(p), i * 2.39996, 12 + (i * 31 % 21).toDouble())
      else
        projection(p)
  ];
}

// Repel crowded crowns before growing any of the blades. The attraction
// to the map weakens as the plants settle, keeping very close visits legible.
void _makeRoom(List<_Stop> stops) {
  final area = stops.fold<double>(0, (n, b) => n + math.pi * _pow(b.radius + 5, 2));
  var scale = math.min(1.0, math.sqrt(121000 / area));
  for (var pass = 0; pass < 5; pass++) {
    var squeeze = 0.0;
    for (var step = 0; step < 94; step++) {
      squeeze = 0;
      for (final (i, a) in stops.indexed) {
        final r = a.radius * scale;
        for (var j = 0; j < i; j++) {
          final b = stops[j];
          final delta = _dist(a.center, b.center);
          final need = r + b.radius * scale + 6 - delta;
          if (need <= 0) continue;
          squeeze = math.max(squeeze, need);
          final angle = delta < .1
              ? i * 2.39996
              : math.atan2(a.center.$2 - b.center.$2, a.center.$1 - b.center.$1);
          final w = clamp(b.radius / (a.radius + b.radius), .28, .72);
          a.center = _polar(a.center, angle, need * w);
          b.center = _polar(b.center, angle, -need * (1 - w));
        }
        final (x, y) =
            _lerp(a.center, a.where, (stops.length > 16 ? .026 : .09) * (1 - s01(step / 65)));
        a.center = (clamp(x, 23 + r, 517 - r), clamp(y, 94 + r, 608 - r));
      }
    }
    if (squeeze < 1.5) break;
    scale *= .9;
  }
  for (final a in stops) {
    a.scale *= scale;
  }
}

// Walk the projected garden once it has settled. Dense itineraries
// favour short runners, and small trips retain their first-visit order.
List<int> _itinerary(List<P> visits) {
  if (visits.length <= 16) return List.generate(visits.length, (i) => i);
  final left = List.generate(visits.length - 1, (i) => i + 1), order = [0];
  while (left.isNotEmpty) {
    final p = visits[order.last];
    final nearest = left.reduce((i, j) => _dist(p, visits[i]) <= _dist(p, visits[j]) ? i : j);
    order.add(nearest);
    left.remove(nearest);
  }
  return order;
}
