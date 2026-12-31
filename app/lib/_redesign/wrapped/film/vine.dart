part of 'film.dart';

extension _Vine on _Frame {
  Color foliage(Day d, P p, {bool stem = false}) {
    final k = under(p);
    if (k == _Page.last) return !stem && s.nameIndex.containsKey(d.i) ? _blueInk : _green;
    if (k != _Page.paper) return k.dim;
    if (t < _shoot - .5) return _green;
    if (d.big && !stem && t > _big) {
      return d.month == s.top ? _green : _blend(_pale, _green, (t - _big - .02) / .14);
    }
    final at = d.month == s.top ? _big - .03 : s.pale(d.month, stem ? .5 : d.onStem);
    return _blend(_green, _pale, (t - at) / (stem || d.month == s.top ? .16 : .14));
  }

  double space(Day d, P p, {bool dot = false}) {
    final hero = largest;
    if (hero == null || hero.day == d) return 1;
    final m = s.months[s.focus];
    // While the months are flying home, use the place where each day
    // will land. A passing stem must not switch other leaves off and on.
    if (t > _blue + .45 || t > _full + 1.3 && t < _big) p = d.coil;
    if (t >= _big && t < _blue + .45) {
      if (d.month != s.focus) return 1;
      p = d.stem;
    }
    final radius = hero.len + 12;
    if ((p.$1 - hero.foot.$1).abs() > radius || (p.$2 - hero.foot.$2).abs() > radius) return 1;
    final gap = hero.gap(p, dot: dot);
    // What the largest leaf covers comes out as it folds up.
    final weight = t < _big
        ? m.open(hero.day, t)
        : t < _blue + .45
            ? s01((t - _big) / .34) * (1 - s01((t - _blue) / .42))
            : s01((t - m.home - .72) / .33);
    // Let the neighbouring blade grow from under the rim. A dot needs
    // only its own radius of clear paper before it can stand at full size.
    return mix(1, dot ? s01(gap / 2.5) : s01((gap + 4) / 4), weight);
  }

  void marks() {
    final blend = s01((t - _drop + .045) / .34);
    if (t < _whip) weekDots();
    final big = s.big;
    // The original timings already hold back the neighbours of the peak.
    if (s.adaptation > 0 &&
        alone == null &&
        t >= _drop &&
        t >= s.run.sprout[big.i] &&
        (t < big.shuts || t > s.months[big.month].home + .6 || t > _big && t < _blue + .45)) {
      final move = t > _blue + .45 || t > _full + 1.3 && t < _big
          ? (big.coil, big.rotCoil / deg, big.coilSize, big.coilSize)
          : t >= _big
              ? (big.stem, big.rotStem / deg, s.heroSize, s.heroSize)
              : s.marks[big.i]!.pose(t);
      final k = big.i < 7 ? math.max(blend, s01((t - _drop + .05) / .18)) : 1.0;
      if (move.$4 * k > .02) {
        largest = _Silhouette(big, (move.$1, move.$2, move.$3 * k, move.$4 * k));
      }
    }
    final skip = outside;
    final coil = t >= s.homeEnd && !turning;
    final held = !turning &&
        page == _Page.rose &&
        t < script.wrap &&
        (!script.named || s.freshLoans || t >= script.raspberry + 1.9);
    final solid = coil || held;
    final plainInk = solid ? (page == _Page.last ? _green : page.dim) : _green;
    final own = alone == null ? null : s.year.months[alone!];
    for (final day in own == null ? s.days : s.days.getRange(own.from, own.to + 1)) {
      if (skip != null && skip[day.month] || elsewhere(day)) continue;
      if (day.i < 7 && blend < 1) {
        final d = s.examples[day.i];
        if (blend > 0 && !d.quiet && !day.quiet && day.bend == d.bend) {
          final move = s.teaching[d.i]!.pose(t), next = s.marks[d.i]!.pose(t);
          final base = (day.rotCoil - d.rotCoil) / deg;
          final turn = next.$2 - move.$2 - 360 * ((base + 180) / 360).floor();
          final p = s.whip(mix(d.onCoil, day.onCoil, blend), t);
          leaf(day, s.marks[d.i]!, art.leaves[d.i], 1, false, (
            p,
            move.$2 + turn * blend,
            mix(move.$3 * d.width / day.width, next.$3, blend),
            mix(move.$4 * d.len / day.len, next.$4, blend)
          ));
          continue;
        }
        if (d.quiet) {
          if (t >= _hit + .95 - .5 / 60) {
            final u = t - s.run.sprout[d.i];
            final v = (1 + .17 * bump(t - _bt(10) + .04 - (d.i - 1) * .035, .07, .22)) *
                (1 -
                    .3 * bump(u + .34, .2, .16) +
                    .55 * bump(u + .02, .1, .42) -
                    .16 * bump(u - .42, .12, .2));
            put(5, art.examples[d.i], _ink, s.whip(d.onCoil, t), 0, v * (1 - blend) / 1.2);
          }
        } else if (t >= s.run.sprout[d.i]) {
          leaf(d, s.teaching[d.i]!, art.examples[d.i], 1 - blend, true);
        }
        if (blend == 0) continue;
      }
      final i = day.i, ts = s.run.sprout[i];
      if (i >= 7 &&
          t < _full + .2 &&
          t >= s.comes(day) &&
          t <
              (s.hidden(day)
                  ? s.gone(day)
                  : day.quiet
                      ? ts - .5 / 60
                      : ts + .1)) {
        final (p, v) = s.early(day, t);
        final free = space(day, p, dot: true);
        final size = free < .55
            ? .001
            : _whole(v * free * (day.quiet ? 1 : _whole(1 - s01((t - ts - .01) / .08))));
        probe?.mark('waiting', i, p, 0, size * 2.05, size * 2.05, _ink);
        put(8, art.waiting[i], _ink, p, 0, size);
      }
      if (t < ts - .5 / 60) continue;
      final show = i < 7 ? blend : 1.0;
      if (day.quiet) {
        final p = s.foot(day, t), k = under(p);
        final color = !s.year.days[i].isKnown
            ? (k.color == _paper ? _pale : k.dim)
            : k == _Page.last
                ? _ink
                : k == _Page.paper
                    ? _blend(_ink, _pale, (t - s.pale(day.month, day.onStem)) / .14)
                    : k.dim;
        final at = _offset(p, offsets[day.month], 0);
        final size = s.dotSize(day, t) *
            show *
            space(day, p, dot: true) *
            mix(.62, 1, s.months[day.month].open(day, t)) /
            1.2;
        probe?.mark('dot', i, at, 0, size * 2.46, size * 2.46, color);
        put(5, art.leaves[i], color, at, 0, size);
      } else {
        final mark = s.marks[i]!;
        // On the settled vine and on the loan page only the hinge and
        // the beat accents still move an ordinary small leaf.
        if (solid &&
            day.len <= 30 &&
            !day.big &&
            mark.layer == 0 &&
            !(i > big.i && i <= big.i + 5)) {
          final (base, a) = coil ? (day.coil, day.rotCoil) : s.months[day.month].joint(day, t);
          final scale = mark.accents(t, coil ? day.coilSize : day.stemSize) *
              (largest == null ? 1 : space(day, base));
          if (scale < .005 || s.reel.extended && scale * day.len * view.$1 < 1.2) continue;
          final theta = a + mark.hinge.at(t);
          probe?.mark('leaf', i, base, theta, day.len * scale, day.width * scale, plainInk);
          put(0, art.leaves[i], plainInk, base, theta, scale);
        } else {
          leaf(day, mark, art.leaves[i], show, false);
        }
      }
    }
  }

  void leaf(Day d, _Leaf mark, Path path, double blend, bool example, [_Move? placement]) {
    final recent = s.freshLoans && cut?.scene == WrappedScene.loans;
    final (b, q, w, h) = placement ?? mark.pose(t, receiving: recent);
    if (!example) {
      blend *= space(d, b);
      if (t < _full + 1 && s.hold.containsKey(d.i)) blend *= s01((t - s.hold[d.i]!) / .2);
    }
    final x = w * blend, y = h * blend;
    if (y < .005 || s.reel.extended && y * d.len * view.$1 < 1.2) return;
    final a = q * deg, p = _offset(b, offsets[d.month], 0);
    final middle = _offset(p, math.sin(a) * d.len * y * .5, -math.cos(a) * d.len * y * .5);
    final k = under(middle), loan = mark.loan, fly = mark.flight;
    var color = example ? _green : foliage(d, middle);
    if (k == _Page.blue && fly != null && t >= fly.lit - .03) color = _paper;
    if (k == _Page.rose) {
      if (!recent && fly != null && t < fly.hit) color = _paper;
      if (loan != null) color = _blend(color, _paper, (t - script.lentAt(loan) + .08) / .07);
    }
    probe?.mark(example ? 'example' : 'leaf', d.i, p, a, d.len * y, d.width * x, color);
    if (!recent && fly != null && !fly.writing.hand && t >= fly.out.go && t < fly.back.land) {
      put(7, art.cached(('letter', d), d.onLetter), color, p, a, x, y);
      return;
    }
    if (d.len <= 30) {
      put(mark.layer, path, color, p, a, x, y);
      return;
    }
    final rim = art.cached(('rim', d), () => rimOf(d.len, d.width, d.bend, d.i + 99));
    final vein = art.cached(
        ('vein', d), () => slit(d.len, d.bend, math.min(1.05, .2 + d.len * .0125) * 2.3, .12, .9));
    final full = d.big || d.len >= 42 && d.len < 44 || t < _drop + .02;
    final width = full ? 3.2 : 3.2 * clamp((t - s.unwind(d.month)) / .35);
    if (d.big && turning && previous == _Page.paper && t >= _blue - .03) {
      final (z, dx, dy, angle) = s.camera.state(t);
      final local = Path();
      add(local, edge, (270, 480), -angle * deg, 1 / z, 1 / z, (270 + dx, 480 + dy));
      final body = Path(), border = Path(), slit = Path();
      add(body, path, p, a, x, y);
      add(border, rim, p, a, x, y);
      add(slit, vein, p, a, x, y);
      splitLeaf = () {
        drawPath(border, _paper, width * y);
        drawPath(slit, _paper);
        drawPath(body, _green);
        canvas.save();
        canvas.clipPath(local);
        drawPath(border, page.color, width * y);
        drawPath(slit, page.color);
        drawPath(body, page.dim);
        canvas.restore();
      };
    } else {
      if (width > 0) put(1, rim, k.color, p, a, x, y, width * y);
      put(3, vein, k.color, p, a, x, y);
      put(4, path, color, p, a, x, y);
    }
  }

  void weekDots() {
    final held = r3(_hit + .95);
    for (final d in s.examples) {
      final i = d.i, out = d.quiet ? held : s.run.sprout[i], b = s.rolls[i];
      if (t < b + (i == 0 ? .5 : -.5) / 60 || t >= (d.quiet ? held - .5 / 60 : out + .18)) continue;
      final (p, a, x, y) = _rolling(s, d, t);
      put(8, art.waiting[i], _ink, p, a * deg, x, y);
    }
  }

  void stems() {
    final c = s.coil;
    if (t < _whip) weekStem();
    if (t >= _whip && t < s.homeEnd) {
      var start = 0.0;
      for (final m in s.months) {
        if (t < m.out - .5 / 60) break;
        start = m.endFraction;
        if (outside?[m.m] == true || alone != null && alone != m.m) continue;
        if (script.named && t > _gather && t < script.raspberry + .6 && s.duck(m.m, t) < .02) {
          continue;
        }
        final pose = m.pose(t), dx = offsets[m.m];
        if (pose is Curl && alone == null && !_Frame.trails(pose)) continue;
        final n = pose.k > .98
            ? (s.field.stems[m.m].h > 330 ? 13 : 10)
            : m.m < 2
                ? 26
                : 18;
        final d = s.days[s.year.months[m.m].from];
        if (!turning && dx == 0 && m.atRest(pose)) {
          final path = art.cached(
              m, () => smooth([for (var j = 0; j <= n; j++) pose.at(j / n)], closed: false));
          put(2, path, foliage(d, d.stem, stem: true), (0, 0), 0, 1, 1, 1.5);
          continue;
        }
        final points = pose is Curl
            ? pose.line(curl: alone != null, out: alone == null || !_Frame.trails(pose))
            : [for (var j = 0; j <= n; j++) _offset(pose.at(j / n), dx, 0)];
        // A stem entirely on one side of the turning page needs only
        // the ordinary curve, without subdivision at the paint boundary.
        if (!turning || onePage(points)) {
          put(2, _path(smooth(points, closed: false)), foliage(d, points.first, stem: true), (0, 0),
              0, 1, 1, 1.5);
        } else {
          final line = finer(points, math.max(4, (90 / points.length).round()));
          var a = 0, color = foliage(d, line.first, stem: true);
          for (var i = 1; i < line.length; i++) {
            final next = foliage(d, line[i], stem: true);
            if (next != color || i == line.length - 1) {
              put(2, _path(smooth(line.sublist(a, i + 1), closed: false)), color, (0, 0), 0, 1, 1,
                  1.5);
              a = i;
              color = next;
            }
          }
        }
      }
      if (start < 1 && alone == null) {
        final last = s.days.length - 1;
        final end = clamp(c.q(math.min(last, s.run.reach(t + .05) + .2)) +
            (1 - c.q(last)) * s01((t - _full + .04) / .18));
        put(2, _trim(art.coil, start, end, art.metric), _green, (0, 0), 0, 1, 1, 1.5);
      }
    }
    if (t >= _bt(19.96) && t < _full + .2) {
      final z = math.min(s.days.length - 1.0, s.run.reach(t + .05) + .2);
      final w = mix(1.2, 0, s01((t - _full) / .18)) *
          (1 -
              s01((t - _bt(s.run.accent - .34)) / .06) *
                  (1 - s01((t - _bt(s.run.accent + .1)) / .06)));
      if (z >= 6.3 && w > .05) {
        final a = math.max(6.0, z - 13);
        P at(double v) => t < _whip ? s.whip(v, t) : c.at(v);
        final p = [for (var i = 0; i <= 14; i++) at(c.q(mix(a, z, i / 14)))];
        put(2, _path(ribbon(p, 1.5, 1.5 + w)), _green, (0, 0));
        put(2, _path(bead((1.5 + w) / 2, 3)), _green, p.last);
      }
    }
    if (t >= s.homeEnd) {
      var end = page == _Page.last ? 1.0 : 0.0;
      if (turning) {
        end = 0;
        for (var i = 1; i <= 60; i++) {
          if (under(c.at(i / 60)) == _Page.last) end = i / 60;
        }
      }
      if (end < 1) {
        put(2, _trim(art.coil, end, 1, art.metric), _Page.green.dim, (0, 0), 0, 1, 1, 1.5);
      }
      if (end > 0) put(2, _trim(art.coil, 0, end, art.metric), _green, (0, 0), 0, 1, 1, 1.5);
    }
    for (final f in s.flowers) {
      if (t < f.open - .05) continue;
      final a = f.base(t), b = f.point(t);
      final closed =
          f.stay ? 0.0 : clamp((t - f.shut - .08) / .16) * (1 - clamp((t - f.edge + .02) / .22));
      final u = bez(.16, 1, .3, 1)((t - f.open + .05) / .14) *
          (1 - (1 - closed) * 3.4 / math.max(3.4, _dist(a, b)));
      final p = _lerp(a, b, u);
      batch(2, under(a) == _Page.last ? _green : _Page.green.dim, 1.2)
        ..moveTo(a.$1, a.$2)
        ..lineTo(p.$1, p.$2);
    }
  }

  void weekStem() {
    if (t <= _hit + .1) return;
    final c = s.exampleCoil, at = s.week.at(t), first = _weekTimes.first - .06;
    if (t < first) {
      final k = s01((t - _hit - .1) / (first - _hit - .1));
      if (k < .04) return;
      put(
          2,
          _path(ribbon([for (var j = 0; j <= 8; j++) at(c.q(0) * (1 - k + k * j / 8))],
              mix(.8, 1.6, k), .95)),
          _green,
          (0, 0));
      return;
    }
    var q = c.q(0), prev = first;
    for (var i = 1; i < 7; i++) {
      final end = i == 3 ? _bt(12) - .06 : _weekTimes[i] - .05, a = math.max(prev + .02, end - .3);
      q = mix(q, c.q(i) + (i == 3 ? .0006 : 0), s01((t - a) / (end - a)));
      prev = end;
    }
    final n = math.max(8, (26 * q / s.weekEnd).round());
    final points = [for (var i = 0; i <= n; i++) at(q * i / n)];
    put(
        2,
        _path(ribbon(
            points,
            1.6,
            q < s.weekEnd * .98
                ? .95
                : t > _drop - .03
                    ? 1.5
                    : 1.35)),
        _green,
        (0, 0));
    if (s.run.reach(t + .05) > 6.05) {
      final z = s.coil.q(s.run.reach(t + .05)), a = s.weekEnd - 5 / c.length;
      final k = math.max(2, ((z - s.weekEnd) * c.length / 6).ceil());
      put(
          2,
          _path(smooth([for (var i = 0; i <= k; i++) s.whip(mix(a, z, i / k), t)], closed: false)),
          _green,
          (0, 0),
          0,
          1,
          1,
          1.5);
    }
  }
}

_Move _rolling(_Story s, Day d, double t) {
  final i = d.i, out = d.quiet ? r3(_hit + .95) : s.run.sprout[i], b = s.rolls[i];
  final u = t - out, v = t - _hit;
  var x = 1.0, y = 1.0;
  if (i == 0) {
    final q = spring(v, .42, .075);
    var k = 1.12 * math.max(.001, spring(v, .26, .12)), g = 1.0;
    for (final z in s.rolls.skip(1)) {
      g += .13 * bump(t - z + .02, .03, .12);
    }
    x = k * g * mix(1.5, 1, q);
    y = k * g * mix(.66, 1, q);
  } else {
    x = y = mix(.5, 1, s01((t - b) / .1)) *
        (1 + .17 * bump(t - _bt(10) + .04 - (i - 1) * .035, .07, .22));
  }
  if (!d.quiet) {
    final k = (1 - .18 * bump(u + .16, .09, .06) + .34 * bump(u + .06, .07, .09)) *
        (1 - s01((u - .02) / .14));
    x *= k;
    y *= k;
  }
  final q = s.beadPoint(i, t);

  return (
    s.week.at(t)(q),
    (q - d.onCoil) * s.exampleCoil.length / 2.05 / 3 / deg,
    math.max(.001, x),
    math.max(.001, y)
  );
}
