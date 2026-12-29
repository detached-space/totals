import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../film/shot.dart' show ColourPage;
import 'paper.dart';

/// The film's green first page, growing the way its pages do until it covers
/// everything.
class OpeningPage extends CustomPainter {
  OpeningPage(Offset? from, this.growth, Size size) : super(repaint: growth) {
    final at = from ?? size.center(Offset.zero);
    final corners = [
      Offset.zero,
      size.topRight(Offset.zero),
      size.bottomLeft(Offset.zero),
      size.bottomRight(Offset.zero),
    ];
    _page = ColourPage(
      t0: 0,
      dur: 1,
      // As far as the furthest corner, also where its edge comes in a little.
      radius: corners.map((c) => (c - at).distance).reduce(math.max) * 1.08,
      middle: (_) => (at.dx, at.dy),
    );
  }

  final Animation<double> growth;
  late final ColourPage _page;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Paper.green;
    if (growth.isCompleted) {
      canvas.drawRect(Offset.zero & size, paint);
      return;
    }
    canvas.drawPath(
        Path()
          ..addPolygon([
            for (final (x, y) in _page.edge(growth.value)) Offset(x, y),
          ], true),
        paint);
  }

  @override
  bool shouldRepaint(OpeningPage old) =>
      old.growth != growth ||
      old._page.radius != _page.radius ||
      old._page.mid(0) != _page.mid(0);
}
