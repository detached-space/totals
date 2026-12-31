part of 'film.dart';

class _Leaf {
  _Leaf(this.s, this.d, {this.example = false}) {
    final i = d.i, m = d.month, l = d.len, ts = s.run.sprout[i], big = s.big, delta = i - big.i;
    final sc = d.relCoil.sign, sf = d.relStem.sign, soft = math.min(1.0, 13 / math.max(6, l) + .2);
    final script = s.script, month = s.months[m], kicks = <P>[], week = i < 7;
    final near = (m - s.top).abs();
    final end = math.max(
            month.outEnd,
            m == s.top
                ? s.riseEnd
                : near <= 3
                    ? _shoot + 1.35
                    : 0.0) +
        .02;
    final windows = <P>[
      (ts, ts + .3),
      if (!example) ...[
        (d.opens - .02, end),
        for (final q in s.pushes[m]) (q.$1, q.$1 + q.$4),
        if (m == s.focus) (_big + .4, _blue + .95),
        if (script.named) ...[
          (_gather - .18, s.writing!.gone[m] + .6),
          (script.raspberry, script.raspberry + 1.9)
        ],
        (month.home - .02, month.homeEnd + .02),
      ],
      if (ts < _whip) (ts, _whip + .02)
    ];
    if (week) {
      final days = example ? s.examples : s.days;
      for (var q = 1; q <= 3 && i + q < 7; q++) {
        if (!days[i + q].quiet) {
          kicks.add((s.run.sprout[i + q] + .08, sc * (i + q == 6 ? .34 : .15) / q));
        }
      }
    } else {
      for (final (_, b, _, z, _) in s.run.strides) {
        final n = z - i, q = _bt(b);
        if (n > 0 && n < 16 && ts < q) {
          kicks.add((q - .03 + n * .012, -sc * .42 * (1 - n / 17) * soft));
        }
      }
    }
    if (!example) {
      final count = s.days.length;
      kicks.add((_full + .02 + (count - 1 - i) / count * .4, -sc * .34 * soft));
      pops.add((d.opens + .1 + .0025 * l, .16 * math.min(1, 13 / math.max(6, l)), .1, .34));
      final n = delta.abs();
      if (!week && n > 0 && n < 5) {
        kicks.add((
          math.max(s.run.sprout[big.i], ts) + .08 + n * .03,
          delta.sign * const [0, .34, .22, .14, .08][n].toDouble()
        ));
      }
      if (d.big) {
        kicks.addAll(
            [(_fill + .2 + .06, -sf * .10), (_blue - .3, sf * .1), (_blue - .02, sf * .22)]);
      } else if (m == s.focus && n < 14) {
        kicks.add((_fill + .12 + n * .02, sf * .28 * (1 - n / 15) * soft));
      }
      final j = s.highlights.indexOf(d);
      if (j >= 0 && script.activeMonths >= 3) {
        final q = _bt(38 + j * .5) + .3;
        pops.add((q, .24, .07, .34));
        kicks.add((q, -sf * .26 * soft));
      }
      for (final (k, loan) in script.loans.indexed) {
        if (k > 0 && loan.backOn == i) kicks.add((script.beadAt(k) - .48, sf * .5 * soft));
      }
      final loan = s.loanIndex[i];
      if (loan != null) {
        kicks.add((script.lentAt(loan), -sf * .45));
        if (script.loans[loan].isBack) {
          kicks.add((script.beadAt(loan) + .02, -.85 * math.min(1, 14 / l)));
        }
        pops.add((script.pressAt(_Key.loan) + loan * .014 - .04, .3, .09, .32));
      }
      final name = s.nameIndex[i];
      if (name != null) kicks.add((s.writing!.lit(name), -sf * .3));
      for (final (k, p) in script.flowers.indexed) {
        final w = i - p;
        if (w > 0 && w < 8) {
          final q = script.payAt(k) + .06 + w * .035;
          pops.add((q, (.42 - w * .03) * math.min(1, 15 / l), .12, .4));
          kicks.add((q, sc * .3 * (1 - w / 9) * soft));
        }
      }
      final p = s.days.first.coil;
      final u = math.sin(math.atan2(d.coil.$2 - p.$2, d.coil.$1 - p.$1) -
          (d.rotCoil - math.pi / 2 + math.atan(d.bend)));
      final edge = s.crossing(_Page.last, d.coil),
          key = script.pressAt(_Key.leaves) + i / count * .14,
          last = script.last + i / count * .6;
      kicks.addAll([
        (edge, .6 * soft * (u < 0 ? -1 : 1) * math.max(.5, u.abs())),
        (key, -sc * .22 * soft),
        (last, -sc * .16 * soft)
      ]);
      pops.addAll([
        (edge - .02, .34 * soft + .05, .1, .42),
        (key - .05, .3 * math.min(1, 13 / l), .09, .32),
        (last, .2 * math.min(1, 15 / l), .12, .36)
      ]);
      if (name != null) {
        final q = script.pressAt(_Key.name) + name / script.paid.length * .12;
        pops.add((q - .04, .9, .1, .36));
        kicks.add((q, (name.isOdd ? 1 : -1) * .4 * soft));
      }
    }
    calm = !week && d.sideCoil > 0 && _dist(d.tip(coiled: true), big.tip(coiled: true)) < 18;
    hinge = Hinge(
        month: month,
        day: d,
        onMonthFrom: example ? double.infinity : _whip,
        sample: (t) {
          if (example || t < _whip && ts < _whip) return (foot(t), lead(t));
          return month.joint(d, t);
        },
        len: l,
        f: swings(l) * (week ? .85 : 1.05),
        z: d.big
            ? .3
            : week
                ? .26
                : .29,
        shut: -sc *
            math.min(
                i == 6
                    ? .6
                    : calm
                        ? .1
                        : .85,
                math.max(0, d.relCoil.abs() - .1)),
        t0: ts,
        kicks: kicks.where((k) => k.$1 >= ts).toList(),
        windows: [...windows, for (final k in kicks) (k.$1, k.$1 + .3)],
        air: .9,
        rest: d.side == d.sideCoil ? sc * math.min(d.relCoil.abs(), d.relStem.abs()) : null);
    if (!example && s.nameIndex.containsKey(i)) flight = _Trip(this, s.nameIndex[i]!);
  }
  final _Story s;
  final Day d;
  final bool example;
  final pops = <_Push>[];
  late final int? loan = s.loanIndex[d.i];
  late final layer = flight != null
      ? 7
      : loan != null
          ? 6
          : 0;

  double accents(double t, double scale) {
    for (final (q, a, up, dn) in pops) {
      if (t > q && t < q + up + dn) scale *= 1 + a * bump(t - q, up, dn);
    }
    return scale;
  }

  late final Hinge hinge;
  late final bool calm;
  _Trip? flight;
  P foot(double t) => example ? s.whip(d.onCoil, t) : s.foot(d, t);
  double lead(double t) => example ? d.rotCoil + s.week.turn(t, d.onCoil) : s.lead(d, t);
  P unfold(double t) {
    final i = d.i, u = t - s.run.sprout[i];
    if (u > 4) return (1, 1);
    if (u <= 0) return (.001, .001);
    if (i >= 7) {
      final y = math.max(.001, step(u, clamp(swings(d.len) * 1.5, 1.9, 4.3), calm ? .9 : .43));
      return (y, y);
    }
    final (fy, zy, lag, fx, zx) = i == 6
        ? (1.0, .62, .09, 1.15, .6)
        : i == 0
            ? (1.38, .6, .05, 1.6, .58)
            : (2.4, .5, .05, 2.7, .5);
    final y = math.max(.001, step(u, fy, zy));
    return (math.max(.001, y * (.24 + .76 * math.max(0, step(u - lag, fx, zx)))), y);
  }

  _Move pose(double t, {bool receiving = false}) {
    final fly = flight;
    if (!receiving && fly != null && t >= fly.start && t <= fly.end) {
      final v = fly.pose(t);
      if (t <= fly.back.land || s.adaptation == 0) return v;
      // The receiving stem is already moving when the next scene is short.
      final u = s01((t - fly.back.land) / (fly.end - fly.back.land));
      final actual = pose(t, receiving: true);
      // Unwrap once at the hand-off. Rechoosing the shortest arc on
      // every frame makes a leaf turn backwards as it crosses 180°.
      return (
        _lerp(v.$1, actual.$1, u),
        mix(v.$2, actual.$2 + fly.turns, u),
        mix(v.$3, actual.$3, u),
        mix(v.$4, actual.$4, u)
      );
    }
    final (x, y) = unfold(t);
    final (base, angle) = example || t < _whip ? (foot(t), lead(t)) : s.months[d.month].joint(d, t);
    var turn = (angle + hinge.at(t)) / deg, k = 1.0, narrow = 1.0;
    final delta = d.i - s.big.i, script = s.script;
    if (!example) {
      if (d.big && t >= _big && t < _fill + 1.6) {
        k *= t < _big + .5
            ? mix(1, .72, s01((t - _big) / .5))
            : t < _fill
                ? .72 - .045 * math.sin(math.pi / 2 * clamp((t - _fill + .16) / .16))
                : mix(.675, 1, step(t - _fill, 1.35, .5));
      }
      if (delta > 0 && delta <= 5 && s.big.i >= 7 && s.adaptation == 0) {
        if (delta == 5 || delta == 2) {
          final z = delta == 5 ? d.opens : _bt(s.run.accent) + .463;
          k *= math.max(.001, step(t - z, 2, .5));
        }
        if (delta < 5 && t >= _big) {
          final z = _blue + .62 + delta * .04;
          k *= math.max(.001, t < z ? 1 - s01((t - _big - .02) / .3) : step(t - z, 2, .5));
        }
      }
      if (d.big && s.heroSize > 1) {
        k *= mix(1, s.heroSize, s01((t - _big) / .85) * (1 - s01((t - _blue) / .65)));
      }
      if (d.stemSize != 1 || d.coilSize != 1) {
        final m = s.months[d.month];
        final standing = t <= m.out || t >= m.homeEnd ? 0.0 : m.pose(t).k;
        final base = mix(d.coilSize, d.stemSize, standing);
        final hero = d.big ? s01((t - _big) / .46) * (1 - s01((t - _blue) / .45)) : 0.0;
        k *= mix(base, 1, hero);
      }
      final open = s.months[d.month].open(d, t);
      if (open < 1) {
        // Folded: small, narrow, and close to the stem.
        k *= mix(math.min(.5, 7 / d.len + .08), 1, open);
        narrow = mix(.7, 1, open);
      }
      final ring = loan;
      if (ring != null) {
        final tl = script.lentAt(ring), z = s.home(d.month);
        if (t >= tl - .1) {
          k *=
              t < z ? 1 + .5 * spring(t - tl + .1, .16, .16) : mix(1.5, 1, s01((t - z) / Month.db));
        }
      }
      if (fly != null) {
        if (t > fly.end) turn += fly.turns;
        if (t >= fly.lit && t <= fly.out.go) {
          k *= 1 + .25 * spring(t - fly.lit, .3, .12) + .5 * bump(t - fly.lit, .08, .26);
          turn -= d.relStem.sign * 13 * spring(t - fly.lit, .25, .12);
        }
        if (t >= fly.clearAt) {
          k *= 1 - .97 * s01((t - fly.clearAt) / .18) * (1 - s01((t - s.home(d.month)) / Month.db));
        }
      } else if (script.named && t >= _gather - .18 && t <= script.raspberry + 1.9) {
        final a = s.duck(d.month, t);
        k *= math.max(.001, a < .28 ? .7 * a / .28 : 1 - .3 * (1 - a) / .72);
      }
      k = accents(t, k);
    }
    return (base, turn, math.max(.001, x * k * narrow), math.max(.001, y * k));
  }
}

extension _Waiting on _Story {
  double comes(Day d) => run.arrivals[d.i].$1;
  bool hidden(Day d) => adaptation == 0 && big.i >= 7 && d.i > big.i && d.i < big.i + 6;
  double gone(Day d) => r3(run.sprout[big.i] + .05 + .022 * (d.i - big.i));
  (P, double) early(Day d, double t) {
    final (at, q, r, jump) = run.arrivals[d.i];
    final ts = run.sprout[d.i], u = t - at;
    if (u <= 0) return (d.coil, .001);
    final k = 1 - s01((d.i - 34) / 30);
    final scale = u >= 2.6 ? 1.0 : mix(mix(.92, 1, k), 1, spring(u, .12, .14));
    final j = jump == 0 ? 0.0 : bump(t - q, .06, .3) * jump;
    final p = k > 0 && t < _whip ? _lerp(d.coil, whip(d.onCoil, t), k) : d.coil;
    final b = j == 0 && scale == 1
        ? p
        : _offset(_lerp((270, 354), p, scale), 7 * j * (d.coil.$1 - 270) / r,
            7 * j * (d.coil.$2 - 354) / r);
    var v =
        mix(.34, 1, spring(u, .38, .09)) * (1 + .28 * j) * mix(1, 1.2, s01((t - _drop - .2) / .6));
    var knock = 0.0;
    for (final (a, z) in run.knocks) {
      if (d.i >= z) knock += bump(t - a - (d.i - z) * .0005, .05, .2);
    }
    v *= hidden(d)
        ? _whole(1 - s01((t - gone(d) + .07) / .06))
        : 1 + math.max(.45 * bump(t - ts + .1, .07, .09), .6 * knock);
    return (b, v);
  }

  double quietAt(int j) => quietPops[j];
  double dotSize(Day d, double t) {
    final j = quietIndex[d.i], u = t - run.sprout[d.i];
    if (j == null) {
      return script.named ? .72 * clamp(duck(d.month, t) / .28) : .72;
    }
    var v = 1.0;
    if (d.i >= 7) {
      v = hidden(d)
          ? math.max(.001, step(u, 3.2, .42))
          : u < .4
              ? early(d, t).$2 * mix(1, 1 / 1.2, s01(u / .22)) * (1 - .3 * bump(u - .03, .06, .12))
              : 1;
    } else {
      v = (1 + .17 * bump(t - _bt(10) + .04 - (d.i - 1) * .035, .07, .22)) *
          (1 -
              .3 * bump(u + .34, .2, .16) +
              .55 * bump(u + .02, .1, .42) -
              .16 * bump(u - .42, .12, .2));
    }
    final pop = quietAt(j), key = script.pressAt(_Key.quiet) + j / year.quietDays * .1;
    v *= 1 + .2 * s01((t - pop) / .2) + 1.6 * bump(t - pop, .08, .36);
    if (script.named && t > _gather && t < script.raspberry + 1.9) {
      v *= clamp(duck(d.month, t) / .28, .001);
    }
    if (t >= script.end - .03 && t < script.end + 1.2) {
      final edge = quietEdges[d.i]!;
      if (t > edge && t < edge + .5) v *= 1 + .9 * math.max(0, nudge(t - edge, .3, .09));
    }
    return v *
        (1 +
            1.5 * bump(t - key + .04, .09, .36) +
            .5 * bump(t - script.last - d.i / days.length * .6, .1, .34));
  }
}

double _whole(double v) => v < .34 ? .001 : v;
