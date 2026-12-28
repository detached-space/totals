part of 'film.dart';

extension _Rosettes on _Frame {
  void places(_Cut c, double beat) {
    final garden = s.garden, route = s.flights[c]!;
    final close = route.from == s.standing;
    Path? edge;
    if (beat < 1) {
      behind(c, beat);
      edge = growPage(c, beat, _green);
      if (edge != null) {
        canvas.save();
        canvas.clipPath(edge);
      }
    } else {
      canvas.drawColor(_green, BlendMode.src);
      calls++;
    }
    final dim = _Page.green.dim;
    if (beat > .98) {
      for (final (i, b) in garden.stops.indexed) {
        if (i == 0) continue;
        final start = garden.stops[i - 1].arrive;
        if (beat <= start) break;
        final progress = s01((beat - start) / (b.arrive - start));
        final density = clamp((garden.stops.length - 16) / 24);
        drawPath(_trim(art.path(b.runner), 0, progress), _fade(dim, 1 - .58 * density),
            1.5 - .27 * density);
      }
      for (final spot in garden.stops) {
        final size = spot.heart * spot.scale * s01((beat - spot.open + .4) / .5);
        if (size < 1.2) continue;
        put(1, art.cached(('heart', spot), () => bead(1, spot.index + 8)), _green, spot.center, 0,
            size);
      }
    }
    if (beat >= 12.65) {
      flush();
      resting(garden);
    } else {
      final push = kick((beat - 7.94) * _beat, 1, .35, .14, .83);
      final offsets = <P>[];
      for (final spot in garden.stops) {
        final p = spot.center, q = garden.first.center;
        final length = push * 9 * clamp(1 - (_dist(p, q) - 105) / 140);
        offsets
            .add(spot.main ? (0, 0) : _polar((0, 0), math.atan2(p.$2 - q.$2, p.$1 - q.$1), length));
      }
      for (final spot in garden.stops) {
        final unfold = spot.open - (spot.main ? 1.22 : .49);
        final k =
            s01((beat - .52) / math.min(1.05, unfold - .48)) * (1 - s01((beat - unfold) / .36));
        final age = beat - spot.arrive;
        waitDot(spot.index, spot.center,
            spot.bud * k * (1 + kick(age * _beat, .23, .35, .095, .48)), dim);
      }
      final enter = s01((beat - .08) / .93);
      for (final b in route.leaving) {
        if (enter < 1) blade(b, scale: 1 - enter, color: dim, group: -1 - b.group);
      }
      for (var i = 0; i < garden.blades.length; i++) {
        final b = garden.blades[i], spot = garden.stops[b.group];
        // Every leaf in this rosette has now landed. The last large
        // opening nudges it as a whole, keeping all its slits intact.
        if (probe == null && beat >= 2.51 && beat >= spot.open + .8) {
          final count = spot.rosette.length, offset = offsets[b.group];
          final path = art.cache.putIfAbsent(spot, () {
            final p = Path();
            for (var j = i; j < i + count; j++) {
              final leaf = garden.blades[j];
              add(p, art.cached(leaf, leaf.shape), leaf.p, leaf.angle, 1, 1);
            }
            return p;
          });
          batch(spot.main ? 6 : 4, b.color).addPath(path, Offset(offset.$1, offset.$2));
          shapes += count;
          i += count - 1;
          continue;
        }
        final phase = (b.day * 19 % 61) / 61;
        final end = b.land, v = beat - end, offset = offsets[b.group];
        final duration = spot.main ? .52 : .33;
        final k = _ease(1 + v / duration);
        final turn = b.angle + (1 - k) * (spot.index % 3 == 0 ? -1 : 1) * (1.6 + phase);
        final lift = .09 + .66 * phase;
        final travel = 1.24 + .51 * ((b.day * 41 % 83) / 83);
        final u = clamp((beat - lift) / math.min(travel, math.max(.85, end - lift - .24)));
        if (u < 1) {
          final from = takeOff(c, route, b);
          final back = from?.color == _green ? _paper : _pale;
          final ink = _blend(back, dim, s01((u - .47) / .53));
          collect(from, b, spot.center, u, _fade(ink, close ? enter : 1));
        }
        if (k > 0 && beat >= spot.arrive) {
          final wait = _lerp(spot.center, b.p, k);
          final size = s01(1 + v / duration);
          final bounce = kick(v * _beat, .21, .35, .092, .5);
          blade(b,
              at: _offset(wait, offset.$1, offset.$2),
              turn: turn + bounce * (b.day.isEven ? 1 : -1),
              scale: size * (1 + bounce),
              color: _blend(dim, b.color, k),
              layer: spot.main ? 6 : 4);
        }
      }
      flush();
    }
    if (edge != null) canvas.restore();
    signedHeader(_paper, s01((beat - 1.67) / .45) * (1 - s01((beat - 15.45) / .5)));
    if (beat >= 8) writeLabels(c, art.tags.putIfAbsent(garden, () => garden.tags(type)));
    placeCount(c, beat, garden.stops);
  }

  void placeCount(_Cut c, double beat, List<_Stop> stops) {
    final end = c.end - .27;
    line('You left leaves', 706, c.start + _bt(1.34), end, _paper);
    final open = stops.where((p) => p.open <= beat);
    final n = open.length;
    if (n == 0) return;
    final at = open.map((s) => s.open).reduce(math.max);
    final digits = stops.length > 12, word = digits ? '$n' : _count(n);
    withCount('in', word, n == 1 ? 'place.' : 'places.', 756, c.start + _bt(1.72), end, _paper,
        changed: c.start + _bt(at), handwritten: digits);
    note(s.reel.copy(c.scene, amounts).note, 35, 802, c.start + _bt(9.04), end, _paper,
        max: 472, duration: .62);
  }
}
