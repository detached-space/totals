part of 'film.dart';

// A row of discs follows the taper and bend of a leaf. The thin foot is
// allowed to touch its stem and the body needs clear paper on both sides.
const _profile = <P>[(.17, .19), (.32, .42), (.5, .5), (.68, .43), (.84, .28), (.96, .10)];
typedef _Disc = ({double x, double y, double r, int day, bool foot});

// On the approved coil, tapered outlines overlap by up to 3.95 units,
// or 7.26 against the largest leaf. The upright figures are 3.10 and 5.01.
double _allowance(bool coil, Day d, Day other, bool foot) {
  if (foot) {
    if (other.quiet) return coil ? 3.7 : 2.9;
    if (d.big) return coil ? 8.8 : 7.4;
    return coil ? 7.3 : 6.1;
  }
  if (d.big || other.big) return coil ? 7.7 : 5.4;
  return coil ? 4.3 : 3.5;
}

extension _Spacing on _Story {
  // If a young leaf's foot will be covered during the first swing, let it
  // wait. Checking the entire arc keeps it from sprouting for one frame.
  void protectSprouts() {
    if (adaptation == 0) return;
    final start = math.max(_drop, run.sprout[big.i]);
    final near = days
        .where((d) =>
            !d.quiet &&
            d.i >= 7 &&
            d != big &&
            run.sprout[d.i] >= start - .17 &&
            run.sprout[d.i] < start + .55 &&
            _dist(d.coil, big.coil) < big.len * 1.45 + 8)
        .toList();
    for (var j = 0; j <= 34; j++) {
      final t = start + j / 60;
      final pose = marks[big.i]!.pose(t);
      final peak = _Silhouette(big, pose);
      for (final d in near) {
        if (peak.gap(foot(d, t)) < 0) hold[d.i] = t + .04;
      }
    }
  }

  void spaceLeaves() {
    if (adaptation == 0) return;
    final order = days.where((d) => !d.quiet).toList()..sort((a, b) => b.len.compareTo(a.len));
    for (final coil in [true, false]) {
      final occupied = <_Disc>[];
      for (final d in days) {
        final p = coil ? d.coil : d.stem;
        occupied.add((x: p.$1, y: p.$2, r: d.quiet ? 2.6 : 1.4, day: d.i, foot: true));
      }
      final near = <_Disc>[];
      for (final d in order) {
        final p = coil ? d.coil : d.stem, rel = coil ? d.relCoil : d.relStem;
        final zero = (coil ? d.rotCoil : d.rotStem) - rel;
        final base = coil ? 1.0 : field.stems[d.month].spacing;
        near.clear();
        for (final m in occupied) {
          if (m.day == d.i) continue;
          final range = m.r + d.len + 4;
          if ((m.x - p.$1).abs() <= range && (m.y - p.$2).abs() <= range) near.add(m);
        }
        double loss(double turn, double size, double bend) {
          final a = zero + turn, co = math.cos(a), si = math.sin(a);
          var worst = 0.0;
          for (final (k, w) in _profile) {
            final l = d.len * size * k, off = bend * k * l;
            final x = p.$1 + l * si + off * co, y = p.$2 - l * co + off * si;
            final r = d.width * size * w;
            worst =
                math.max(worst, math.max(r + 12 - math.min(x, 540 - x), r + (coil ? 96 : 135) - y));
            for (final m in near) {
              final dx = x - m.x, dy = y - m.y;
              if (dx.abs() >= r + m.r || dy.abs() >= r + m.r) continue;
              final sep = r + m.r - _allowance(coil, d, days[m.day], m.foot);
              if (sep <= 0) continue;
              final dist = dx * dx + dy * dy;
              if (dist < sep * sep) worst = math.max(worst, sep - math.sqrt(dist));
            }
          }
          return worst;
        }

        var best = double.infinity, angle = rel, scale = base;
        // Placement is decided once, largest first. Neighbours can face
        // opposite ways without swapping sides while they grow.
        for (final factor in const [1.0, .91, .81, .7, .6]) {
          if (best <= (1 - factor) * 13 || d.big && factor < .8) break;
          if (!coil && d.big) {
            scale = math.min(base, math.max(.45, (p.$2 - 137) / d.len));
            break;
          }
          for (final side in [rel.sign, -rel.sign]) {
            if (d.big && side > 0) continue;
            for (final q in [rel.abs(), .51, .73, .94, 1.19, 1.42, 1.67]) {
              final turn = side * q;
              final cost = loss(turn, base * factor, coil ? -side * .2 : d.bend) * 3 +
                  (1 - factor) * 13 +
                  (turn - rel).abs() * .85 +
                  (side != rel.sign ? 1.1 : 0);
              if (cost < best) {
                best = cost;
                angle = turn;
                scale = base * factor;
              }
              if (best == 0) break;
            }
            if (best == 0) break;
          }
        }
        final turn = mix(rel, angle, adaptation), size = mix(1, scale, adaptation);
        if (coil) {
          d
            ..rotCoil = zero + turn
            ..relCoil = turn
            ..sideCoil = turn.sign.toInt()
            ..bend = -turn.sign * .2
            ..coilSize = size;
        } else {
          d
            ..rotStem = zero + turn
            ..relStem = turn
            ..side = turn.sign.toInt()
            ..stemSize = size;
        }
        for (final (k, w) in _profile) {
          final q = d.tip(coiled: coil, k: k);
          occupied.add((x: q.$1, y: q.$2, r: d.width * size * w, day: d.i, foot: false));
        }
      }
    }
  }
}

// Distance from a mark to the curved edge of a moving leaf.
class _Silhouette {
  _Silhouette(this.day, _Move pose)
      : foot = pose.$1,
        co = math.cos(pose.$2 * deg),
        si = math.sin(pose.$2 * deg),
        len = day.len * pose.$4,
        width = day.width * pose.$3,
        bend = day.bend * day.len * pose.$3;
  final Day day;
  final P foot;
  final double co, si, len, width, bend;
  double gap(P point, {bool dot = false}) {
    final x = point.$1 - foot.$1, y = point.$2 - foot.$2;
    final k = (x * si - y * co) / len;
    if (k < 0) return hypot(x, y);
    if (k > 1) return hypot(x * co + y * si - bend, (k - 1) * len);
    // A small black dot needs clear paper even where the blade narrows.
    final margin = dot ? .63 * clamp(math.min(k - .12, .94 - k) / .1) : 0.0;
    final w = math.max(margin, leafProfile(k));
    return (x * co + y * si - bend * k * k).abs() - width * .53 * w;
  }
}
