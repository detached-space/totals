part of 'film.dart';

typedef _Push = (double, double, double, double);
typedef _Move = (P, double, double, double);
const _example = <double>[650, 240, 700, 0, 480, 900, 4800];
final _weekTimes = [
  _bt(8) - .32,
  _bt(11) - .16,
  _bt(11.5) - .16,
  _bt(12.5),
  _bt(14.75) - .16,
  _bt(15.25) - .16,
  _bt(16) - .46
];
double _dist(P a, P b) => hypot(a.$1 - b.$1, a.$2 - b.$2);
P _offset(P p, double x, double y) => (p.$1 + x, p.$2 + y);
P _lerp(P a, P b, double k) => (mix(a.$1, b.$1, k), mix(a.$2, b.$2, k));
double _pow(num a, num b) => math.pow(a, b).toDouble();

class _Story {
  _Story(this.year)
      : script = _Script(year),
        coil = Coil(count: year.days.length) {
    layout();
    run = _Run(this);
    if (script.named) writing = _Writing(this);
    buildMonths();
    standingLoans = _seats(this, false);
    woundLoans = _seats(this, true);
    camera = makeCamera();
    preparePages();
    marks[big.i] = _Leaf(this, big);
    for (final d in days) {
      if (!d.quiet && d != big) marks[d.i] = _Leaf(this, d);
      // The first mark in each month samples the shared stem on film frames.
      if (d.i == year.months[d.month].from) {
        final m = months[d.month];
        for (var j = (m.out * 60).floor(); j <= m.homeEnd * 60; j++) {
          m.pose(j / 60);
        }
      }
      if (d.i == year.months[d.month].to) months[d.month].release();
      if (d.i == 0) {
        for (var j = (_hit * 60).floor(); j <= _whip * 60; j++) {
          week.turn(j / 60, weekEnd);
        }
      }
    }
    protectSprouts();
    if (adaptation > 0 && run.sprout[big.i] < _full - .4) {
      camera.protect(_drop, _full + .1, (t) {
        if (t < run.sprout[big.i] || big.i < 7 && t < _drop + .2) return null;
        final mark = marks[big.i]!.pose(t);
        return tip(big, t, 1, mark.$4);
      });
    }
    for (final d in examples) {
      if (!d.quiet) teaching[d.i] = _Leaf(this, d, example: true);
    }
    for (final (i, l) in script.loans.indexed) {
      loans.add(_Ring(this, i, l));
    }
    if (script.income) placeFlowers();
    counters = _Counters(this);
    score();
    if (reel.extended) {
      preparePassages();
      extendScore();
    }
  }
  final WrappedYear year;
  final _Script script;
  late final reel = _Reel(script);
  final sheets = <_Cut, ColourPage>{};
  late final large = _CloseUp(this, false), small = _CloseUp(this, true);
  late final standing = _Order()
    ..blades.addAll([
      for (final d in days)
        if (!d.quiet)
          _Blade(d.i, d.stem, d.rotStem, d.len * d.stemSize, d.width * d.stemSize, d.bend, _pale)
    ]);
  late final collage = _Collage(this);
  late final scroll = _Scroll(this);
  late final payFlower = _PayFlower(flowers.last);
  late final roots = _Roots(year.accounts);
  late final meadow = _Meadow(year.bills);
  late final clockFlower = _ClockFlower(this);
  late final handLeaves = _Order()
    ..blades.addAll([
      for (final (j, i) in script.paid.indexed)
        _Blade(i, writing!.leaves[j].p, writing!.leaves[j].q + math.pi / 2, writing!.leaves[j].len,
            writing!.leaves[j].len * .42 + 1, days[i].bend, _paper)
    ]);
  late final signatures = _signatures(year.people);
  late final _Order? beforeName = () {
    final c = reel.cuts.where((c) => c.scene == WrappedScene.person).firstOrNull;
    return c == null || c.before == null ? null : orderBefore(c);
  }();
  late final _Counters counters;
  final opening = _Opening();
  late final quietPops = [
    for (var j = 0; j < year.quietDays; j++)
      r3(_quiet - .05 + .836 * (1 - _pow(1 - j / math.max(1, year.quietDays - 1), 1.35)))
  ];
  final Coil coil;
  final exampleCoil = Coil();
  late final Field field;
  late final double adaptation;
  late final Day big;
  late final _Run run;
  late final Camera camera;
  late final Week week = Week(exampleCoil, weekEnd, load);
  late final double weekEnd = exampleCoil.q(6) + .0003;
  late final List<double> rolls = List.generate(7, (i) {
    if (i == 0) return r3(((_hit * 60).floor() + 1) / 60);
    var t = _hit + .03;
    while (t < _hit + .7 && beadPoint(i, t) <= examples.first.onCoil) {
      t += 1 / 240;
    }
    return r3(t);
  });
  final days = <Day>[], examples = <Day>[], highlights = <Day>[];
  final quietIndex = <int, int>{}, loanIndex = <int, int>{}, nameIndex = <int, int>{};
  final months = <Month>[], pushes = <List<_Push>>[];
  final marks = <int, _Leaf>{}, teaching = <int, _Leaf>{};
  final hold = <int, double>{};
  final pages = <_Page, ColourPage>{};
  late final quietEdges = {
    for (final d in days)
      if (d.quiet) d.i: crossing(_Page.last, d.coil)
  };
  final loans = <_Ring>[], flowers = <_Flower>[];
  late final List<_Seat> standingLoans, woundLoans;
  final cues = <WrappedCue>[], pulses = <double>[];
  _Writing? writing;
  // A low or far-right camera target can bring a stem across the
  // caption. Give that move time to clear the words.
  double get captionDelay => big.onStem < .28 || big.onStem > .78 ? .46 : 0;
  late final bool busyZoom = () {
    final first = script.loans.indexWhere((l) => l.isBack);
    final loan = standingLoans[first].at;
    return loan.$1 > 85 ||
        loan.$2 < 438 ||
        script.loans.length > 10 ||
        script.loans[first].lentOn >= year.months.first.to ~/ 2 ||
        year.loansBack != script.loans.length;
  }();
  double get heroSize => math.max(1, 74 / big.len);
  int get top => script.tall;
  int get focus => big.month;
  double get homeEnd => ((months.last.homeEnd + .02) * 60).ceil() / 60;
  double get riseEnd => _shoot + 2.1;
  double get low => 276.18 / 455;
  void layout() {
    final values = [
      for (final d in year.days)
        if ((d.spent ?? 0) > 0) d.spent!
    ]..sort();
    final lengths = <double, double>{};
    for (var i = 0; i < values.length;) {
      var j = i + 1;
      while (j < values.length && values[j] == values[i]) {
        j++;
      }
      final q = (i + j - 1) / 2 / math.max(1, values.length - 1) * (_ranks.length - 1);
      final a = math.min(_ranks.length - 2, q.floor());
      final len = mix(_ranks[a], _ranks[a + 1], q - a);
      lengths[values[i]] = math.max(len, lengths.isEmpty ? 0.0 : lengths.values.last + .00001);
      i = j;
    }
    for (final (i, d) in year.days.indexed) {
      final spent = d.spent ?? 0;
      final day = Day(i, d.date.month - year.days.first.date.month, d.date.day, spent,
          quiet: spent == 0, big: i == year.biggestDay)
        ..len = lengths[spent] ?? 0;
      if (day.big) big = day;
      if (d.spent == 0) quietIndex[i] = quietIndex.length;
      days.add(day);
    }
    for (final (k, l) in script.loans.indexed) {
      loanIndex[l.lentOn] = k;
    }
    for (final (k, i) in script.paid.indexed) {
      nameIndex[i] = k;
    }
    final max = year.months[top].spent;
    final weights = year.months.map((m) => m.spent / max).toList();
    // Keep the approved proportions at their calibration point. Ease towards
    // square roots as the distribution changes, protecting even empty stems.
    var deviation = weights.length == 12 ? 0.0 : 1.0;
    if (weights.length == 12) {
      for (final (i, w) in weights.indexed) {
        deviation = math.max(deviation, (w - _heights[i]).abs());
      }
    }
    adaptation = deviation < 1e-8 ? 0 : s01(deviation * 20);
    // A positive intercept keeps empty months visible without flattening
    // different totals into a tie, even beside a very large payment.
    final heights = [for (final w in weights) mix(w, math.sqrt(.2025 + .7975 * w), adaptation)];
    field = Field(days, heights);
    place(days, coil, field);
    spaceLeaves();
    for (final (i, v) in _example.indexed) {
      examples.add(Day(i, 0, i + 1, v, quiet: v == 0)..len = leafLength(v));
    }
    place(examples, exampleCoil, Field(examples, [1]));
    final ranked = days.where((d) => d.month == top && !d.quiet).toList()
      ..sort((a, b) => b.spent.compareTo(a.spent));
    highlights.addAll(ranked.take(2).toList()..sort((a, b) => a.i.compareTo(b.i)));
  }

  /// A month on every quarter of a beat. A short year has time for a half, or a whole one.
  double landing(int m) {
    final n = field.stems.length;
    final (first, step) = switch (n) {
      < 3 => (1.0, 1.0),
      3 => (.0, 1.0),
      < 6 => (.5, .5),
      6 => (.0, .5),
      _ => (.0, .25)
    };
    return r3(_un + (first + m * step) * _beat);
  }

  double unwind(int m) => r3(_rolls + m * .02);

  /// Where a month waits, rolled up, until it is its turn: an arch over the ground, every
  /// other one a little higher, so that they have room.
  P waits(int m) {
    final x = field.stems[m].x, u = (x - 270) / 216;
    return (x, 318 + 46 * u * u + (m.isEven ? 23 : -23));
  }

  double home(int m) => r3(script.wrap + m * .05);
  double tall(double t) => t >= riseEnd
      ? 1
      : t < _shoot - .02
          ? low - .08 * math.sin(math.pi / 2 * clamp((t - _shoot + .32) / .26))
          : low - .08 + (1 - low + .08) * step(t - _shoot + .02, 1.32, .6);
  late final freshLoans = reel.cuts
      .any((c) => c.scene == WrappedScene.loans && c.before != null && c.before!.source == null);
  double duck(int m, double t) {
    if (freshLoans && t >= script.raspberry) return 1;
    if (!script.named) return 1;
    final a = _gather + .02 + (m - months.length ~/ 2).abs() * .03,
        z = script.raspberry + .02 + (m - focus).abs() * .028;
    if (t < a) return 1 + .035 * bump(t - a + .17, .11, .06);
    final d =
        (1 - .72 * step(t - a, .95, .7)) * (.01 + .99 * (1 - s01((t - writing!.gone[m]) / .55)));
    return t < z ? d : mix(d, 1, step(t - z, 1.15, m == top ? .66 : .56));
  }

  double pale(int m, double u) => r3(_shoot - .25 + .02 * (m - top).abs() + .12 * (1 - u));
  double slide(int m, double t) {
    if (m == focus || t > _blue + 1.7 || t < _big) return 0;
    final n = (m - focus).abs() - 1;
    final off = m < focus ? -96.0 : math.min(120.0, 64 + n * 8.0);
    if (!script.named && t >= _blue) return off * (1 - s01((t - _blue) / .38));
    final z = _blue + .38 + n * .015;
    return t < z
        ? off * bez(.55, 0, .3, 1)((t - _big - .03 - n * .02) / .62)
        : t > z + 1.1
            ? 0
            : off * (1 - spring(t - z, .05, .66)) * clamp((z + 1.1 - t) / .2);
  }

  void buildMonths() {
    final from = script.lending ? days[script.loans.last.lentOn].month : focus;
    for (var m = 0; m < field.stems.length; m++) {
      final n = (m - top).abs();
      pushes.add([
        (_bt(40) - .12 + m * .045, m == top ? 1 : 5, .72, 1.7),
        if (m != focus)
          (_blue + .4 + ((m - focus).abs() - 1) * .015, m < focus ? -9 : 9, 1.05, 1.35),
        (script.green + .02 + (m - from).abs() * .012, m < from ? -8 : 8, 1.2, .95),
      ]);
      months.add(Month(m, days, coil, field.stems[m],
          out: unwind(m),
          lands: landing(m),
          home: home(m),
          waits: waits(m),
          height: (q) => (m == top ? tall(q) : 1) * duck(m, q),
          tilt: (q) => n < 1 || n > 3
              ? 0
              : kick(q - _shoot - [0, .03, .08, .13][n], [0, 4.4, 2, .8][n] * (m - top).sign * deg,
                  .42, .1, 1.1),
          bow: (q) => bend(m, q)));
    }
    for (final (k, l) in script.loans.indexed) {
      final p = pushes[days[l.lentOn].month];
      p.add((script.lentAt(k) - .02, -4, 1.4, 2));
      if (l.isBack) {
        final h = script.beadAt(k);
        p.add((h + .01, k == 0 ? 3.4 : 2.6, 1.25, 2));
        if (k > 0) pushes[days[l.backOn!].month].add((h - .48, -1.6, 1.4, .9));
      }
    }
    for (final (j, i) in script.paid.indexed) {
      if (j.isEven) {
        pushes[days[i].month].add((writing!.trips[j].$1, j % 4 == 0 ? 2.2 : -2.2, 1.3, 2));
      }
    }
  }

  Fn? bend(int m, double t) {
    var g = 0.0;
    if (t > landing(m) + .2 && t < script.wrap + .5) {
      for (final (q, a, f, d) in pushes[m]) {
        if (t > q && t < q + d) g += ring(t - q, a * deg, f, .24) * math.min(1, (q + d - t) / .4);
      }
    }
    if (m == focus && t > _big + .4 && t < _blue + .9) {
      final b = deg *
          (4.6 *
                  (ring(t - (_fill - .53), -.6, .8, .42) * clamp((_fill + 1 - t) / .4) -
                      .7 * step(t - (_fill + .2), .85, .5) * (1 - s01((t - (_blue + .05)) / .5))) -
              1.6 * kick(t - (_blue - .09), 1, .3, .1, .5) +
              ring(t - _bt(46), 1.5, .8, .3) * clamp((_blue - .1 - t) / .3));
      final u = big.onStem;
      return (v) =>
          g * Month.flex(v) + b * (v < u ? _pow(v / u, 1.6) : 1 - .55 * math.min(1, (v - u) / .35));
    }
    if (m == top && t > _shoot + .2 && t < riseEnd) {
      g += ring(t - _shoot - .2, 3.4 * deg, .95, .2) * clamp((riseEnd - t) / .5);
    }
    return g == 0 ? null : (v) => g * Month.flex(v);
  }

  double load(double t) {
    if (t < _hit || t >= _whip) return 0;
    var a = 0.0;
    for (final (i, x) in const [2.6, -1.4, 2.0, 0.0, -1.8, 2.2].indexed) {
      a += ring(t - _weekTimes[i] - .05, x, 1.5, .22);
    }
    a += 9.5 * step(t - _bt(16) + .3, 1, .42);
    a = mix(a, -15, s01((t - 11.9) / .62));
    final u = t - _drop + .03;
    return u <= 0 ? a : a * (1 - step(u, 4.4, .3)) * clamp((_whip - t) / .16);
  }

  double beadPoint(int i, double t) =>
      exampleCoil.q(0) +
      (i == 0 ? 0 : math.max(0.0, (6 * (spring(t - _hit - .03, .035, .44) - 1) + i) / 367));
  P whip(double q, double t) => whipFrom(week, q, t);
  P whipFrom(Week base, double q, double t) {
    final at = base.at(t);
    if (q <= weekEnd) return at(q);
    final b = at(weekEnd), c = coil.at(weekEnd), p = coil.at(q), a = base.turn(t, weekEnd);
    final x = p.$1 - c.$1, y = p.$2 - c.$2;
    return _offset(b, x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a));
  }

  P foot(Day d, double t) {
    if (t < _whip && run.sprout[d.i] < _whip) return whip(d.onCoil, t);
    final m = months[d.month], p = m.pose(t);
    if (p.k == 0 && (t <= m.out || t >= m.homeEnd)) return d.coil;
    return p.at(m.where(d, p.k));
  }

  double lead(Day d, double t) {
    if (t < _whip && run.sprout[d.i] < _whip) return d.rotCoil + week.turn(t, d.onCoil);
    final m = months[d.month], p = m.pose(t);
    if (p.k == 0 && (t <= m.out || t >= m.homeEnd)) return d.rotCoil;
    return p.angle(m.where(d, p.k)) + math.pi / 2 + mix(d.relCoil, d.relStem, p.k);
  }

  P tip(Day d, double t, double k, [double scale = 1]) {
    final a = lead(d, t) + (marks[d.i]?.hinge.at(t) ?? 0),
        x = d.bend * d.len * k * k * scale,
        y = -d.len * k * scale;
    return _offset(
        foot(d, t), x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a));
  }
}

class _Run {
  _Run(_Story s) {
    final end = s.days.length - 1;
    final first = math.max(7, s.year.months.first.to);
    final stops = [
      for (final m in s.year.months)
        if (m.to > first) m
    ];
    strides.add((20.06, 21, 6, first, .3));
    final split = s.big.i > first;
    final unit = 6 / (stops.length + (split ? 1 : 0));
    var a = 21.0, x = first;
    for (final (i, m) in stops.indexed) {
      final y = m.to;
      if (x < s.big.i && s.big.i <= y) {
        accent = a + unit;
        strides.add((a, a + .56 * unit, x, s.big.i, .12));
        strides.add((a + 1.24 * unit, a + 2 * unit, s.big.i, y, .24));
        a += 2 * unit;
      } else {
        strides.add(
            (a, a + unit, x, y, const [.18, .16, .24, .22, .2, .17, .14, .11, .08, .05, .03][i]));
        a += unit;
      }
      x = y;
    }
    var t = _drop;
    for (var i = 0; i <= end; i++) {
      if (i > 6) {
        while (reach(t) < i - 1e-6 && t < _full + .02) {
          t += 1 / 960;
        }
      }
      sprout.add(i < 7
          ? r3(_weekTimes[i])
          : r3(t - .045 + (s.adaptation == 0 && i > s.big.i && i < s.big.i + 6 ? .1 : 0)));
    }
    final peak = s.big.tip(coiled: true, k: .5);
    for (final d in s.days) {
      final r = _dist(d.coil, (270, 354)), h = _dist(d.coil, peak);
      final at = r3(_drop - .045 + .27 * _pow(clamp((r - 36) / 190), .8));
      final q = _bt(accent) - .05 + h / 900;
      final jump =
          d.i < s.big.i + 7 ? 0.0 : math.max(.3, 1 - h / 300) * clamp((sprout[d.i] - q - .06) / .2);
      arrivals.add((at, q, r, jump));
    }
    for (var i = 23; i <= 26; i++) {
      final q = _bt(i) - .035;
      knocks.add((q, reach(q + .05)));
    }
  }
  final strides = <(double, double, int, int, double)>[];
  // Birth, shock from the largest leaf, radius, jump of the waiting dot.
  final arrivals = <(double, double, double, double)>[];
  final sprout = <double>[], knocks = <P>[];
  double accent = 21;
  double reach(double t) {
    var v = 6.0;
    for (final (a, b, x, y, h) in strides) {
      final u = (t / _beat - a) / (b - a);
      if (u <= 0) break;
      final z = math.min(1.0, u / (1 - h));
      v = u >= 1
          ? y.toDouble()
          : mix(
              x.toDouble(), y.toDouble(), .9 * (1 - _pow(1 - z, mix(1.35, 2.4, h / .3))) + .1 * z);
    }
    return v;
  }
}
