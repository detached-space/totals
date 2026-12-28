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
    final stops = <P>[
      for (final (i, s) in const [
        4.9,
        3.75,
        3.05,
        2.55,
        2.18,
        1.9,
        1.66,
        1.46,
        1.31,
        1.22,
        1.155,
        1.105,
        1.065,
        1.03,
        1.0,
        1.0
      ].indexed)
        (
          _bt(i == 0
                  ? 19.8
                  : i == 1
                      ? 20.35
                      : i == 15
                          ? 30
                          : 20 + i / 2) -
              .07,
          math.log(s)
        )
    ];
    final zoom = follow((t) {
      var i = 1;
      while (i < stops.length - 1 && t > stops[i].$1) {
        i++;
      }
      final a = stops[i - 1], b = stops[i];
      return mix(a.$2, b.$2, clamp((t - a.$1) / (b.$1 - a.$1)));
    }, _drop - .4, _full + 1.1, 4, 1);
    final tipOnVine = big.tip(coiled: true);
    View followVine(double t) {
      final z = math.exp(zoom(clamp(t, _drop - .4, _full + 1)));
      final start = math.max(_drop - .08, run.sprout[big.i] - .26);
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
    final accent = _bt(run.accent);
    final loan =
        script.lending ? standingLoans[script.loans.indexWhere((l) => l.isBack)].at : origin;
    final tocks = <P>[
      (_bt(23), -2),
      (_bt(24), -1.8),
      (_bt(25), -1.6),
      (_bt(26), -1.6),
      (_bt(30), 1.7),
      if (script.income) ...[(r3(script.keep + _beat), 1.6), (r3(script.keep + 2 * _beat), -1.6)]
    ];
    final c = big.stem;
    final shots = [
      Shot(6.5, 7.35, (_) => (5.4, x, y, 262, 352), bez(.6, 0, .25, 1)),
      Shot(11.86, 12.5, (_) => (5.85, x, y, 246, 352), bez(.4, 0, .4, 1)),
      Shot(_drop - .03, _drop + .64, followVine, bez(.1, .62, .25, 1)),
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
    return Camera(shots, dur: script.duration, from: (
      8.2,
      origin.$1,
      origin.$2,
      230,
      430
    ), rolls: [
      Roll(
          _drop - .02,
          _full + 2,
          (t) =>
              ring(t - _full, 6.4, 1.1, .42) * clamp((_full + 2 - t) / .4) +
              ring(t - accent + .05, -6.4, .92, .27) * clamp((_bt(run.accent + 2.2) - t) / .5),
          270,
          354),
      if (script.income)
        Roll(pay, pay + 1.7,
            (t) => ring(t - pay - .02, 4.6, 1.15, .4) * clamp((pay + 1.7 - t) / .4), 270, 354),
      Roll(
          reel.endInterrupted ? end : end - .34,
          end + 1.8,
          (t) => t < end - .02
              ? 3.2 * s01((t - end + .33) / .26)
              : 3.2 * (1 - step(t - end + .02, 1.05, .42)) * clamp((end + 1.8 - t) / .4),
          270,
          354),
      for (final (q, a) in tocks)
        Roll(q - .02, q + .55, (t) => kick(t - q + .02, a, .3, .09, .55), 270, 354),
    ], punch: (t) {
      var k = 1.0, x = 275.0, y = 356.0;
      void punch(double q, double a, [double len = .45, double px = 270, double py = 354]) {
        if (t > q && t < q + len) {
          k += a * bump(t - q, .055, len - .055);
          x = px;
          y = py;
        }
      }

      punch(_bt(16) - .02, .022, .5, 300, 420);
      punch(accent - .02, .022, .36, 76, 250);
      punch(_drop - .01, .03, .4, 262, 352);
      punch(_full - .02, .028);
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
