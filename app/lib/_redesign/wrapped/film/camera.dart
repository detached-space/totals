part of 'film.dart';

const _paper = Color(0xfff6eedb),
    _ink = Color(0xff1e2320),
    _green = Color(0xff1f6b4f),
    _blueInk = Color(0xff2449b8),
    _rasp = Color(0xffc7305c),
    _sun = Color(0xfff8bf2f),
    _pale = Color(0xffa5bda4),
    _yellow = Color(0xfff2ae00);

enum _Page {
  start(_green, _paper),
  paper(_paper, _green),
  blue(_blueInk, Color(0xff4e70d6)),
  rose(_rasp, Color(0xffdc6a8a)),
  green(_green, Color(0xff4fa088)),
  last(_paper, _green);

  const _Page(this.color, this.dim);
  final Color color, dim;
}

extension _Camera on _Story {
  Camera makeCamera() {
    final points = examples.map((d) => d.quiet ? d.coil : d.tip(coiled: true, k: .5));
    double center(Iterable<double> v) => (v.reduce(math.min) + v.reduce(math.max)) / 2;
    final x = center(points.map((p) => p.$1)), y = center(points.map((p) => p.$2));
    // One pullback in log scale. In a short year the first stride
    // can already reach the outer turns. Frame all of them up front.
    final span = _full - _bt(19.8) + .07;
    double travel(double t) => _pow(clamp((_full - t) / span), 2.25);
    final tipOnVine = big.tip(coiled: true);
    final start = math.max(_drop - .08, run.sprout[big.i] - .26);
    final reach = (tipOnVine.$1 - 270).abs();
    // The hinge caches its first sample. Keep the framing pass independent
    // of the original sampling order of the seven teaching leaves.
    final firstWeek = Week(exampleCoil, weekEnd, load);
    var range = math.log(4.9);
    for (var i = ((_drop - .025) * 120).ceil(); i < _full * 120; i++) {
      final t = i / 120, day = math.min(days.length - 1.0, run.reach(t + .05) + .2);
      if (day < 6.3) continue;
      final q = coil.q(day);
      final p = t < _whip ? whipFrom(firstWeek, q, t) : coil.at(q);
      final radius = _dist(p, (270, 354));
      // While the week is still near the left margin, leave room for the
      // pan to the spiral's centre. Later the early peak can pull it aside.
      final across = (p.$1 - 270).abs();
      final margin = 188 + 52 * s01((t - _drop) / .09);
      final fit = math.min(240 / radius, margin / across);
      final limit = t < start ? fit : math.min(fit, math.max(1.2, 432 / (reach + across)));
      range = math.min(range, math.log(limit) / travel(t));
    }
    final lead = range / math.log(4.9);
    View followVine(double t) {
      final z = math.exp(range * travel(t));
      final weight = s01((t - start) / .38) * adaptation;
      // Even a first-week peak can reach the far side of the next turn.
      final dx = (tipOnVine.$1 - 270) * z, dy = (tipOnVine.$2 - 354) * z;
      return (
        z,
        270,
        354,
        270 + weight * (clamp(dx, -211, 211) - dx),
        354 + weight * (clamp(dy, -295, 465) - dy)
      );
    }

    const id = (1.0, 270.0, 480.0, 270.0, 480.0);
    final back = script.back, hit = script.firstBack, pay = script.pay, end = script.end;
    final origin = examples.first.coil;
    final loan =
        script.lending ? standingLoans[script.loans.indexWhere((l) => l.isBack)].at : origin;
    final c = big.stem;
    final shots = [
      Shot(6.5, 7.35, (_) => (5.4, x, y, 262, 352), bez(.6, 0, .25, 1)),
      Shot(11.86, 12.5, (_) => (5.85, x, y, 246, 352), bez(.4, 0, .4, 1)),
      Shot(_drop - .03 - .075 * (1 - lead), _drop + .13 + .22 * lead, followVine,
          bez(.07, .8, .2, 1)),
      Shot(_full + .9, _full + 1, (_) => id, bez(.3, .3, .7, .7)),
      Shot(_big, _fill + .02, (_) => (4.4, c.$1, c.$2, 432, 512), bez(.62, 0, .22, 1)),
      // With no name scene, the next caption arrives within half a beat.
      Shot(_blue + (script.named ? .34 : .015), _blue + (script.named ? 1.25 : .43), (_) => id,
          bez(.5, 0, .22, 1)),
      if (script.lending) ...[
        Shot(back, hit - .16, (_) => (4.2, loan.$1, loan.$2, 392, 446), bez(.6, 0, .25, 1)),
        Shot(hit + .42, script.rest - .2, (_) => id, bez(.6, 0, .25, 1)),
      ],
    ];
    return Camera(shots, dur: script.duration, from: (8.2, origin.$1, origin.$2, 230, 430),
        punch: (t) {
      var k = 1.0, x = 275.0, y = 356.0;
      void punch(double q, double a, [double len = .45, double px = 270, double py = 354]) {
        if (t > q && t < q + len) {
          k += a * bump(t - q, .055, len - .055);
          x = px;
          y = py;
        }
      }

      punch(_bt(16) - .02, .022, .5, 300, 420);
      punch(_drop - .01, .015, .4, 262, 352);
      punch(_shoot - .02, .014, .4, 408, 500);
      punch(_fill + .48, .03, .5, 400, 470);
      if (script.lending) punch(hit - .02, .045, .5, 392, 446);
      if (script.income) {
        punch(pay - .02, .02);
        if (script.savings) punch(script.keep - .02, .018);
      }
      punch(end - .03, .035, .6);
      return (k, x, y);
    });
  }

  void preparePages() {
    P largest(double t) {
      final q = math.min(t, _blue + .1);
      return camera.see(tip(big, q, .985, heroSize), q);
    }

    void add(_Page page, double at, int seed, P Function(double) center) {
      pages[page] = ColourPage(
          t0: at,
          dur: page == _Page.paper || page == _Page.last ? .62 : .58,
          middle: center,
          seed: seed,
          ease: page == _Page.paper
              ? bez(.25, .35, .3, 1)
              : bez(.14, page == _Page.last ? .45 : .4, .3, 1));
    }

    P returned() {
      final i = script.loans.lastIndexWhere((l) => l.isBack);
      final d = days[script.loans[i].lentOn], seat = standingLoans[i];
      final r = r3(d.len / 2 + 6.2) * 1.42 * seat.scale;
      return _offset(seat.at, math.cos(-.95) * r, math.sin(-.95) * r);
    }

    add(_Page.paper, _hit, 1, (_) => (230, 430));
    if (script.named) add(_Page.blue, _blue, 2, largest);
    if (script.lending) {
      add(_Page.rose, script.raspberry, 4, script.named ? (_) => writing!.origin : largest);
    }
    if (script.income) {
      add(
          _Page.green,
          script.green,
          7,
          script.lending
              ? (_) => returned()
              : script.named
                  ? (_) => writing!.origin
                  : largest);
    }
    add(
        _Page.last,
        reel.endInterrupted ? script.end : r3(script.end - .03),
        6,
        script.income
            ? (_) => days.first.coil
            : script.lending
                ? (_) => returned()
                : script.named
                    ? (_) => writing!.origin
                    : largest);
  }

  _Page pageAt(P p, double t) {
    var current = _Page.start;
    for (final entry in pages.entries) {
      if (t < entry.value.t0) break;
      if (entry.value.has(p, t)) current = entry.key;
    }
    return current;
  }

  double crossing(_Page page, P p) {
    final g = pages[page]!;
    for (var i = (g.t0 * 60).floor(); i <= (g.t1 * 60).ceil(); i++) {
      if (g.has(camera.see(p, i / 60), i / 60)) return i / 60;
    }
    return g.t1;
  }
}

/// Actual screen position of the leading edge, including the hand-off
/// between the first seven example days and the year's spiral.
@visibleForTesting
Iterable<({double time, double zoom, double roll, P point})> wrappedRunView(
    WrappedFilm film) sync* {
  final s = (film as _Film).story;
  for (var i = ((_drop - .025) * 120).ceil(); i <= (_full + .25) * 120; i++) {
    final t = i / 120;
    final day = math.min(s.days.length - 1.0, s.run.reach(t + .05) + .2);
    if (day < 6.3) continue;
    final q = s.coil.q(day);
    final p = t < _whip ? s.whip(q, t) : s.coil.at(q);
    final (z, _, _, roll) = s.camera.state(t);
    yield (time: t, zoom: z, roll: roll, point: s.camera.see(p, t));
  }
}
