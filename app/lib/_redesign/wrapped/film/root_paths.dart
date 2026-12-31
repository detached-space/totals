part of 'film.dart';

// The four sweeps leave space for the names under the tips.
// Each smaller shoot starts at a depth on the bent parent.
const _sweeps = <(List<P>, List<(double, List<P>)>, P)>[
  (
    [
      (269, 188),
      (258, 207),
      (231, 242),
      (225, 266),
      (211, 303),
      (212, 343),
      (202, 378),
      (173, 423),
      (169, 454),
      (179, 496),
      (165, 523),
      (141, 558)
    ],
    [
      (216, [(220, 219), (193, 239), (163, 249)]),
      (234, [(202, 247), (186, 270), (163, 286)]),
      (251, [(251, 278), (260, 312), (257, 345)]),
      (269, [(192, 283), (167, 303), (131, 325), (118, 352)]),
      (294, [(232, 319), (237, 347), (243, 367)]),
      (319, [(171, 335), (155, 356), (120, 371)]),
      (336, [(234, 368), (249, 402), (248, 443), (267, 471)]),
      (361, [(179, 372), (141, 400), (117, 419), (90, 458)]),
      (377, [(219, 399), (216, 430), (231, 464), (226, 501)]),
      (399, [(151, 417), (125, 458), (92, 488)]),
      (427, [(184, 448), (204, 474), (198, 509), (215, 555)]),
      (443, [(151, 480), (115, 505), (96, 538)]),
      (459, [(152, 487), (145, 507), (126, 524)]),
      (480, [(194, 507), (186, 537), (192, 560)]),
      (505, [(149, 520), (132, 538), (109, 542)]),
      (530, [(171, 548), (169, 563)]),
    ],
    (140, 599)
  ),
  (
    [
      (271, 188),
      (280, 213),
      (311, 253),
      (330, 288),
      (326, 325),
      (314, 370),
      (309, 410),
      (344, 464),
      (341, 503),
      (359, 545)
    ],
    [
      (217, [(278, 236), (262, 246), (258, 267)]),
      (234, [(324, 243), (365, 258), (391, 283)]),
      (248, [(299, 270), (274, 305), (276, 340)]),
      (262, [(361, 286), (384, 328), (401, 332)]),
      (284, [(359, 313), (366, 348), (386, 378)]),
      (303, [(303, 320), (281, 353), (260, 395)]),
      (330, [(352, 361), (378, 397), (412, 437)]),
      (353, [(333, 381), (340, 404), (367, 441)]),
      (371, [(284, 395), (288, 433), (273, 461)]),
      (403, [(344, 431), (368, 458), (401, 493)]),
      (426, [(307, 454), (295, 479), (282, 531)]),
      (450, [(359, 468), (365, 498), (388, 524)]),
      (474, [(317, 503), (311, 521), (316, 549)]),
      (511, [(362, 522), (391, 531)]),
    ],
    (355, 588)
  ),
  (
    [(269, 189), (241, 204), (189, 218), (157, 238), (113, 250), (89, 275), (76, 319), (49, 358)],
    [
      (208, [(214, 201), (191, 202), (167, 210)]),
      (216, [(176, 238), (152, 256), (137, 280)]),
      (225, [(145, 222), (121, 233), (83, 230)]),
      (241, [(132, 268), (107, 277), (99, 308)]),
      (250, [(78, 255), (54, 278)]),
      (273, [(62, 283), (40, 309)]),
      (289, [(87, 315), (81, 340), (62, 377)]),
      (321, [(57, 329), (42, 342)]),
    ],
    (63, 412)
  ),
  (
    [
      (271, 189),
      (312, 216),
      (357, 222),
      (400, 243),
      (421, 274),
      (452, 296),
      (470, 333),
      (493, 362)
    ],
    [
      (214, [(332, 237), (360, 246)]),
      (222, [(379, 211), (407, 215), (430, 231)]),
      (237, [(417, 244), (458, 261)]),
      (259, [(410, 283), (421, 310), (418, 338)]),
      (285, [(466, 285), (492, 299)]),
      (312, [(451, 341), (460, 368)]),
    ],
    (449, 405)
  ),
];

List<P> _waver(List<P> points, Rng r, double force) {
  final arc = _Arc(points), n = (arc.length / 5.5).ceil();
  final a = r() * 6, b = r() * 6, q = r() * 6;
  return [
    for (var i = 0; i <= n; i++)
      _polar(
          arc.at(i / n),
          arc.angle(i / n) + math.pi / 2,
          math.min(1, math.min(i / n * 12, (1 - i / n) * 10)) *
              force *
              (1.5 * math.sin(i * .62 + a) +
                  .58 * math.sin(i * 1.1 + b) +
                  .35 * math.cos(i * 1.84 + q) +
                  r() * .8 -
                  .4))
  ];
}

class _Root {
  _Root(this.arc, this.width, this.tip, this.start, this.duration, this.level);
  final _Arc arc;
  final double width, tip, start, duration;
  final int level;
  late final shape = ribbon(arc.points, width, tip);
  double get end => start + duration;
  double growth(double beat) {
    final k = clamp((beat - start) / duration);
    return 1 - _pow(1 - k, 1.54);
  }

  double arrival(double u) => start + duration * (1 - _pow(1 - u, 1 / 1.54));
  double station(double y) {
    var a = 0.0, b = 1.0;
    for (var i = 0; i < 13; i++) {
      final m = (a + b) / 2;
      if (arc.at(m).$2 < y) {
        a = m;
      } else {
        b = m;
      }
    }
    return (a + b) / 2;
  }
}

class _Bank {
  _Bank(this.account, this.index, int n, Rng r) {
    final count = account.days.length;
    final v = clamp(math.sqrt(count / 200), .26, 1);
    // With more than four accounts the fan widens and its tips alternate
    // in height so even two accounts at one bank can be distinguished.
    if (n <= 4) {
      final (axis, sides, tag) = _sweeps[index];
      final z = index < 2 ? .86 + .14 * v : .85 + .15 * clamp(math.sqrt(count / 24));
      P at(P p) => _offset(p, 0, (p.$2 - 189) * (z - 1));
      final pts = _waver(axis.map(at).toList(), r, .87);
      label = _offset(at(tag), 0, 5 * (1 - z));
      final main =
          _Root(_Arc(pts, detail: 2), 1 + math.sqrt(count) * .525, .68, 1.62, 2.1 + 1.59 * v, 0);
      lines.add(main);
      final k = math.min(count, sides.length);
      for (var i = 0; i < k; i++) {
        final (depth, path) = sides[((i + .4) * sides.length / k).floor()];
        final t = main.station(189 + (depth - 189) * z);
        final arc = _Arc(_waver([main.arc.at(t), ...path.map(at)], r, .63), detail: 2);
        lines.add(_Root(arc, math.min(3.22, 1 + .02 * arc.length), .29, main.arrival(t) + .08,
            .44 + arc.length * .006, 1));
      }
      maxLabel = index >= 2 ? 100 : 184;
    } else {
      final side = index.isEven ? -1 : 1;
      final slot = (n - 1) ~/ 2 + side * ((index + 1) ~/ 2);
      final rank = n.isEven ? (index.isEven ? n ~/ 2 - 1 - index ~/ 2 : n ~/ 2 + index ~/ 2) : slot;
      final x = 35 + (rank + .5) * 470 / n;
      final y = 532 - 16 * (rank % 2) - 36 * (1 - v);
      final channel = x - 270;
      final axis = <P>[
        (270.0 + side, 189),
        (270 + channel * .37, 228 + 14 * r()),
        (270 + channel * .72, 289 + 18 * r()),
        (x - channel * .09, 377 + 25 * r()),
        (x + 10 * r() - 5, 460),
        (x, y)
      ];
      label = (x, 579.0 + 36 * (rank % 2));
      maxLabel = math.min(2 * math.min(x - 21, 519 - x), 940 / n - 8);
      final main = _Root(_Arc(_waver(axis, r, .92), detail: 2), 1 + math.sqrt(count) * .38, .65,
          1.62, 2.2 + 1.57 * v, 0);
      lines.add(main);
      for (var j = 0; j < math.min(16, count); j++) {
        final t = .16 + .79 * (j + .4) / math.min(16, count);
        final p = main.arc.at(t), a = main.arc.angle(t) + (j.isEven ? 1 : -1) * (.64 + .43 * r());
        final l = math.min(28 + 14 * r(), y - p.$2 + 4);
        final q = _polar(p, a, l * .6);
        final arc = _Arc([p, q, _polar(q, a * .57 + math.pi * .21, l * .4)]);
        lines.add(_Root(arc, 1.9, .3, main.arrival(t) + .06, .66, 1));
      }
    }
  }
  final WrappedAccount account;
  final int index;
  final lines = <_Root>[];
  late final P label;
  late final double maxLabel;
  Color get ink => index == 0 ? _paper : _pale;
}
