part of 'film.dart';

// Hold each value for at least two pictures so the counter stays readable.
class _Count {
  _Count(List<P> steps, [double gap = 1 / 30]) {
    for (final (i, p) in steps.indexed) {
      if (points.isNotEmpty) {
        final dt = p.$1 - points.last.$1;
        if (i < steps.length - 1 && dt < gap - .0001) continue;
        if (dt < gap * .6) points.removeLast();
      }
      points.add(p);
    }
  }
  final points = <P>[];
  P at(double t) {
    var lo = 0, hi = points.length;
    while (lo < hi) {
      final m = (lo + hi) >> 1;
      if (points[m].$1 <= t + .5 / 60) {
        lo = m + 1;
      } else {
        hi = m;
      }
    }
    return lo == 0 ? (0, 0) : points[lo - 1];
  }
}

class _Counters {
  _Counters(_Story s) {
    final times = [
      for (final d in s.days)
        if (!d.quiet) r3(s.run.sprout[d.i] + .045)
    ]..sort();
    final start = r3(_bt(24) - .03);
    final past = times.where((q) => q < start).length;
    final run = _Count([
      (start, past.toDouble()),
      for (var i = past; i < times.length; i++) (times[i], i + 1.0),
    ]);
    leaves = _Count([
      for (final p in run.points)
        if (p.$1 == start || p.$2 < times.length && p.$1 < _full - .05) p,
      (_full, times.length.toDouble())
    ], 0);
    quiet = _Count([for (var i = 0; i < s.year.quietDays; i++) (s.quietAt(i), i + 1.0)]);
    final w = s.writing;
    if (w != null) {
      person =
          _Count([for (var i = 0; i < w.trips.length; i++) (r3(w.lit(i) + .06), i + 1.0)], 1 / 45);
      final landings = [
        for (final (i, trip) in w.trips.indexed) (trip.$2, s.script.person!.paid[s.script.paid[i]]!)
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      var sum = 0.0;
      paid = _Count([for (final p in landings) (p.$1, sum += p.$2)], 1 / 24);
    }
    final from = _fill - .02, to = _bt(44), n = ((to - from) * 60).round();
    final big = s.big.spent, unit = big >= 10000 ? 100 : 1;
    final points = <P>[];
    for (var i = 1; i <= n; i++) {
      final v = i == n
          ? big
          : math.min(big, (big * (1 - _pow(1 - i / n, 2.4)) / unit).roundToDouble() * unit);
      if (v != 0 && (points.isEmpty || points.last.$2 != v)) {
        points.add((r3(mix(from, to, i / n)), v));
      }
    }
    biggest = _Count(points);
  }

  late final _Count leaves, quiet, biggest, person, paid;
}
