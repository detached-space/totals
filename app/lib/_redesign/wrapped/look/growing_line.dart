import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../film/ink.dart';
import '../film/motion.dart';
import 'hopping_paper.dart';
import 'paper.dart';
import 'paper_marks.dart';

/// How far the film is: a stem that grows from left to right and opens a leaf
/// at every step. The paper hops on it, so it gives and swings back.
class GrowingLine extends CustomPainter {
  GrowingLine(this.paper, this.progress)
      : super(
            repaint: Listenable.merge(
                [progress, paper.hops, paper.size, paper.leaving]));

  final HoppingPaper paper;

  /// 1 when the film can begin.
  final Animation<double> progress;

  static const _half = 140.0, _rest = Color(0xff4fa088);

  @override
  void paint(Canvas canvas, Size page) {
    final gone = s01(paper.leaving.value), hops = paper.hops.value;
    final wide = s01(paper.size.value) * (1 - gone);
    if (wide < .01) return;
    canvas.translate(page.width / 2, page.height / 2);
    if (gone > 0) {
      // The paper takes it along.
      canvas.translate(0, gone * (paper.middle(page).dy - page.height / 2));
    }
    canvas.scale(paper.unit);
    final swing = HoppingPaper.sag * HoppingPaper.press(hops);
    P at(double x) => (
          x * wide,
          2.2 * math.sin(x / 31 + 1) +
              1.3 * math.sin(x / 13) +
              swing * math.pow(1 - x.abs() / _half, 1.4)
        );
    void stem(double from, double to, double foot, double tip, Paint paint) {
      final n = math.max(3, ((to - from) / 9).ceil());
      canvas.drawPath(
          paperPath(ribbon(
                  [for (var i = 0; i <= n; i++) at(mix(from, to, i / n))],
                  foot,
                  tip)
              .curves
              .first),
          paint);
    }

    final cream = Paint()..color = Paper.cream;
    final gap = Paint()..color = Paper.green;
    final tip = mix(-_half, _half, clamp(progress.value));
    stem(-_half, _half, 2, 2, Paint()..color = _rest);
    if (tip > 3 - _half) stem(-_half, tip, 4.2, 2.4, cream);
    final landed = hops % 1 * HoppingPaper.hop.inMicroseconds / 1e6;
    for (final (x, up, blade, vein) in _leaves) {
      final open = step((tip - x) / 80, 1.8, .5) * wide;
      if (open <= 0) continue;
      final (dx, dy) = at(x);
      final side = up ? 1 : -1;
      // Every landing runs through them from the middle outwards.
      final flutter = kick(landed - x.abs() / 1500, 13, .4, .07, .42);
      canvas.save();
      canvas.translate(dx, dy);
      canvas.rotate((90 - side * (39 + 5 * math.sin(x) - flutter)) * deg);
      canvas.scale(open);
      canvas.drawPath(blade, cream);
      canvas.drawPath(vein, gap);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(GrowingLine old) =>
      old.progress != progress || old.paper.shouldRepaint(paper);
}

/// Twelve, on both sides. In the middle they hang, to leave the paper room.
final _leaves = [
  for (var i = 0; i < 12; i++)
    () {
      final x = mix(-GrowingLine._half, GrowingLine._half, (i + .5) / 12.1);
      final up = i.isEven && x.abs() > 50, bend = up ? -.14 : .14;
      final length = 21 * (1 + .12 * math.sin(i * 2.3)) / 84;
      Path small(Shape shape) =>
          paperPath([for (final v in shape.curves.first) v * length]);
      return (
        x,
        up,
        small(leaf(84, 43, bend, 80 + i)),
        small(slit(84, bend, 2))
      );
    }()
];
