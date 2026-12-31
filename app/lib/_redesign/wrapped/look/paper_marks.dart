import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../film/ink.dart';
import '../film/motion.dart';
import 'paper.dart';

/// How a piece of paper is cut, where it sits on the stem (0 is the foot, 1 the
/// tip) and how it is turned away from it. Every edge has sixteen curves, from
/// the foot to the tip and back, so any edge can become any other.
typedef PaperPiece = ({
  double seat,
  double turn,
  List<double> edge,
  List<double> slit
});

/// Something from the film, put together from one stem and eight pieces. Some
/// lie exactly on each other. It stands on the ground at 0, 0.
class PaperMark {
  PaperMark(this.pieces,
      {required this.middle,
      required this.give,
      this.foot = (0, 0),
      this.length = 0,
      double Function(double u)? way,
      this.thick = (0, 0),
      this.color = Paper.cream,
      this.seeds = false})
      : ways = [
          for (var i = 0; i < PaperStem.joints; i++)
            way?.call((i + .5) / PaperStem.joints) ?? 0
        ];

  final List<PaperPiece> pieces;

  /// The height of its middle, and how much it gives in when it lands.
  final double middle, give;

  final P foot;
  final double length;

  /// The way each part of the stem points, in degrees from upright.
  final List<double> ways;

  /// At the foot and at the tip. Without it the stem only holds the pieces.
  final (double, double) thick;
  final Color color;
  final bool seeds;
}

/// A stem of many short parts that each point their own way, so it can wind up.
class PaperStem {
  PaperStem(P foot, this.length, this.ways) : points = [foot] {
    for (final way in ways) {
      final (x, y) = points.last;
      points.add((
        x + length / joints * math.sin(way * deg),
        y - length / joints * math.cos(way * deg)
      ));
    }
  }

  static const joints = 40;
  final double length;
  final List<double> ways;
  final List<P> points;

  /// The place of a seat, and the way the stem points there.
  (P, double) at(double seat) {
    final k = clamp(seat) * joints, i = math.min(joints - 1, k.floor());
    final (a, b) = (points[i], points[i + 1]);
    return ((mix(a.$1, b.$1, k - i), mix(a.$2, b.$2, k - i)), ways[i]);
  }
}

/// The dot and what it turns into, one after the other, until it is a dot
/// again: a day, a leaf for a day with money, a shared bill, a payday, the
/// days, a month and the year.
final paperMarks = [_dot, _leaf, _clover, _flower, _days, _sprig, _vine];

final _dot = PaperMark(
    _eight((seat: 0, turn: 0, edge: _round(11.5), slit: _uncut(23))),
    middle: 11.5,
    give: 1);

final _leaf = PaperMark(
    _eight((
      seat: 0,
      turn: 0,
      edge: _numbers(leaf(86, 41, .1, 12)),
      slit: _numbers(slit(86, .1, 1.25))
    )),
    middle: 43,
    give: .5,
    length: 30,
    thick: (2.2, 1.6));

final _clover = () {
  final r = Rng(5);
  double about(double by) => (r() * 2 - 1) * by;
  return PaperMark(
      [
        for (final (i, turn) in const [45.0, -45.0, 135.0, -135.0].indexed)
          ...() {
            final length = 38 + about(1.1), bend = about(.1);
            final heart = (
              seat: 1.0,
              turn: turn - 11 + about(3),
              edge:
                  _cut(_heart, .78, length * .485, length, 40 + i, bend: bend),
              slit: _numbers(slit(length, bend, .3 + .013 * length, .14, .62))
            );
            return [heart, heart];
          }()
      ],
      middle: 57,
      give: .45,
      foot: (8, 0),
      length: 57,
      way: (u) => mix(-20, 2, u),
      thick: (4.2, 3));
}();

final _flower = () {
  final r = Rng(9), whole = _uncut(41);
  return PaperMark([
    for (final (i, turn) in _around.indexed)
      (
        seat: 1,
        turn: turn + 90 + 8 * (r() - .5),
        edge: _cut(_petal, 1, 10.25, 41 + 4 * (r() - .5), 50 + i,
            from: .2, notch: false, rough: 0),
        slit: whole
      )
  ], middle: 41, give: .65, length: 41, color: Paper.sun, seeds: true);
}();

final _days = () {
  final whole = _uncut(32);
  return PaperMark([
    for (final (i, turn) in _around.indexed)
      (seat: 1, turn: turn + 225, edge: _round(7.2, 32, i * 3), slit: whole)
  ], middle: 41, give: .65, length: 41);
}();

final _sprig = () {
  final leaves = [
    for (final (i, (seat, turn, length)) in const [
      (.17, -52.0, 27.0),
      (.33, 54.0, 30.0),
      (.50, -52.0, 31.0),
      (.65, 52.0, 30.0),
      (.80, -48.0, 28.0),
      (.91, 46.0, 25.0),
      (1.0, -4.0, 28.0)
    ].indexed)
      _small(seat, turn, length, -.14 * turn.sign, 60 + i)
  ];
  return PaperMark([...leaves, leaves.last],
      middle: 45,
      give: .45,
      foot: (4, 0),
      length: 78,
      way: (u) => 40 * u - 20,
      thick: (3.8, 1.9));
}();

final _vine = () {
  // A spiral whose turns are all equally far apart. It winds the same way as
  // the days on the film's first page.
  const wide = 32.0, closer = 12.5 / 2 / math.pi, turns = 2.1 * 2 * math.pi;
  double run(double angle) => wide * angle - closer * angle * angle / 2;
  final length = run(turns);
  double turned(double u) =>
      (wide - math.sqrt(wide * wide - 2 * closer * u * length)) / closer;
  return PaperMark(
      [
        for (final (i, size)
            in const [22.0, 24.0, 25.0, 25.0, 24.0, 22.0, 20.0].indexed)
          _small(run((50 * i + 8) * deg) / length, -50, size, .16, 70 + i),
        _small(1, -6, 15, .16, 77)
      ],
      middle: 49,
      give: .5,
      foot: (0, -17),
      length: length,
      way: (u) => turned(u) / deg - 84,
      thick: (3.3, 2));
}();

/// Six seeds in ink, like those in the film's flowers.
final paperSeeds = () {
  final path = Path();
  for (final (i, (x, y)) in const [
    (0.0, 0.0),
    (6.7, -1.9),
    (-5.4, -4.1),
    (1.0, 6.7),
    (-4.8, 4.5),
    (4.1, -7.3)
  ].indexed) {
    path.addPath(paperPath(_numbers(dot(2.9, 21 + i))), Offset(x, y));
  }
  return path;
}();

Path paperPath(List<double> line) {
  final path = Path()..moveTo(line[0], line[1]);
  for (var i = 2; i < line.length; i += 6) {
    path.cubicTo(line[i], line[i + 1], line[i + 2], line[i + 3], line[i + 4],
        line[i + 5]);
  }
  return path..close();
}

// From the top down on both sides, so that hearts open into petals.
const _around = [22.5, 67.5, -22.5, -67.5, 112.5, 157.5, -112.5, -157.5];

List<PaperPiece> _eight(PaperPiece piece) => List.filled(8, piece);

List<double> _numbers(Shape shape, [double size = 1]) =>
    [for (final v in shape.curves.first) v * size];

List<double> _uncut(double length) => _numbers(slit(length, 0, 0));

// The film's leaf as it is cut when it is large, then made small.
PaperPiece _small(
        double seat, double turn, double length, double bend, int seed) =>
    (
      seat: seat,
      turn: turn,
      edge: _numbers(leaf(84, 43, bend, seed), length / 84),
      slit: _numbers(slit(84, bend, 1.75), length / 84)
    );

// Half an edge between foot and tip: how wide, how high.
const _heart = [
  (.155, .152),
  (.44, .30),
  (.70, .444),
  (.98, .70),
  (.90, .904),
  (.55, .986),
  (.24, .942)
];
const _petal = [
  (.247, .302),
  (.62, .48),
  (.877, .646),
  (1.0, .80),
  (.833, .912),
  (.55, .985),
  (.281, 1.005)
];

List<double> _cut(List<P> half, double tip, double wide, double high, int seed,
    {double from = 0, double bend = 0, bool notch = true, double rough = 1}) {
  final r = Rng(seed);
  P at(double x, double y) => (
        x * wide * (1 + .1 * rough * (r() - .5)) + bend * high * y * y,
        -y * high * (1 + .05 * rough * (r() - .5))
      );
  return _numbers(smooth([
    at(0, from),
    for (final (x, y) in half) at(x, y),
    at(0, tip),
    for (final (x, y) in half.reversed) at(-x, y),
  ], corner: (i) => i == 0 || i == 8 && notch));
}

// The uneven edge of the film's dots, once round from the foot.
const _rim = [
  .930,
  1.028,
  1.047,
  1.089,
  1.036,
  .946,
  .918,
  .947,
  .983,
  .982,
  1.017,
  1.040,
  1.073,
  1.007,
  .902,
  .873
];

List<double> _round(double radius, [double? high, int first = 0]) =>
    _numbers(smooth([
      for (var i = 0; i < 16; i++)
        (
          radius * _rim[(i + first) % 16] * math.sin(i / 8 * math.pi),
          radius * _rim[(i + first) % 16] * math.cos(i / 8 * math.pi) -
              (high ?? radius)
        )
    ]));
