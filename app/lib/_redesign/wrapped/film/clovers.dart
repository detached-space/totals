part of 'film.dart';

// Paths through the gaps in the meadow. Height and crown area are set
// by the bill, with the tallest heads planted first.
const _beds = <(double, double, int, List<P>)>[
  (329, 9, 0, [(-6, 0.1921), (-9, 0.3975), (-37, 0.5803), (-48, 0.8375), (-34, 1.0000)]),
  (128, -14, 4, [(-16, 0.1639), (-16, 0.3058), (13, 0.4575), (-14, 0.6541), (-2, 1.0000)]),
  (
    451,
    27,
    1,
    [(-36, 0.1850), (-37, 0.2895), (-17, 0.4021), (-12, 0.5469), (-6, 0.7373), (-24, 1.0000)]
  ),
  (230, 22, 1, [(-11, 0.1855), (9, 0.3955), (-14, 0.6509), (-8, 0.8382), (-10, 1.0000)]),
  (67, -8, 2, [(-28, 0.2110), (-41, 0.5241), (-24, 0.7777), (-12, 1.0000)]),
  (365, 53, 2, [(7, 0.1542), (-4, 0.3532), (0, 0.5622), (-19, 0.7944), (19, 1.0000)]),
  (157, -19, 0, [(-5, 0.2562), (16, 0.5530), (9, 0.8045), (22, 1.0000)]),
  (459, 26, 1, [(40, 0.2433), (49, 0.4943), (28, 1.0000)]),
  (271, 7, 2, [(-3, 0.2107), (7, 0.4356), (-4, 0.7514), (-22, 1.0000)]),
  (100, 55, 0, [(-8, 0.2192), (8, 0.6027), (-3, 1.0000)]),
  (398, -21, 2, [(-12, 0.3023), (-8, 0.6936), (5, 1.0000)]),
  (196, 25, 2, [(-2, 0.2386), (-41, 0.5939), (-53, 1.0000)]),
  (328, 12, 1, [(13, 0.2343), (11, 0.6686), (-6, 1.0000)]),
  (476, 12, 1, [(-12, 0.2804), (-28, 0.6282), (6, 1.0000)]),
  (56, -18, 2, [(-2, 0.3810), (11, 0.7271), (13, 1.0000)]),
  (249, -13, 0, [(2, 0.3121), (-14, 0.7234), (-16, 1.0000)]),
  (143, 4, 1, [(-10, 0.5088), (15, 1.0000)]),
  (416, 13, 0, [(4, 0.5137), (-8, 1.0000)]),
  (312, -12, 2, [(-9, 0.5784), (3, 1.0000)]),
  (82, 8, 0, [(-4, 0.5215), (1, 1.0000)]),
  (194, -8, 1, [(8, 0.4615), (-4, 1.0000)]),
  (473, -4, 1, [(-16, 0.4537), (-29, 1.0000)]),
  (372, 7, 0, [(-8, 0.5814), (-28, 1.0000)]),
];

class _Leaflet {
  _Leaflet(this.angle, this.length, double width, double bend, Rng r) {
    final pts = [
      for (final (x, y) in outline)
        (
          length * (x * width * .5 * (.95 + .1 * r()) + bend * y * y),
          length * y * (.975 + .05 * r())
        )
    ];
    body = smooth(pts, k: .53, corner: (i) => i == 0 || i == 7);
    vein = slit(length, bend, .35 + .012 * length, .112, .69);
  }
  final double angle, length;
  late final Shape body, vein;
  static const outline = <P>[
    (0, 0),
    (.155, -.152),
    (.70, -.444),
    (.98, -.70),
    (.9, -.904),
    (.55, -.986),
    (.24, -.942),
    (0, -.78),
    (-.23, -.945),
    (-.55, -.99),
    (-.89, -.915),
    (-.99, -.697),
    (-.69, -.434),
    (-.16, -.141)
  ];
}

class _Clover {
  _Clover(
      this.index, int n, this.point, this.radius, this.row, List<P> knots, double tilt, int mine,
      {required bool dense}) {
    own = mine % n;
    final r = Rng(872 + index);
    stem = _Arc([...knots.reversed, point], detail: 8);
    stalk = ribbon(stem.points, dense ? .94 - .11 * row : 1.85 - .28 * row, dense ? .55 : .99);
    final width = n > 5
        ? 3.86 / n
        : n == 5
            ? .79
            : n == 4
                ? 1.035
                : n == 3
                    ? 1.09
                    : 1.12;
    for (var j = 0; j < n; j++) {
      final angle =
          tilt + (n == 2 ? (j == 0 ? -57 : 57) : j * 360 / n) + (2 * r() - 1) * (n >= 5 ? 1.2 : 3);
      crown.add(_Leaflet(angle * deg, radius * (.955 + .06 * r()), width,
          (2 * r() - 1) * (n >= 5 ? .038 : .111), r));
    }
  }
  final int index, row;
  final P point;
  final double radius;
  late final _Arc stem;
  late final Shape stalk;
  late final int own;
  final crown = <_Leaflet>[];
  late final double start;
  double get open => start + .55;
  double get land => open + .23;
}

class _Meadow {
  static const maxHeads = 366;
  // At phone size, finer divisions run together on the smallest heads.
  static const maxLeaves = maxHeads * 6;

  _Meadow(List<WrappedBill> bills) {
    // More than a year's worth of heads cannot be distinguished on a phone.
    // Spread the illustrations through the year. The counter and the amount
    // always use every bill, including those between the illustrated ones.
    final ranked = bills.length <= maxHeads
        ? [...bills]
        : [for (var i = 0; i < maxHeads; i++) bills[i * (bills.length - 1) ~/ (maxHeads - 1)]];
    ranked.sort((a, b) => b.birr.compareTo(a.birr));
    final total = ranked.length, count = math.min(_beds.length, total);
    final top = math.max(1.0, ranked.first.birr);
    final r = Rng(947);
    final dense = total > _beds.length * 3;
    final columns = math.sqrt(total * 1.15).ceil();
    final rows = (total / columns).ceil();
    var stride = (total * .6180339).round();
    while (stride.gcd(total) != 1) {
      stride++;
    }
    for (final (i, bill) in ranked.indexed) {
      final row = i ~/ _beds.length;
      final k = i % _beds.length;
      final slot = count < 5 ? [1, 0, 2, 3][k] : k;
      final (base, tilt, own, path) = _beds[slot];
      final v = bill.birr / top;
      final rank = 1 - i / math.max(1, total - 1);
      final regular = total <= 23;
      final likeness =
          regular ? clamp((ranked.first.birr - ranked.last.birr) / top * 1.16, 0, 1) : 0.0;
      final level = mix(.11 + .88 * rank, v, likeness);
      final y = 594 - 433 * level;
      var radius = (11 + 40 * _pow(v, .83)) * (regular ? 1 : math.sqrt(20 / total));
      final x = count <= 4 ? 81.0 + 378.0 * const [1, 0, 2, 1][k] / 2 : base;
      P p = (x, y);
      if (dense) {
        // A staggered grid guarantees space without a quadratic search.
        final cell = (i * stride + total ~/ 2) % total;
        final band = cell * rows ~/ total;
        int first(int b) => (b * total + rows - 1) ~/ rows;
        final across = cell - first(band);
        final w = 472 / (first(band + 1) - first(band));
        final x = 34 + w * (across + (band.isEven ? .32 : .68) + (r() - .5) * .22);
        final top = 110 + 38 * _pow((x - 270).abs() / 236, 2);
        final h = (566 - top) / rows;
        p = (x, top + h * (band + .5 + (r() - .5) * .34));
        radius = math.min(w, h) * (.23 + .17 * _pow(v, .83));
      } else if (!regular) {
        final layer = math.min(23, total - 23 * row);
        final stride = 441 / layer;
        final x = 49 + stride * ((k * (layer == 13 ? 7 : 13)) % layer + .5) + 13 * (r() - .5);
        final y = 144 + 387 * ((k * .6180339 + row * .21) % 1) + 43 * (r() - .5);
        p = (x, y);
        radius = math.min(radius, 35.0) / (1 + .12 * row);
      }
      // Give each crown a patch of paper even when bills tie or a row
      // fills up. Large adjustments favour moving instead of shrinking it.
      var best = -1e9;
      var choice = p, reach = radius;
      for (var j = 0; !dense && j < 210; j++) {
        final shift = j == 0 ? 0.0 : 10 * math.sqrt(j);
        final pos = _polar(p, j * 2.39996, shift);
        var space =
            math.min(math.min(pos.$1 - 18, 522 - pos.$1), math.min(pos.$2 - 95, 598 - pos.$2));
        for (final other in heads) {
          space = math.min(space, _dist(pos, other.point) - other.radius - 2.0);
        }
        final size = math.min(space, radius);
        final score = size * 4.6 - shift * .37;
        if (size > 5 && score > best) {
          best = score;
          choice = pos;
          reach = size;
        }
        if (space >= radius) break;
      }
      final knots = <P>[];
      if (regular) {
        for (final a in path) {
          final u = a.$2;
          knots.add((
            clamp(choice.$1 + a.$1 * math.min(1, (604 - choice.$2) / 116), 22, 518),
            mix(choice.$2, 604, u)
          ));
        }
      } else {
        final swing = 14 * (2 * r() - 1);
        for (var j = 1; j <= 4; j++) {
          knots.add((
            clamp(choice.$1 + swing * math.sin(1.4 * j) + j * (r() - .5) * 3, 25, 515),
            mix(choice.$2, 604, j / 4)
          ));
        }
      }
      final depth = dense ? math.min(3, i * 4 ~/ total) : row;
      final leaves = math.min(bill.people, math.min(12, maxLeaves ~/ total));
      heads.add(_Clover(i, leaves, choice, reach, depth, knots, tilt, own, dense: dense));
    }
    final order = [...heads]..sort((a, b) => a.point.$1.compareTo(b.point.$1));
    for (final (i, h) in order.indexed) {
      h.start = .75 + .25 * (i * math.min(1, 16 / math.max(1, total - 1))).round();
      if (dense) (waves[h.start] ??= []).add(h);
    }
  }
  final heads = <_Clover>[];
  final waves = <double, List<_Clover>>{};
  P get origin => heads.first.point;
}
