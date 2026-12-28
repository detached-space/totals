part of 'film.dart';

class _Soil {
  // All shoots are contained on the 540 x 960 sheet. Leave a margin
  // of cells for the neighbour queries, even at the edge of a root.
  static const _stride = 128;
  final grid = List<List<(P, double, _Root)>?>.filled(_stride * 200, null);
  int cell(P p) => (p.$1 / 5).floor() + 8 + ((p.$2 / 5).floor() + 2) * _stride;
  void plant(_Root branch) {
    final n = (branch.arc.length / 1.9).ceil();
    for (var i = 0; i <= n; i++) {
      final p = branch.arc.at(i / n);
      (grid[cell(p)] ??= []).add((p, mix(branch.width, branch.tip, i / n) * .5, branch));
    }
  }

  double gap(P p, _Root? ignore, double minimum) {
    final k = cell(p);
    var gap = 6.0;
    for (var x = -1; x <= 1; x++) {
      for (var y = -1; y <= 1; y++) {
        final bucket = grid[k + x + y * _stride];
        if (bucket == null) continue;
        for (final (a, r, line) in bucket) {
          if (line == ignore) continue;
          final limit = gap + r, dx = p.$1 - a.$1, dy = p.$2 - a.$2;
          if (limit <= 0 || dx.abs() >= limit || dy.abs() >= limit) continue;
          gap = math.min(gap, hypot(dx, dy) - r);
          if (gap < minimum) return gap;
        }
      }
    }
    return gap;
  }
}

class _Roots {
  _Roots(List<WrappedAccount> accounts) {
    final r = Rng(78);
    final soil = _Soil();
    final total = accounts.fold<int>(0, (a, b) => a + b.days.length);
    for (final (j, a) in accounts.indexed) {
      final bank = _Bank(a, j, accounts.length, r);
      banks.add(bank);
      for (final branch in bank.lines) {
        soil.plant(branch);
      }
    }
    // Sample stations by length. A shoot has two sides to try before
    // yielding to another one, and longer shoots can branch again.
    for (final b in banks) {
      final count = b.account.days.length;
      final ratio = math.min(1.0, math.sqrt(450 / total));
      final stations = <(double, _Root, double)>[];
      for (final line in b.lines) {
        final n = (line.arc.length / (2.8 * ratio)).ceil();
        for (var i = 0; i < n; i++) {
          stations.add((_pow(r(), line.level == 0 ? 1.8 : 1), line, .08 + .866 * (i + r()) / n));
        }
      }
      stations.sort((a, b) => a.$1.compareTo(b.$1));
      final maximum = accounts.length > 4
          ? 546.0
          : b.index < 2
              ? b.label.$2 - 29
              : 368.0;
      while (b.lines.length <= count) {
        _Root? chosen;
        var best = -1e9;
        for (var trial = 0; trial < 10 && chosen == null; trial++) {
          final (_, source, at) = stations.isNotEmpty
              ? stations.removeLast()
              : (0.0, b.lines[(r() * b.lines.length).floor()], .15 + .7 * r());
          final p = source.arc.at(at), direction = source.arc.angle(at);
          final len = (15 + 29 * r()) *
              (1.14 - .46 * at) *
              math.min(1, .68 + source.arc.length * .004) *
              ratio;
          final side = r() < .5 ? 1 : -1;
          for (var attempt = 0; attempt < 7; attempt++) {
            final a = direction + (attempt.isEven ? side : -side) * (.46 + .79 * r());
            final start = a + .225 * math.sin(math.pi / 2 - a);
            final turn = math.sin(math.pi / 2 - start) * .71 + (r() - .5) * 1.28;
            final phase = r() * 6;
            final length = math.max(5.0, len * (1 - .094 * attempt));
            final steps = math.max(3, (length / 3.2).round());
            final path = [p];
            var gap = 6.0;
            for (var k = 1; k <= steps; k++) {
              final v = (k - .5) / steps;
              final q = _polar(
                  path.last,
                  start + turn * v + .26 * math.sin(phase + v * length / 5) + .15 * (r() - .5),
                  length / steps);
              if (q.$1 < 28 || q.$1 > 512 || q.$2 < 199 || q.$2 > maximum) break;
              if (accounts.length <= 4 && q.$2 > 366 && (q.$1 < 113 || q.$1 > 394) && q.$2 < 429) {
                break;
              }
              final room = soil.gap(q, k * length / steps < 5 ? source : null,
                  trial < 7 ? 1.45 * ratio : double.negativeInfinity);
              if (room < 1.45 * ratio && trial < 7) break;
              gap = math.min(gap, room);
              path.add(q);
            }
            if (path.length <= steps) continue;
            final quality = math.min(3.0, gap) * .81 + length * .066 + .5 * math.sin(start);
            if (quality <= best) continue;
            best = quality;
            final when = math.min(5.76, source.arrival(at) + .055);
            chosen = _Root(_Arc(path, detail: 2), (.93 + r() * .92) * ratio, .19, when,
                .26 + length * .012, source.level + 1);
          }
        }
        if (chosen == null) {
          final source = b.lines.first;
          final v = .13 + .74 * r(),
              p = source.arc.at(v),
              a = source.arc.angle(v) + (r() < .5 ? 1 : -1);
          chosen = _Root(_Arc([p, _polar(p, a, 4 + 4 * r())]), 1.08 * ratio, .19,
              source.arrival(v) + .08, .33, 2);
        }
        b.lines.add(chosen);
        soil.plant(chosen);
        if (chosen.arc.length > 20 && r() < .49) stations.add((1, chosen, .24 + .43 * r()));
      }
    }
    if (accounts.any((a) => a.fees.isNotEmpty)) fees = _nodules(banks);
  }
  final banks = <_Bank>[];
  List<_Nodule> fees = [];
  late final Shape horizon = smooth(
      [(-200, 176), (-15, 185), (114, 190), (270, 190), (410, 187), (594, 176), (780, 164)],
      closed: false);
  late final axis = finer([(259, -5), (264, 42), (274, 106), (274, 147), (270, 189)], 6);
  late final Shape stem = ribbon(axis, 3.7, 8.4);
  P get origin => fees.isEmpty ? banks.first.lines.first.arc.at(1) : fees.last.center;
}
