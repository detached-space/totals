part of 'film.dart';

class _Writing {
  _Writing(this.s) : vine = _name(s.script.name) {
    final ids = s.script.paid;
    if (hand) {
      pen.addAll(
          [(33.3, 33.705), (33.77, 34.004), (34.047, 34.217), (34.281, 34.793), (34.836, 35.263)]);
    } else {
      for (final (i, stroke) in vine.strokes.indexed) {
        final t = 33.3 + 1.963 * vine.from[i] / vine.total;
        pen.add((t, t + 1.963 * stroke.length / vine.total));
      }
    }
    final lengths = [for (final i in ids) s.days[i].len];
    leaves = hand
        ? nameLeaves(vine, [
            for (final l in lengths)
              math.min(l * 1.72, clamp(vine.total / ids.length * .85, 10, 42))
          ])
        : _outside(vine, s.script.name, [for (final i in ids) s.days[i]]);
    gone = List.filled(s.year.months.length, 0);
    for (final (j, i) in ids.indexed) {
      final day = s.days[i];
      var b = leaves[j];
      if (hand && ((b.p.$1 < 65 && b.p.$2 > 468) || b.p.$1 > 482)) {
        final q = b.q - 2 * b.side * b.t * deg;
        leaves[j] = b = NameLeaf(b.p, (math.cos(q), math.sin(q)), b.len, -b.side, b.t, q, b.l);
      }
      final land = r3(math.max(wrote(b.l) + .06, 33.72 + j * .004));
      final go = r3(
          math.max(_gather + j * .004, land - clamp(.48 + _dist(day.stem, b.p) / 640, .55, .95)));
      trips.add((go, land));
      gone[day.month] = math.max(gone[day.month], go + .12);
      hits[group(vine.on(b.l))].add((land, .7 + day.len * .06, 2.5));
    }
    for (var m = 0; m < gone.length; m++) {
      if (gone[m] == 0) gone[m] = _gather + .12;
      // A month with no departing leaf can otherwise vanish before
      // the first frame of its own downward motion.
      gone[m] = math.max(gone[m], _gather + .02 + (m - gone.length ~/ 2).abs() * .03);
      sunk.add(r3(math.max(gone[m] + .52, m == 0 ? 0.0 : sunk.last + .03)));
    }
    hits[0].add((_bt(57) - .03, 8.5, 1.9));
    hits[1].addAll([(_bt(57.5) - .03, 7.5, 1.9), (_bt(58) - .03, 7.5, 1.9)]);
    hits[2].add((_bt(58.5) - .03, 8.5, 1.9));
  }
  final _Story s;
  final NameVine vine;
  late final List<NameLeaf> leaves;
  late final List<double> gone;
  final sunk = <double>[], trips = <P>[], pen = <P>[];
  final hits = List.generate(3, (_) => <(double, double, double)>[]);
  final ease = bez(.38, .05, .42, 1);
  bool get hand => s.script.name == 'Hana';
  late final int anchor = leaves
      .indexOf(leaves.reduce((a, b) => _dist(a.p, (52, 480)) < _dist(b.p, (52, 480)) ? a : b));
  P get origin {
    final b = leaves[anchor];
    if (hand && _dist(b.p, (57, 478)) < 1) return (50.7, 505);
    final bend = hand ? 0 : s.days[s.script.paid[anchor]].bend;
    return _offset(b.p, (b.u.$1 - bend * b.u.$2) * b.len, (b.u.$2 + bend * b.u.$1) * b.len);
  }

  int group(int i) => hand ? (i < 3 ? 0 : i - 2) : vine.letters[i] * 3 ~/ s.script.name.length;
  double letter(double l) {
    if (!hand) return _bt(57 + .5 * (l / vine.total * 4).floor());
    final i = vine.on(l);
    return _bt(i < 3
        ? 57
        : i == 4
            ? 58.5
            : (l - vine.from[3]) / (vine.from[4] - vine.from[3]) < .5
                ? 57.5
                : 58);
  }

  double give(int n, double t) {
    var v = 0.0;
    for (final (q, a, f) in hits[n]) {
      if (t > q && t < q + .9) v += ring(t - q, a, f, .3) * math.min(1, (q + .9 - t) / .25);
    }
    return v;
  }

  double wrote(double l) {
    final i = vine.on(l), u = (l - vine.from[i]) / (vine.from[i + 1] - vine.from[i]);
    var a = 0.0, b = 1.0;
    for (var k = 0; k < 26; k++) {
      final m = (a + b) / 2;
      if (ease(m) < u) {
        a = m;
      } else {
        b = m;
      }
    }
    return mix(pen[i].$1, pen[i].$2, a);
  }

  double lit(int j) =>
      r3(_lit - .06 + 1.27 * (1 - _pow(1 - j / math.max(1, leaves.length - 1), 1.5)));
}

class _Trip {
  _Trip(_Leaf leaf, int j) : writing = leaf.s.writing! {
    final s = leaf.s, d = leaf.d, b = writing.leaves[j], l = d.len;
    final (go, land) = writing.trips[j];
    lit = writing.lit(j);
    scale = b.len / l;
    double turn(double t) =>
        (leaf.lead(t) + leaf.hinge.at(t)) / deg - d.relStem.sign * 13 * spring(t - lit, .25, .12);
    // Keep the pen's landing and spring. Only its starting leaf changes.
    final earlier = s.beforeName?.byDay[d.i]?.first;
    out = Flight(
        foot: earlier == null ? leaf.foot : null,
        turn: earlier == null ? turn : null,
        from: earlier?.p ?? leaf.foot(go),
        to: b.p,
        qa: earlier == null ? turn(go) : earlier.angle / deg,
        qb: (b.q + math.pi / 2) / deg,
        sa: earlier == null ? 1.25 * d.stemSize : earlier.length / l,
        sb: scale,
        go: go,
        land: land,
        len: l,
        high: d.stem.$1 > 470 && b.p.$1 > 460 && b.p.$2 > 450 ? .55 : 1,
        kickBy: 22);
    final next = s.script.lending
        ? _Page.rose
        : s.script.income
            ? _Page.green
            : _Page.last;
    hit = math.max(s.crossing(next, b.p),
        s.crossing(next, _offset(b.p, b.u.$1 * b.len * .8, b.u.$2 * b.len * .8)));
    final g = r3(math.max(s.script.raspberry + .05, hit - .02)), z = r3(g + .62);
    back = Flight(
        from: b.p,
        to: leaf.foot(z + .6),
        qa: out.endTurn,
        qb: leaf.lead(z + 1.4) / deg,
        sa: scale,
        sb: d.stemSize,
        go: g,
        land: z,
        len: l,
        prep: .06,
        kickBy: 18,
        after: .6);
    beat = writing.letter(b.l) + ((j * 7) % 5) * .006;
    gust = _bt(59) + ((j * 5) % 9) * .012;
    side = b.side;
    group = writing.group(writing.vine.on(b.l));
    turns = 360 * jsRound((back.endTurn - leaf.lead(end) / deg) / 360);
    final e = d.tip(coiled: false, k: .6);
    for (final (k, loan) in s.script.loans.indexed) {
      final a = s.days[loan.lentOn];
      if (a != d && _dist(e, a.tip(coiled: false, k: .5)) < a.len * .62 + 2) {
        clearAt = math.max(s.script.lentAt(k) - .14, end + .02);
        break;
      }
    }
  }
  final _Writing writing;
  late final Flight out, back;
  late final double hit, lit, beat, gust, side, turns, scale;
  late final int group;
  double clearAt = double.infinity;
  double get start => out.go - out.prep;
  double get end => back.end;
  _Move pose(double t) {
    final flick = -side *
        (writing.hand ? 1 : .4) *
        (22 * kick(t - beat + .03, 1, .42, .075, .44) + 20 * kick(t - gust + .03, 1, .42, .08, .6));
    final home = t >= back.go - back.prep;
    final (p, a, k) = t < out.end
        ? out.pose(t)
        : home
            ? back.pose(t)
            : (out.to, out.endTurn + flick, scale * (1 + .26 * bump(t - beat + .03, .06, .24)));
    final dy =
        t > out.land - .2 && !home ? writing.give(group, t) * s01((t - out.land + .2) / .2) : 0.0;
    return (_offset(p, 0, dy), a, k, k);
  }
}
