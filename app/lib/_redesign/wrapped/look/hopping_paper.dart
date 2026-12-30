import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../film/ink.dart' show ribbon;
import '../film/motion.dart';
import 'paper.dart';
import 'paper_marks.dart';

/// One of the film's paper dots, hopping on the spot. On its way up it turns
/// into the next of [paperMarks]. The same pieces of paper only get another
/// shape and another place, so nothing has to fade in or out.
class HoppingPaper extends CustomPainter {
  HoppingPaper(
      {required this.hops,
      required this.size,
      required this.leaving,
      required this.unit,
      this.first = 1})
      : super(repaint: Listenable.merge([hops, size, leaving]));

  /// From 0 to [round]. At a whole number it touches the ground.
  final Animation<double> hops;

  /// 0 when it isn't there yet.
  final Animation<double> size;

  /// It spins away, and is gone at 1.
  final Animation<double> leaving;

  /// The film is 540 of these wide.
  final double unit;

  /// Which mark the dot turns into. The others follow in their order.
  final int first;

  /// After this many hops it is the dot again.
  static final round = paperMarks.length;

  /// A beat of the song.
  static const hop = Duration(microseconds: 60000000 ~/ 95.4);

  static const _scale = 1.7, _height = 54.0, _touch = .2;
  static final _beat = hop.inMicroseconds / 1e6;

  PaperMark _mark(int n) =>
      paperMarks[n % round == 0 ? 0 : (first + n % round - 1) % round];

  /// How far it presses down what it lands on, in units of the film.
  static const sag = 9.0;

  /// How hard it presses at the moment: 1 is the most. Once it is up again,
  /// what it stood on swings back.
  static double press(double hops) {
    final p = hops % 1;
    return p < _touch
        ? math.sin(math.pi * p / _touch)
        : -ring((p - _touch) * _beat, .8, 5, .2);
  }

  /// Where its middle is on a page of this size.
  Offset middle(Size page) {
    final pose = _pose();
    return Offset(page.width / 2,
        page.height / 2 - (pose.up + pose.middle * pose.tall) * _scale * unit);
  }

  _Pose _pose() {
    final n = hops.value.floor(), p = hops.value - n;
    final a = _mark(n), b = _mark(n + 1);
    final u = (p - _touch) / (1 - _touch);
    // Springs into the next shape, and has it by the time it lands.
    double spring(double late) => mix(
        step((p - _touch) * _beat - .015 - late, 1.95, .52),
        1,
        s01((u - .72) / .28));
    // Into the dot everything winds up. Pieces that meet there stay there.
    final winding = b.length == 0;
    double change([double late = 0]) =>
        winding ? math.min(1, spring(late)) : spring(late);
    final k = change(), done = clamp(k), give = mix(a.give, b.give, done);

    var up = 0.0, wide = 1.0, tall = 1.0;
    if (u < 0) {
      // It gives in where it lands, and pushes off again.
      final pressed = press(p);
      up = -pressed * sag / _scale;
      wide += .26 * pressed * give;
      tall -= .28 * pressed * give;
    } else {
      up = 4 * u * (1 - u) * _height;
      // Longer the faster it is, but itself again when it touches.
      final speed = 1 - 2 * u;
      final pull = speed * speed * s01(math.min(u, 1 - u) / .12) * give;
      wide -= .09 * pull;
      tall += .13 * pull;
    }
    if (winding) {
      final swell = 1 + 1.1 * math.max(0, spring(.03) - 1);
      wide *= swell;
      tall *= swell;
    }

    // Leaves go on moving when the stem has landed.
    final flop = kick(p * _beat, 1, .4, .07, .42) * (1 - done);
    final stem = PaperStem(
        (mix(a.foot.$1, b.foot.$1, k), mix(a.foot.$2, b.foot.$2, k)),
        math.max(0, mix(a.length, b.length, k)),
        [
          for (var i = 0; i < PaperStem.joints; i++)
            (winding ? a.ways[i] : mix(a.ways[i], b.ways[i], k)) +
                (a.thick.$1 > 2.5 ? 14 * flop * i / PaperStem.joints : 0)
        ]);
    // A stem that grows looks like one at once.
    double thick(double a, double b) =>
        mix(a, b, b > a ? math.sqrt(done) : done);
    return _Pose(
        up: up,
        wide: wide,
        tall: tall,
        middle: mix(a.middle, b.middle, done),
        stem: stem,
        thick: (thick(a.thick.$1, b.thick.$1), thick(a.thick.$2, b.thick.$2)),
        pieces: _place(a, b, stem, winding, flop, change),
        color: Color.lerp(a.color, b.color, done)!,
        seeds: b.seeds
            ? math.max(0, step((p - _touch) * _beat - .16, 2.4, .45))
            : a.seeds
                ? 1 - s01((p - _touch) * _beat / .1)
                : 0);
  }

  List<_Placed> _place(PaperMark a, PaperMark b, PaperStem stem, bool winding,
      double flop, double Function(double late) change) {
    final placed = <_Placed>[];
    final resting = change(0) == 0;
    for (final (i, from) in a.pieces.indexed) {
      final to = b.pieces[i];
      final k = change(.045 * _tilt(to.turn).abs() / 180);
      // What lies exactly under the next piece would only roughen its edge.
      if (i < 7 &&
          ((resting || to == b.pieces[i + 1]) && from == a.pieces[i + 1] ||
              winding && k == 1)) {
        continue;
      }
      final (at, way) =
          stem.at(winding ? from.seat : mix(from.seat, to.seat, clamp(k)));
      final now = _tilt(from.turn + way);
      // The short way round. In the dot every piece is upright.
      final turn = winding
          ? from.turn - now
          : to.turn + 360 * ((from.turn - to.turn) / 360).round();
      placed.add((
        at: Offset(at.$1, at.$2),
        angle: (mix(from.turn + 9 * now.sign * flop, turn, k) + way) * deg,
        edge: _between(from.edge, to.edge, k),
        slit: _between(from.slit, to.slit, clamp(k))
      ));
    }
    return placed;
  }

  @override
  void paint(Canvas canvas, Size page) {
    final gone = leaving.value;
    if (size.value == 0 || gone == 1) return;
    final pose = _pose(), scale = _scale * unit;
    canvas.translate(page.width / 2, page.height / 2 - pose.up * scale);
    final grown = scale * mix(.3, 1, size.value);
    canvas.scale(grown * pose.wide, grown * pose.tall);
    if (gone > 0) {
      canvas.translate(0, -pose.middle);
      canvas.rotate(1.1 * gone);
      canvas.scale((1 - gone * gone) * (1 + .35 * gone));
      canvas.translate(0, pose.middle);
    }
    final paper = Paint()..color = pose.color.withValues(alpha: size.value);
    final gap = Paint()..color = Paper.green;
    final (foot, tip) = pose.thick;
    if (foot > .1 && pose.stem.length > 1) {
      canvas.drawPath(
          paperPath(ribbon(pose.stem.points, foot, tip).curves.first), paper);
    }
    for (final piece in pose.pieces) {
      canvas.save();
      canvas.translate(piece.at.dx, piece.at.dy);
      canvas.rotate(piece.angle);
      canvas.drawPath(paperPath(piece.edge), paper);
      // The widest points of the slit. Closed it would still leave a hairline.
      if ((piece.slit[12] - piece.slit[48]).abs() > .25) {
        canvas.drawPath(paperPath(piece.slit), gap);
      }
      canvas.restore();
    }
    if (pose.seeds > .01) {
      final (x, y) = pose.stem.points.last;
      canvas.translate(x, y);
      canvas.scale(pose.seeds);
      canvas.drawPath(paperSeeds, Paint()..color = Paper.ink);
    }
  }

  @override
  bool shouldRepaint(HoppingPaper old) =>
      old.hops != hops ||
      old.size != size ||
      old.leaving != leaving ||
      old.unit != unit ||
      old.first != first;
}

typedef _Placed = ({
  Offset at,
  double angle,
  List<double> edge,
  List<double> slit
});

/// One moment of a hop.
class _Pose {
  const _Pose(
      {required this.up,
      required this.wide,
      required this.tall,
      required this.middle,
      required this.stem,
      required this.thick,
      required this.pieces,
      required this.color,
      required this.seeds});
  final double up, wide, tall, middle, seeds;
  final PaperStem stem;
  final (double, double) thick;
  final List<_Placed> pieces;
  final Color color;
}

List<double> _between(List<double> a, List<double> b, double k) =>
    k == 0 || identical(a, b)
        ? a
        : [for (var i = 0; i < a.length; i++) mix(a[i], b[i], k)];

/// Degrees from upright, to either side.
double _tilt(double turn) => (turn + 180) % 360 - 180;
