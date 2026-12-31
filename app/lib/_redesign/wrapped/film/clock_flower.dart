part of 'film.dart';

// Where the flower grows out of the ground, just above the words.
const _soil = 637.0;
const _flowerEye = 42.0, _longestPetal = 222.0;

/// One number of the clock, 12 at the top and 6 at the bottom. It comes twice a
/// day, and the petal shows the busier time: on how many days the largest
/// payment was within an hour of it.
class _Petal {
  _Petal(this.hour, this.days, int most, int busiest)
      : isMain = hour == busiest,
        length = mix(_flowerEye + 30, _longestPetal, _pow(days / most, .8)),
        at = hour == busiest ? 3.72 : 1.41 + .19 * ((hour - busiest) % 12);

  /// From 0, the one at the top, to 11.
  final int hour;
  final int days;
  final bool isMain;
  final double length;

  /// The beat on which it opens: one after the other, clockwise.
  final double at;
  late final double width = clamp(length * .36 + 12, 30, 72);
  double get turn => hour * 30 * deg;

  /// It fans out from behind the one before it.
  double angle(double open) => turn - 26 * deg * (1 - open);

  // Drawn 100 long and 36 wide.
  Shape shape({bool vein = true}) {
    final r = Rng(31 + hour);
    double x(double v) => v * (1 + (r() - .5) * .09);
    const side = <P>[(7, -10), (13, -34), (17.6, -60), (16.6, -82), (9.3, -96.5)];
    final right = [for (final p in side) (x(p.$1), p.$2)];
    final left = [for (final p in side) (-x(p.$1), p.$2)];
    final petal =
        smooth([(0, 0), ...right, (r() * 2 - 1, -100), ...left.reversed], corner: (i) => i == 0);
    if (!vein) return petal;
    // On the longest one it ends before the number.
    double y(double u) => mix(-34, isMain ? -56 : -78, u);
    return petal
      ..add(smooth(
          [(-.8, y(.36)), (-.65, y(.73)), (0, y(1)), (.65, y(.73)), (.8, y(.36)), (0, y(0))],
          corner: (i) => i == 2 || i == 5));
  }
}

/// The day as a flower with the face of a clock. It opens once, clockwise, and
/// ends with the longest petal, which points at the usual hour.
class _ClockFlower extends _Order {
  _ClockFlower(_Story s) {
    final hours = List.filled(24, 0);
    for (final minute in s.year.openedAt.values) {
      hours[minute ~/ 60]++;
    }
    int around(int h) => hours[(h + 23) % 24] + hours[h];
    final busiest = s.reel.hour;
    final petals = [
      for (var h = 0; h < 12; h++)
        _Petal(h, math.max(around(h), around(h + 12)), around(busiest), busiest % 12)
    ];
    main = petals[busiest % 12];
    // Short ones in front of long ones, the longest over its neighbours.
    layers.addAll(petals.where((p) => !p.isMain));
    layers.sort((a, b) => a.days == b.days ? a.hour - b.hour : b.days - a.days);
    layers.add(main);
    // Every day lies on the petal of its hour, from where it can fly on.
    final placed = List.filled(12, 0);
    for (final e in s.year.openedAt.entries) {
      final p = petals[(e.value / 60).round() % 12], k = ++placed[p.hour], d = s.days[e.key];
      final u = (k * .381966) % 1, side = k.isOdd ? 1 : -1;
      final along = mix(_flowerEye + 8, p.length - 16, u);
      final length = clamp(d.len * .8, 10, 26);
      blades.add(_Blade(
          d.i,
          _polar(_polar(center, p.turn - math.pi / 2, along), p.turn, side * p.width * .14),
          p.turn + side * .5,
          length,
          length * .42 + 1,
          side * -.2,
          _paper));
    }
  }

  /// From the back to the front.
  final layers = <_Petal>[];
  late final _Petal main;
  static const center = (270.0, 346.0);

  /// The stem comes from the side on which the longest petal isn't.
  late final double side = main.hour <= 6 ? 1 : -1;
  late final P foot = (270 - 128 * side, _soil);

  @override
  P get origin => _polar(center, main.turn - math.pi / 2, main.length * .9);

  /// The longer a petal, the heavier it moves.
  double open(_Petal p, double beat) =>
      step((beat - p.at) * _beat, mix(2.2, 1.5, p.length / _longestPetal), .62);

  double swing(_Petal p) => math.sin(p.turn) * p.length;
  late final double balance = layers.fold(0.0, (sum, p) => sum + swing(p)) / layers.length;

  /// How the head is turned and where it is, with the stem [up] so far. It
  /// leans to the side with more open petals and sinks a little under them. It
  /// nods when the longest one opens, and then there is some wind.
  (double, P) head(double beat, double up) {
    var pull = 0.0, weight = 0.0;
    for (final p in layers) {
      final k = open(p, beat);
      pull += (swing(p) - balance) * k;
      weight += k / layers.length;
    }
    final u = (beat - main.at - .2) * _beat;
    final wind = s01((beat - 3) / 1.5) * (1 - s01((beat - 6.9) / .9));
    final lean = deg *
        (.009 * pull +
            2 * math.sin(main.turn) * ring(u, 1, 1.1, .2) +
            .8 * wind * math.sin(beat * _beat * 2));
    final nod = 8 * math.cos(main.turn) * ring(u, 1, 1.3, .2) + 12 * (1 - weight);
    final x = mix(foot.$1, center.$1, 1 - _pow(1 - clamp(up), 1.4));
    return (lean, (x + math.sin(lean) * 90, mix(_soil, center.$2, up) - nod * clamp(up)));
  }
}
