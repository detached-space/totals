part of 'film.dart';

// Sample the actual pen by arc length. A ray into the bowl of an a, b or
// g meets the same letter even if there is room for a whole leaf inside.
typedef _PenPoint = ({P p, int stroke, double arc});
typedef _Bud = ({NameLeaf axis, int stroke, double end});

List<_Bud> _buds(NameVine vine, String name, double unit, bool dense) {
  final points = <_PenPoint>[];
  for (final (i, stroke) in vine.strokes.indexed) {
    final n = (stroke.length / (3 * unit)).ceil();
    for (var j = 0; j <= n; j++) {
      final l = clamp(stroke.length * j / n, .001, stroke.length - .001);
      points.add((p: stroke.at(l), stroke: i, arc: vine.from[i] + l));
    }
  }
  final buds = <_Bud>[];
  final near = <P>[];
  for (final point in points) {
    final (:p, :stroke, :arc) = point;
    if (vine.strokes[stroke].length < 24 * unit) continue;
    final a = vine.angle(arc), co = math.cos(a), si = math.sin(a);
    final first = arc - vine.from[stroke];
    final end = math.min(first, vine.from[stroke + 1] - arc) / unit;
    final hasBowl = 'ABCDGOPQRabcdefghmnopqrs'.contains(name[vine.letters[stroke]]);
    var left = true, right = true;
    near.clear();
    for (final other in points) {
      if (other.stroke == stroke && (other.arc - arc).abs() < 12 * unit) continue;
      final x = (other.p.$1 - p.$1) / unit, y = (other.p.$2 - p.$2) / unit;
      if (hasBowl && vine.letters[other.stroke] == vine.letters[stroke]) {
        final across = x * si - y * co, along = (x * co + y * si).abs();
        if (along < 2 + across.abs() * .48) {
          if (across > 4) left = false;
          if (across < -4) right = false;
        }
      }
      if (x.abs() < 46 && y.abs() < 46) near.add((x, y));
    }
    if (near.any((p) => p.$1 * p.$1 + p.$2 * p.$2 < 16)) continue;
    for (final side in const [-1.0, 1.0]) {
      if (side < 0 ? !left : !right) continue;
      for (final angle in dense
          ? const [50.0, 38.0, 62.0, 76.0, 118.0, 130.0]
          : const [50.0, 38.0, 62.0, 76.0]) {
        final q = a + side * (first < 8 * unit ? 180 - angle : angle) * deg;
        final dx = math.cos(q), dy = math.sin(q);
        var room = 43.0;
        for (final (x, y) in near) {
          final along = x * dx + y * dy;
          if (along <= 0) continue;
          final across = (x * dy - y * dx).abs();
          if (across < 4 + along * .36) room = math.min(room, along - 4 + across * .34);
        }
        final edge = dx < 0 ? p.$1 - 20 : 520 - p.$1;
        room = math.min(room, edge / (unit * dx.abs()));
        if (room < 4) continue;
        buds.add((
          axis: NameLeaf(p, (dx, dy), room * unit, side, angle, q, arc),
          stroke: stroke,
          end: end
        ));
      }
    }
  }
  return buds;
}

// Three discs follow the taper of each leaf. Score spacing on the page as
// well as on the line, since a curve can bring distant sites together.
double _air(NameLeaf b, double length, List<NameLeaf> used, double unit, double scale) {
  var gap = 8 * unit;
  final foot = 9 * unit * scale;
  for (final other in used) {
    final x = b.p.$1 - other.p.$1, y = b.p.$2 - other.p.$2;
    final range = math.max(length + other.len + 8 * unit, 62 * unit * scale);
    if (x.abs() >= range || y.abs() >= range) continue;
    final d = hypot(x, y);
    if (d < .01) return double.negativeInfinity;
    gap = math.min(gap, d - foot);
    // Avoid rows of parallel leaves even when their tips are clear.
    final dot = b.u.$1 * other.u.$1 + b.u.$2 * other.u.$2;
    if (dot > .79) {
      final parallel = (dot - .79) * unit;
      final sameSize = (length - other.len).abs() < 3.5 * unit;
      gap = math.min(gap, (d - foot) * .24 - (sameSize ? 17 : 10) * parallel);
    }
    const outline = <P>[(.22, .16), (.55, .26), (.86, .16)];
    for (final (a, r) in outline) {
      final dx = x + b.u.$1 * length * a, dy = y + b.u.$2 * length * a;
      for (final (k, w) in outline) {
        final d = hypot(dx - other.u.$1 * other.len * k, dy - other.u.$2 * other.len * k);
        gap = math.min(gap, d - r * length - w * other.len);
      }
    }
  }
  return gap / unit;
}

// Buds are in pen order. Search outwards from this payment's place on the
// line so that a distant stroke need not be measured against every leaf.
Iterable<_Bud> _nearest(List<_Bud> buds, double want) sync* {
  var lo = 0, hi = buds.length;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (buds[mid].axis.l < want) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  var left = lo - 1, right = lo;
  while (left >= 0 || right < buds.length) {
    if (left < 0 || right < buds.length && buds[right].axis.l - want <= want - buds[left].axis.l) {
      yield buds[right++];
    } else {
      yield buds[left--];
    }
  }
}

List<double> _lengthsOnPen(List<Day> days, double unit) {
  final sizes = [for (final d in days) clamp(d.len * 1.72, 10.75, 38)];
  final counts = <double, int>{};
  for (final size in sizes) {
    counts[size] = (counts[size] ?? 0) + 1;
  }
  // Repeated payments would otherwise produce a row of identical leaves.
  final repeat = math.max(4, days.length ~/ 6);
  const variation = [1.0, .68, .89, .53, .76, .96, .62];
  return [
    for (final (i, size) in sizes.indexed)
      (counts[size]! <= repeat
              ? size
              : clamp(size * 1.24, 20, 38) * variation[i % variation.length]) *
          unit
  ];
}

List<NameLeaf> _outside(NameVine vine, String name, List<Day> days) {
  final unit = vine.xHeight / 114;
  final dense = days.length >= 60;
  final buds = _buds(vine, name, unit, dense);
  final lengths = _lengthsOnPen(days, unit);
  final step = vine.total / days.length;
  // Give the longest leaves first choice, aiming for one per interval.
  final order = List.generate(days.length, (i) => i)
    ..sort((a, b) => lengths[b].compareTo(lengths[a]));
  final used = <NameLeaf>[], picked = List<NameLeaf?>.filled(days.length, null);
  final counts = List<int>.filled(name.length, 0);
  // A dense word needs space for the leaves to turn as they arrive.
  final room = vine.total * .72 / lengths.reduce((a, b) => a + b);
  final scales = [
    for (final k in const [1.0, .9, .8, .7])
      if (k <= room) k,
    .6,
    if (dense) ...[.52, .45, .38],
  ];
  for (final scale in scales) {
    final crowded = scale == scales.last;
    used.clear();
    counts.fillRange(0, counts.length, 0);
    for (final i in order) {
      final length = lengths[i] * scale, want = step * (i + .5);
      final preferred = const [50, 38, 62, 50, 50, 62, 38][i % 7];
      var best = double.negativeInfinity;
      _Bud? chosen;
      for (final bud in _nearest(buds, want)) {
        final b = bud.axis, letter = vine.letters[bud.stroke], ch = name[letter];
        final shift = (b.l - want).abs() / step * (dense ? 3 : 4.3);
        if (8 + 3 + 1.75 - shift <= best) break;
        final full = ch == 'i' && counts[letter] >= 2 || ch == 'l' && counts[letter] >= 4;
        if (!crowded && (length > b.len || full)) continue;
        final angle = b.t > 90 ? 180 - b.t : b.t;
        final score = -shift -
            (angle - preferred).abs() * .13 -
            (b.t > 90 ? 1.5 : 0) -
            (full ? 200 : 0) -
            math.max(0, length - b.len) * 10 +
            (bud.end < 2 ? 3 : 0) +
            (b.side == (i.isEven ? 1 : -1) ? 1.75 : 0);
        if (score + 8 <= best) continue;
        final air = _air(b, length, used, unit, scale);
        final merit = score + math.min(air, 5 * air);
        if (air < 0 && !crowded || merit <= best) continue;
        best = merit;
        chosen = bud;
      }
      if (chosen == null) {
        if (!crowded) break;
        // A very short name can run out of separate feet, so fork at a bud.
        chosen = buds[(i * buds.length) ~/ days.length];
      }
      counts[vine.letters[chosen.stroke]]++;
      final b = chosen.axis;
      used.add(NameLeaf(b.p, b.u, length, b.side, b.t, b.q, b.l));
      // The visible tip bends away from the axis by about eleven degrees.
      final q = b.q - math.atan(days[i].bend * .8);
      picked[i] = NameLeaf(b.p, (math.cos(q), math.sin(q)), length, b.side, b.t, q, b.l);
    }
    if (used.length == days.length) break;
  }
  return picked.cast<NameLeaf>();
}
