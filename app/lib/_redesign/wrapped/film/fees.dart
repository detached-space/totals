part of 'film.dart';

class _Nodule {
  _Nodule(this.center, this.radius, this.birr, this.angle, this.depth);
  final P center;
  final double radius, birr, angle, depth;
  late final double beat;
}

List<_Nodule> _nodules(List<_Bank> banks) {
  final all = <_Nodule>[];
  final grid = <int, List<_Nodule>>{};
  final count = banks.fold<int>(0, (v, b) => v + b.account.fees.length);
  final sum = banks.fold<double>(0, (v, b) => v + b.account.fee);
  final unit = math.min(1.17, math.sqrt(2600 / sum));
  final maxRadius = math.min(16.0, math.sqrt(9400 / count));
  final cellSize = 2 * maxRadius + 6;
  int cell(P p) => (p.$1 / cellSize).floor() + 256 * (p.$2 / cellSize).floor();
  for (final bank in banks) {
    final r = Rng(1009 + bank.index);
    final values = bank.account.fees.values.toList()..sort((a, b) => b.compareTo(a));
    final arms = bank.lines.skip(1).toList()..sort((a, b) => b.width.compareTo(a.width));
    final used = <_Root>{};
    if (arms.isEmpty) arms.add(bank.lines.first);
    for (final (i, birr) in values.indexed) {
      final radius = clamp(unit * math.sqrt(birr), 1.22, maxRadius);
      var best = -1e9;
      _Root? source;
      P? center;
      for (var j = 0; j < 60; j++) {
        final n = j == 0 ? i % arms.length : (r() * arms.length).floor();
        final arm = arms[n], t = j % 4 == 0 ? 0.0 : .1 + .62 * r();
        final a = arm.arc.at(t);
        final p = _polar(
            a, arm.arc.angle(t) + (r() > .5 ? 1 : -1) * math.pi / 2, radius * (.44 + .34 * r()));
        if (p.$1 - radius < 21 ||
            p.$1 + radius > 519 ||
            p.$2 - radius < 197 ||
            p.$2 + radius > math.min(bank.label.$2 - 25, banks.length > 4 ? 547 : 570)) {
          continue;
        }
        if (banks.length <= 4 &&
            p.$2 + radius > 366 &&
            p.$2 - radius < 425 &&
            (p.$1 - radius < 109 || p.$1 + radius > 394)) {
          continue;
        }
        final k = cell(p);
        var gap = 22.0;
        for (final delta in const [-257, -256, -255, -1, 0, 1, 255, 256, 257]) {
          final adjacent = grid[k + delta];
          if (adjacent == null) continue;
          for (final q in adjacent) {
            gap = math.min(gap, _dist(p, q.center) - radius - q.radius);
          }
        }
        final score = math.min(gap, 8) * .55 +
            math.min(gap - 2.25, 0) * 9 +
            (used.contains(arm) ? -6 : 1) +
            (t == 0 ? 1.65 : 0) +
            r() * 4 +
            arm.width * (i < values.length * .24 ? 3.0 : .55);
        if (score > best) {
          best = score;
          source = arm;
          center = p;
        }
      }
      source ??= bank.lines.first;
      center ??= source.arc.at(.17 + .56 * r());
      used.add(source);
      final bead =
          _Nodule(center, radius, birr, r() * 6, center.$2 + .13 * (center.$1 - 270).abs());
      (grid[cell(center)] ??= []).add(bead);
      all.add(bead);
    }
  }
  all.sort((a, b) => a.depth.compareTo(b.depth));
  for (final (i, v) in all.indexed) {
    v.beat = 1 + .25 * (i * 16 / math.max(1, all.length - 1)).floor();
  }
  return all;
}

extension _Charges on _Frame {
  void fees(_Cut c, double beat) {
    soil(c, beat, done: true);
    final end = c.end - .28;
    final copy = s.reel.copy(c.scene, amounts);
    final beads = s.roots.fees;
    final path = art.cached('fee', () => bead(100, 18));
    var total = 0.0, at = 0.0;
    for (final (i, b) in beads.indexed) {
      if (beat < b.beat - .12) break;
      final elapsed = (beat - b.beat) * _beat;
      final radius = b.radius * spring(elapsed + .12 * _beat, .29, .14);
      if (elapsed >= 0) {
        total += b.birr;
        at = b.beat;
      }
      if (radius * 2 < 1.2) continue;
      probe?.mark('nodule', i, b.center, b.angle, radius * 2, radius * 2, _sun);
      put(3, path, _sun, b.center, b.angle, radius / 100);
    }
    flush();
    line(copy.first, 706, c.start + .08, end, _paper);
    if (!amounts) {
      line(copy.second, 756, c.start + _bt(1), end, _paper);
    } else if (at > 0) {
      final value = _fmt(total), limit = math.min(340.0, width(value, _Face.bold, 57));
      number(value, 34 + limit, 757, c.start + _bt(at), end, _sun,
          size: 57, max: 340, strength: .04);
      line('birr.', 756, c.start + _bt(1), end, _paper, x: 47 + limit);
    }
    final start = c.start + _bt(5.26);
    if (!amounts) hiddenAmount(35, 802, start, end, _sun);
    note(copy.note, amounts ? 35 : 130, 802, start, end, _paper);
  }
}
