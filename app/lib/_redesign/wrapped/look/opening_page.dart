import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../film/shot.dart' show ColourPage;
import 'paper.dart';

/// Opens the film from the Watch button using the film's own growing page.
class OpeningPage extends CustomPainter {
  OpeningPage(this.button, this.progress, Size size)
      : _page = ColourPage(
          t0: 0,
          dur: 1,
          radius: size.longestSide * 1.2,
          middle: (_) => (button.center.dx, button.center.dy),
        ),
        super(repaint: progress);

  final Rect button;
  final Animation<double> progress;
  final ColourPage _page;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Paper.green;
    canvas.drawPath(const PaperCut().getOuterPath(button), paint);
    final edge = _page.edge(progress.value);
    // The green starts as wide as the button and rounds out as it grows.
    final radius = _page.radius * _page.size(progress.value);
    final stretch = math.max(1.0, .52 + button.width * .53 / radius);
    canvas.drawPath(
        Path()
          ..addPolygon([
            for (final (x, y) in edge)
              Offset(button.center.dx + (x - button.center.dx) * stretch, y),
          ], true),
        paint);
  }

  @override
  bool shouldRepaint(OpeningPage old) =>
      old.button != button || old.progress != progress;
}
