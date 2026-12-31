part of 'film.dart';

extension _Garden on _Story {
  void placeFlowers() {
    final caps = [
      for (final d in days)
        if (!d.quiet) (d.tip(coiled: true, k: .12), d.tip(coiled: true, k: .88), d.width * .46)
    ];
    final vine = [for (var v = 0.0; v <= 1; v += .0012) coil.at(v)];
    const radius = 12.2;
    final nearby = <(P, P, double)>[], arcs = <P>[];
    double room(P p, double needed) {
      var v = 60.0;
      final edge = radius + math.max(0, math.max(40 - p.$1, p.$1 - 500));
      final limit = needed + edge;
      for (final (a, b, w) in nearby) {
        final x = b.$1 - a.$1, y = b.$2 - a.$2;
        final u = clamp(((p.$1 - a.$1) * x + (p.$2 - a.$2) * y) / (x * x + y * y));
        v = math.min(v, hypot(p.$1 - a.$1 - x * u, p.$2 - a.$2 - y * u) - w);
        if (v < limit) return double.negativeInfinity;
      }
      for (final z in arcs) {
        v = math.min(v, _dist(z, p) - 1);
        if (v < limit) return double.negativeInfinity;
      }
      for (final f in flowers) {
        v = math.min(v, _dist(f.center, p) - radius - 12);
      }
      for (final l in loans) {
        final seat = l.endSeat;
        v = math.min(v, _dist(seat.at, p) - (l.day.len / 2 + 6.2) * seat.scale);
      }
      return v - edge;
    }

    for (final (k, i) in script.flowers.indexed) {
      final d = days[i], a = coil.angle(d.onCoil);
      // No candidate is more than 39 units from this day. More distant
      // parts of the vine cannot affect the capped clearance score.
      nearby
        ..clear()
        ..addAll(caps.where((z) => _dist(z.$1, d.coil) < 62 + z.$3 + _dist(z.$1, z.$2)));
      arcs
        ..clear()
        ..addAll(vine.where((p) => _dist(p, d.coil) < 62));
      var best = -1e9;
      P center = d.coil;
      for (final side in [1, -1]) {
        for (var h = 14.0; h <= 32; h += 1.5) {
          for (var g = -22; g <= 22; g += 2) {
            // Stop scanning the vine once this spot cannot beat the best one.
            final needed = (best + g.abs() * .11 + (h - 19).abs() * .12) / 4 - 1e-9;
            if (needed > 1.8) continue;
            final z = _offset(d.coil, math.cos(a + side * math.pi / 2) * h + math.cos(a) * g,
                math.sin(a + side * math.pi / 2) * h + math.sin(a) * g);
            final score = math.min(1.8, room(z, needed)) * 4 - g.abs() * .11 - (h - 19).abs() * .12;
            if (score > best) {
              best = score;
              center = z;
            }
          }
        }
      }
      flowers.add(_Flower(this, d, k, center, radius));
    }
  }
}

class _Flower {
  _Flower(this.s, this.day, this.k, this.center, this.radius) {
    final script = s.script, n = script.flowers.length;
    final keep = script.savings
        ? math.max(1,
            math.min(n, script.salary ? script.worth : (n * s.year.stayed / s.year.cameIn).round()))
        : n;
    stay = k >= n - keep;
    open = script.payAt(k) - .16;
    shut = r3(script.out - .04 + k * math.min(.036, .36 / math.max(1, n - keep)));
    wide = script.keep - .1 + (k - n + keep) * math.min(.09, .4 / math.max(1, keep));
    edge = s.crossing(_Page.last, center);
    key = script.pressAt(_Key.pay) + k * math.min(.012, .15 / n);
    petals = adey(radius, day.i).map((p) => (p.$1, p.$2 > 180 ? p.$2 - 360 : p.$2)).toList()
      ..sort((a, b) => b.$2.abs().compareTo(a.$2.abs()));
    final rng = Rng(k + 3);
    for (final (x, y) in const <P>[
      (0, 0),
      (2.1, -.6),
      (-1.7, -1.3),
      (.3, 2.1),
      (-1.5, 1.4),
      (1.3, -2.3)
    ]) {
      eye.add((
        dot(.92, k * 7 + jsRound(x * 10).toInt()),
        (x + (rng() - .5) * .5, y + (rng() - .5) * .5)
      ));
    }
  }
  final _Story s;
  final Day day;
  final int k;
  final P center;
  final double radius;
  late final bool stay;
  late final double open, shut, wide, edge, key;
  late final List<(Shape, double)> petals;
  final eye = <(Shape, P)>[];
  // On a direct cut to income a flower may open while its month is still winding up.
  P base(double t) =>
      !s.script.lending && t < s.months[day.month].homeEnd ? s.foot(day, t) : day.coil;
  P point(double t) {
    if (s.script.lending || t >= open + .33 || t >= s.months[day.month].homeEnd) return center;
    final p = base(t);
    // Small differences in payday timing can make flowers trade
    // places on the way in. Guide them along parallel nearby paths.
    final u =
        (1 - s01((t - open + .05) / .38)) * math.min(1.0, 46 / math.max(1, _dist(p, day.coil)));
    return _offset(center, (p.$1 - day.coil.$1) * u, (p.$2 - day.coil.$2) * u);
  }

  bool isOpen(double t) => t >= open && (stay || t < shut || t >= edge);

  double size(double t) {
    var v = 1.65 * math.max(0.0, step(t - open, 2.6, .42));
    if (stay) {
      if (s.script.savings && t > wide - .1) {
        v = mix(1.65, 2.5, step(t - wide, 2.2, .42)) * (1 - .16 * bump(t - wide + .1, .09, .1));
      }
    } else if (t >= shut) {
      v = mix(1.65, 1.05, s01((t - shut) / .26));
    }
    if (t >= edge) {
      v = mix(stay ? (s.script.savings ? 2.5 : 1.65) : 1.05, 1, s01((t - edge) / .5)) *
          (1 + (stay ? .12 : .6) * math.max(0, nudge(t - edge, .3, .1)));
    }
    return math.max(
        .001,
        v *
            (1 +
                .42 * bump(t - key + .04, .09, .34) +
                .12 * bump(t - s.script.last - day.i / s.days.length * .6, .1, .36)));
  }

  double fan(double t, double u) {
    var v = .1 + .9 * step(t - open - u * .075, 2.5, mix(.4, .75, u));
    if (!stay && t >= shut) v = mix(v, .34, s01((t - shut - u * .04) / .2));
    if (t >= edge) v = stay ? 1 : mix(.34, 1, step(t - edge - u * .05, 2.4, mix(.45, .8, u)));
    return v;
  }

  double angle(double t, double a) {
    final v = fan(t, a.abs() / 180);
    return v <= 1
        ? a * v
        : a + a.sign * math.min(a.abs() * (v - 1), 10 * math.min(1, (v - 1) / .1));
  }

  double turn(double t) {
    var r = -70 * (1 - step(t - open, 1.6, .48));
    if (stay && s.script.savings) {
      if (t > wide - .1) r += 30 * step(t - wide, 1.9, .4) - 12 * bump(t - wide + .1, .1, .14);
      r += kick(t - r3(s.script.keep + _beat) + .02, 13, .36, .1, .55) -
          kick(t - r3(s.script.keep + 2 * _beat) + .02, 13, .36, .1, .55);
    }
    if (!stay && t > shut) r -= 34 * s01((t - shut) / .34);
    if (t >= edge) {
      r = (stay ? (s.script.savings ? 30 : 0) : -34) * (1 - s01((t - edge) / .5)) +
          kick(t - edge, 22, .38, .1, .85);
    }
    if (t > key - .04) r += 45 * step(t - key + .04, 2.1, .5);
    return r;
  }
}
