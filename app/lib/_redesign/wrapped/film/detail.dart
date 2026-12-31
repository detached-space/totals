part of 'film.dart';

// A crop of a real month. Positions are taken from the last instant of
// the big leaf shot, including the weight of that leaf on the stem.
class _CloseUp extends _Order {
  _CloseUp(this.s, this.small) {
    final m = focus.month;
    final stem = s.field.stems[m];
    final instant = _blue - .001;
    final pose = s.months[m].pose(instant);
    final same = m == s.focus;
    P project(P p) => (432 + (p.$1 - s.big.stem.$1) * 4.4, 512 + (p.$2 - s.big.stem.$2) * 4.4);
    final foot = same ? s.foot(focus, instant) : focus.stem;
    final p = project(foot);
    final giant = s.marks[s.big.i]!.pose(instant);
    final shadow = _Silhouette(s.big, giant);
    final standing = _Silhouette(s.big, (s.big.stem, s.big.rotStem / deg, s.heroSize, s.heroSize));
    final dy = p.$2 - project(giant.$1).$2;
    // The camera can stay put when the small mark is in the shadow
    // or in the next few slots, with room for the caption.
    reveal = small &&
        same &&
        p.$2 > 136 &&
        p.$2 < 642 &&
        (shadow.gap(foot) * 4.4 < 42 || dy.abs() <= 148 || (focus.i - s.big.i).abs() <= 4);
    below = focus.i < s.big.i;
    // Keep a passing peak clear of the full stop at the bottom left.
    final x = same && !below && dy > -800 ? 431.0 : 404.0;
    journey = !small || reveal ? (0, 0) : (x - p.$1, 346 - p.$2);
    P frame(P q) => _offset(project(q), journey.$1, journey.$2);
    final n = stem.h > 330 ? 13 : 10;
    for (var j = 0; j <= n; j++) {
      trunk.add(frame(same ? pose.at(j / n) : stem.at(j / n)));
    }
    for (final d in s.days) {
      if (d.month != m) continue;
      final location = same ? s.foot(d, instant) : d.stem;
      final at = frame(location);
      final masked = same && !d.big && s.adaptation > 0;
      if (d.quiet) {
        dots[d.i] = at;
        dotSize[d.i] = same ? s.dotSize(d, instant) / 1.2 : 1 / 1.2;
        if (masked) initial[d.i] = s01(standing.gap(d.stem, dot: true) / 2.5);
        continue;
      }
      final old = same ? s.marks[d.i]!.pose(instant) : null;
      var size = old?.$4 ?? d.stemSize;
      if (size < .01 || masked) {
        initial[d.i] = size < .01 ? 0 : s01((standing.gap(d.stem) + 4) / 4);
        if (size < .01) size = d.stemSize;
      }
      var angle = old == null ? d.rotStem : old.$2 * deg;
      if (d.big && reveal) {
        // A lower neighbour needs the opposite side of the knot free.
        sweep = (below
                ? 77
                : dy > -96
                    ? -71
                    : -76) *
            deg;
        angle += sweep;
      }
      if (small && d == focus) {
        // Turn the tiny blade towards the pen and away from its neighbours.
        startAngle = angle;
        angle = -.99;
      }
      blades.add(_Blade(d.i, at, angle, d.len * size * 4.4, d.width * size * 4.4, d.bend,
          d == focus ? _green : _pale));
    }
  }

  final _Story s;
  final bool small;
  late final Day focus = small ? s.days[s.year.smallestDay!] : s.big;
  late final bool reveal, below;
  late final P journey;
  double sweep = 0, startAngle = 0;
  final trunk = <P>[], dots = <int, P>{};
  final initial = <int, double>{}, dotSize = <int, double>{};
  @override
  P get origin => byDay[focus.i]!.first.tip;
}

extension _Detail on _Frame {
  // Both ends of a pullback share one camera. Every leaf goes back to
  // its own day on the same stem, including a short first or last month.
  void release(_CloseUp detail, double u,
      {P shift = (0, 0), double open = 1, double swing = 1, double jump = 0, Color? tint}) {
    final focus = detail.focus.month;
    final z = _pow(4.4, 1 - u), anchor = detail.focus.stem;
    final here = detail.byDay[detail.focus.i]!.first.p;
    final centre = _offset(_lerp(here, anchor, u), shift.$1, shift.$2);
    final settle = s01(u);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, bounds.top, 540, bounds.bottom));
    canvas.translate(centre.$1, centre.$2);
    canvas.scale(z);
    canvas.translate(-anchor.$1, -anchor.$2);
    probe?.camera(
        z, centre.$1 - 270 - (anchor.$1 - 270) * z, centre.$2 - 480 - (anchor.$2 - 480) * z, 0);
    final low = anchor.$2 + (bounds.top - centre.$2) / z,
        high = anchor.$2 + (bounds.bottom - centre.$2) / z;
    final ink = tint ?? _pale;
    P near(P p, P target) {
      final a = _offset(anchor, (p.$1 - here.$1) / 4.4, (p.$2 - here.$2) / 4.4);
      return _lerp(a, target, settle);
    }

    for (final (i, stem) in s.field.stems.indexed) {
      if (i != focus && u <= 0) continue;
      final dx = i == focus ? 0.0 : (i < focus ? -1 : 1) * (1 - settle) * 417;
      if (i != focus && ((stem.x + dx - anchor.$1) * z + centre.$1 - 270).abs() > 270 + 98 * z) {
        continue;
      }
      P at(P p) => _offset(p, dx, 0);
      final n = i == focus ? detail.trunk.length - 1 : 12;
      final points = <P>[];
      for (var j = 0; j <= n; j++) {
        final p = at(stem.at(j / n));
        points.add(i == focus ? near(detail.trunk[j], p) : p);
      }
      put(2, _path(smooth(points, closed: false)), ink, (0, 0), 0, 1, 1, 1.5);
      final m = s.year.months[i];
      for (var j = m.from; j <= m.to; j++) {
        final d = s.days[j], q = at(d.stem);
        final b = detail.byDay[j]?.first;
        final old = b?.p ?? detail.dots[j];
        final pos = old == null ? q : near(old, q);
        if (pos.$2 < low - 98 || pos.$2 > high + 98) continue;
        final visible = mix(detail.initial[j] ?? 1, 1, detail.small ? open : settle);
        if (d.quiet) {
          final size = mix(detail.dotSize[j] ?? 1 / 1.2, 1 / 1.2, settle) * visible;
          if (size * 4.92 * z < 1.2) continue;
          put(5, art.leaves[j], ink, pos, 0, size);
          if (i == focus) probe?.mark('nearDot', j, pos, 0, size * 4.92, size * 4.92, ink);
          continue;
        }
        final target = s.standing.byDay[j]!.first;
        if (b == null) {
          blade(target, at: pos, color: ink);
          continue;
        }
        final tiny = detail.small && j == detail.focus.i;
        final scale = mix(b.length / 4.4, target.length, settle) /
            d.len *
            (tiny ? 1 + .38 * jump : 1) *
            visible;
        if (scale * d.len * z < 1.2) continue;
        final start = tiny ? _turn(detail.startAngle, b.angle, open) : b.angle;
        final angle = _turn(start, target.angle, u) +
            (tiny
                ? .34 * jump
                : d.big
                    ? detail.sweep * (swing - 1)
                    : 0);
        final color = tint ??
            (detail.small && d.big
                ? _blend(_green, _pale, open)
                : _blend(tiny ? _blend(_pale, _green, open) : b.color, _pale, settle));
        if (d.big || d.len > 30) {
          final rim = art.cached(('rim', d), () => rimOf(d.len, d.width, d.bend, j + 99));
          put(1, rim, _paper, pos, angle, scale, scale, 3.2 * scale);
          final slitPath = art.cached(('vein', d),
              () => slit(d.len, d.bend, math.min(1.05, .2 + d.len * .0125) * 2.3, .12, .9));
          put(3, slitPath, _paper, pos, angle, scale);
        }
        put(
            tiny
                ? 7
                : d.big
                    ? 4
                    : 0,
            art.leaves[j],
            color,
            pos,
            angle,
            scale);
        probe?.mark(
            tiny
                ? 'small'
                : d.big
                    ? 'giant'
                    : 'nearLeaf',
            j,
            pos,
            angle,
            d.len * scale,
            d.width * scale,
            color);
      }
    }
    flush();
    canvas.restore();
    probe?.camera(1, 0, 0, 0);
  }
}
