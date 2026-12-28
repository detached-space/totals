part of 'film.dart';

extension _Score on _Story {
  void score() {
    void note(double t, List<int> notes, double level, [double pan = 0, double? alone]) {
      cues.add(WrappedCue(
          at: r3(t),
          kind: WrappedCueKind.note,
          notes: notes,
          level: level,
          pan: pan,
          alone: alone));
    }

    void tick(double t, double level, [double pan = 0]) {
      cues.add(WrappedCue(at: r3(t), kind: WrappedCueKind.tick, level: level, pan: pan));
    }

    double px(double x) => clamp((x - 270) / 270 * .45, -.4, .4);
    for (var i = 1; i < 8; i++) {
      tick(_bt(i / 8), -24 + i * .8, math.cos(i * 1.1) * .3);
    }
    note(_bt(1), [58, 65, 70], -9, -.15);
    for (var i = 0; i < 3; i++) {
      tick(_bt(1.25 + i * .25), -20 - i * 2.0, -.1 + i * .05);
    }
    note(_bt(2), [80], -14);
    var k = 0;
    for (var b = 2.25; b < 5.99; b += b < 4 ? .25 : .125) {
      if (b != 4 && b != 5) tick(_bt(b), -26 + k++ * .4, math.sin(b * 4) * .3);
    }
    note(_bt(4), [70], -13, -.2);
    note(_bt(5), [65], -11.5, -.2);
    note(_bt(6), [58, 65], -9.5, -.15);
    note(_hit, [58, 65, 70], -7.5, .05);
    final roll = rolls.skip(1).toList()..sort();
    for (final (i, q) in roll.indexed) {
      tick(q, -24 + i * .3, -.1 + i * .1);
    }
    for (final (i, (b, m, l)) in const <(double, int, double)>[
      (8, 70, -8.5),
      (11, 77, -11),
      (11.5, 72, -10),
      (14.75, 75, -11),
      (15.25, 68, -10)
    ].indexed) {
      note(_bt(b), [m], l, -.2 + i * .07);
    }
    note(_bt(16), [58, 65, 70, 82], -6, .15);
    for (final (a, z, level) in const <(double, double, double)>[
      (7.625, 8, -17),
      (15.375, 16, -17),
      (43.5, 44, -15.5)
    ]) {
      for (var b = a; b < z; b += .125) {
        tick(_bt(b), level);
      }
    }
    for (final b in [20.25, 20.5, 20.75, 21.25, 21.75, 22.25, 22.75, 23.25, 23.75]) {
      tick(_bt(b), -19, math.sin(b * 3) * .3);
    }
    note(_bt(21), [63, 70, 75], -10, -.1);
    note(_bt(21.5), [72], -12, -.2);
    note(_bt(run.accent), [58, 65, 70], -8, -.25);
    for (final (i, n) in [70, 72, 75, 77].indexed) {
      note(_bt(22.5 + .5 * i), [n], -11.5, -.2 + i * .13);
    }
    k = 0;
    for (var b = 24.25; b < 26.99; b += b < 26 ? .25 : .125) {
      tick(_bt(b), -18 + math.min(4, k++ * .3), math.sin(k * .9) * .3);
    }
    note(_full, [63, 70, 75], -8.5);
    tick(_bt(30), -20, -.2);
    final heights = field.stems.map((m) => m.month == top ? m.h * low : m.h).toList();
    final order = heights.toList()..sort();
    for (final (i, h) in heights.indexed) {
      final q = landing(i), j = (order.indexOf(h) * 11 / math.max(1, order.length - 1)).round();
      note(
          q,
          [
            const [68, 70, 70, 72, 72, 75, 75, 77, 77, 77, 80, 84][j]
          ],
          -11.5,
          px(field.stems[i].x),
          q > 21.45 && q < 22.45 ? -14 : null);
    }
    for (final (i, n) in [77, 80, 82].indexed) {
      note(_bt(36.125 + i * .125), [n], -13 + i * .6, .12);
    }
    note(_bt(36.5), [70, 77, 82], -8, .12);
    if (script.activeMonths >= 3) {
      for (var i = 0; i < highlights.length; i++) {
        note(_bt(38 + .5 * i) + .3, [i == 0 ? 77 : 84], -13, .2);
      }
    }
    note(_bt(44), [46, 58, 70, 82], -6, .1);
    final w = writing;
    if (w != null) {
      for (final (i, b)
          in [50, 50.25, 50.5, 50.75, 51, 51.25, 51.5, 51.625, 51.75, 51.875].indexed) {
        note(
            _bt(b),
            [
              const [70, 75, 77, 70, 77, 80, 75, 82, 77, 84][i]
            ],
            -13 + i * .25,
            -.35 + i * .06);
      }
      note(_bt(52), [70, 77, 82], -8);
      for (final (i, b) in [53.625, 54, 54.375, 54.75, 55, 55.25, 55.625, 55.75].indexed) {
        final t = _bt(b);
        final trip = w.trips.reduce((a, c) => (a.$2 - t).abs() < (c.$2 - t).abs() ? a : c);
        note(
            t,
            [
              const [77, 70, 75, 84, 68, 82][i % 6]
            ],
            -13,
            px(w.leaves[w.trips.indexOf(trip)].p.$1));
      }
      note(w.trips.map((e) => e.$2).reduce(math.max), [70, 77], -10, .2);
      for (final (i, x) in [-.3, -.05, .12, .3].indexed) {
        tick(_bt(57 + i * .5), -21, x);
      }
    }
    final sizes = script.loans.map((l) => l.birr).toList()..sort();
    for (final l in loans) {
      final rank = (sizes.indexOf(l.loan.birr) * 8 / (sizes.length - 1)).round();
      final n = const [84, 82, 80, 77, 75, 72, 70, 68, 65][rank],
          pan = px(field.stems[l.day.month].x);
      note(l.lent, [n], -10.5, pan, n < 72 ? -10 + (72 - n) * .5 : null);
      if (l.loan.isBack) {
        note(l.back, l.first ? [60, 72, 84] : [n > 82 ? n + 5 : n + 12], l.first ? -6 : -10.5,
            l.first ? .15 : pan);
      }
    }
    if (script.income) {
      for (var i = 0; i < 8; i++) {
        tick(script.green + _beat * (1 + i / 8), -23 + i * .45, -.3 + i * .08);
      }
      for (final f in flowers) {
        final j = (f.k * 11 / math.max(1, flowers.length - 1)).round();
        note(
            script.payAt(f.k),
            [
              const [65, 68, 70, 72, 75, 77, 80, 82, 84, 87, 89, 92][j]
            ],
            -11.5,
            math.sin(f.k * 1.7) * .3);
      }
      if (script.savings) {
        for (var i = 6; i > 0; i--) {
          tick(script.keep - i * _beat / 8, -17);
        }
        note(script.keep, [65, 72, 77], -7);
        cues.add(WrappedCue(at: script.keep, kind: WrappedCueKind.smile, level: -11));
        tick(script.keep + _beat, -19, -.2);
        tick(script.keep + 2 * _beat, -19, .2);
      }
    }
    for (final (i, key) in script.keys.indexed) {
      if (key != _Key.quiet) {
        note(
            script.pressAt(key),
            [
              const [70, 75, 77, 82][key.index]
            ],
            -9.5,
            -.35 + i * .2);
      }
    }
    cues.sort((a, b) => a.at.compareTo(b.at));
    pulses.addAll([
      _bt(1),
      _hit,
      _bt(16),
      _drop,
      _full,
      _bt(36.5),
      _bt(44),
      if (script.named) _bt(52),
      if (script.lending) script.firstBack,
      if (script.savings) script.keep,
      script.end
    ]);
  }
}
