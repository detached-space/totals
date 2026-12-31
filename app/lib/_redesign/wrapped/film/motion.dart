import 'dart:math' as math;
import 'dart:typed_data';

const double deg = math.pi / 180;
typedef Fn = double Function(double);
typedef P = (double, double);

/// JavaScript rounds a half upwards, Dart away from zero.
double jsRound(double v) => (v + .5).floorToDouble();
double r3(double v) => jsRound(v * 1000) / 1000;
double r2(double v) => jsRound(v * 100) / 100;
double clamp(double v, [double a = 0, double b = 1]) => v < a ? a : (v > b ? b : v);
double mix(double a, double b, double k) => a + (b - a) * k;
double s01(double k) {
  k = clamp(k);
  return k * k * (3 - 2 * k);
}

double hypot(double x, double y) => math.sqrt(x * x + y * y);

Fn cubicBezier(double x1, double y1, double x2, double y2) {
  final cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx;
  final cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by;
  double xAt(double t) => ((ax * t + bx) * t + cx) * t;
  double yAt(double t) => ((ay * t + by) * t + cy) * t;
  double dAt(double t) => (3 * ax * t + 2 * bx) * t + cx;
  return (x) {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    var t = x;
    for (var i = 0; i < 8; i++) {
      final e = xAt(t) - x;
      if (e.abs() < 1e-5) return yAt(t);
      final d = dAt(t);
      if (d.abs() < 1e-6) break;
      t -= e / d;
    }
    var lo = 0.0, hi = 1.0;
    t = x;
    for (var i = 0; i < 30; i++) {
      final v = xAt(t);
      if ((v - x).abs() < 1e-5) break;
      if (v < x) {
        lo = t;
      } else {
        hi = t;
      }
      t = (lo + hi) / 2;
    }
    return yAt(t);
  };
}

final _tables = <(double, double, double, double), Fn>{};

/// An easing curve as a quick table.
Fn bez(double x1, double y1, double x2, double y2) => _tables.putIfAbsent((x1, y1, x2, y2), () {
      const n = 600;
      final f = cubicBezier(x1, y1, x2, y2);
      final table = Float64List(n + 1);
      for (var i = 0; i <= n; i++) {
        table[i] = f(i / n);
      }
      return (k) {
        k = clamp(k) * n;
        final i = math.min(n - 1, k.floor());
        return table[i] + (table[i + 1] - table[i]) * (k - i);
      };
    });

/// Heavier is slower: swings a second for a leaf of this length.
double swings(double len) => clamp(9.5 / math.sqrt(math.max(6, len)), 1, 3.4);

/// A spring let go: 0 to 1, passes 1 and settles.
double step(double t, double f, double z) {
  if (t <= 0) return 0;
  final w = 2 * math.pi * f, wd = w * math.sqrt(1 - z * z);
  return 1 - math.exp(-z * w * t) * (math.cos(wd * t) + z * w / wd * math.sin(wd * t));
}

/// A spring that is struck: 0, out, back past 0, rest.
double ring(double t, double a, double f, double z) => t <= 0
    ? 0
    : a * math.exp(-z * 2 * math.pi * f * t) * math.sin(2 * math.pi * f * math.sqrt(1 - z * z) * t);

double spring(double t, double past, double peak) {
  if (t <= 0) return 0;
  final l = -math.log(past), z = l / hypot(math.pi, l), wd = math.pi / peak;
  final sg = wd * z / math.sqrt(1 - z * z);
  return 1 - math.exp(-sg * t) * (math.cos(wd * t) + sg / wd * math.sin(wd * t));
}

double nudge(double t, double past, double peak) {
  if (t <= 0) return 0;
  final g = -math.log(past) / math.pi, a = math.atan(1 / g), wd = a / peak, sg = g * wd;
  return math.exp(-sg * t) * math.sin(wd * t) / (math.exp(-sg * peak) * math.sin(a));
}

/// A nudge with an end, so that a mark is really still afterwards.
double kick(double t, double a, double past, double peak, double end) => t <= 0 || t >= end
    ? 0
    : a * nudge(t, past, peak) * math.min(1, (end - t) / math.min(.18, end * .3));

double bump(double u, double up, double dn) => u <= 0 || u >= up + dn
    ? 0
    : u < up
        ? math.sin(u / up * math.pi / 2)
        : .5 + .5 * math.cos((u - up) / dn * math.pi);

double press(double u, [double a = .09]) => 1 + kick(u, a, .33, .07, .5);

/// Something soft that hangs on something that moves.
Fn follow(Fn fn, double t0, double t1, double f, double z) {
  const dt = 1 / 240;
  final w = 2 * math.pi * f, n = ((t1 - t0) * 240).ceil() + 2;
  var x = fn(t0), v = 0.0;
  final table = Float64List(n);
  for (var i = 0; i < n; i++) {
    table[i] = x;
    v += (w * w * (fn(t0 + i * dt) - x) - 2 * z * w * v) * dt;
    x += v * dt;
  }
  return (t) {
    final u = clamp((t - t0) * 240, 0, n - 1.001), i = u.floor();
    return table[i] + (table[i + 1] - table[i]) * (u - i);
  };
}

/// Overlapping stretches of time become one.
List<P> merge(Iterable<P> windows) {
  final s = windows.toList()..sort((x, y) => x.$1.compareTo(y.$1));
  final out = <P>[];
  for (final q in s) {
    if (out.isNotEmpty && q.$1 <= out.last.$2 + .05) {
      out.last = (out.last.$1, math.max(out.last.$2, q.$2));
    } else {
      out.add(q);
    }
  }
  return out;
}

/// The same random numbers as rng.mjs, so a shape has the same small irregularities.
class Rng {
  Rng(int seed) : _a = seed & 0xFFFFFFFF;
  int _a;
  double call() {
    const m = 0xFFFFFFFF;
    _a = (_a + 0x6D2B79F5) & m;
    var t = ((_a ^ (_a >> 15)) * (1 | _a)) & m;
    t = ((t + (((t ^ (t >> 7)) * (61 | t)) & m)) & m) ^ t;
    return ((t ^ (t >> 14)) & m) / 4294967296;
  }
}
