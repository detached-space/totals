import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../film/ink.dart' show dot;
import '../film/motion.dart' show mix, s01;
import 'paper.dart';

/// One of the film's paper dots, hopping on the spot. Measured like the film:
/// 540 across the page.
class HoppingDot extends CustomPainter {
  HoppingDot(this.hop, this.size)
      : super(repaint: Listenable.merge([hop, size]));

  /// One hop from 0 to 1. At both ends the dot touches the ground.
  final Animation<double> hop;

  /// 0 when it isn't there.
  final Animation<double> size;

  static const _radius = 17.0, _height = 66.0, _touch = .2;
  static final Path _paper = () {
    final path = Path();
    for (final line in dot(_radius, 9).curves) {
      path.moveTo(line[0], line[1]);
      for (var i = 2; i < line.length; i += 6) {
        path.cubicTo(line[i], line[i + 1], line[i + 2], line[i + 3],
            line[i + 4], line[i + 5]);
      }
    }
    return path..close();
  }();

  @override
  void paint(Canvas canvas, Size page) {
    if (size.value == 0) return;
    var up = 0.0, wide = 1.0, tall = 1.0;
    if (hop.value < _touch) {
      // It gives in where it lands, and pushes off again.
      final k = math.sin(math.pi * hop.value / _touch);
      wide += .26 * k;
      tall -= .28 * k;
    } else {
      final u = (hop.value - _touch) / (1 - _touch);
      up = 4 * u * (1 - u) * _height;
      // Longer the faster it is, but round again when it touches.
      final fast =
          math.pow(1 - 2 * u, 2) * s01(math.min(u, 1 - u) / .12).toDouble();
      wide -= .09 * fast;
      tall += .13 * fast;
    }
    final unit = page.width / 540, k = mix(.3, 1, size.value) * unit;
    canvas.translate(
        page.width / 2, page.height * .5 - (up + _radius * tall) * unit);
    canvas.scale(wide * k, tall * k);
    canvas.drawPath(
        _paper, Paint()..color = Paper.cream.withValues(alpha: size.value));
  }

  @override
  bool shouldRepaint(HoppingDot old) => old.hop != hop || old.size != size;
}
