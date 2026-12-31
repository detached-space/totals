import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../look/paper.dart';

/// A cropped still of the centre of the privacy-safe share artwork.
class WrappedCover extends StatelessWidget {
  const WrappedCover({super.key, this.image, required this.side});
  final ui.Image? image;
  final double side;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
          child: RepaintBoundary(
        child: image != null
            ? RawImage(
                image: image,
                width: side,
                height: side,
                filterQuality: FilterQuality.medium)
            : ClipRect(
                child: CustomPaint(size: Size.square(side), painter: _Vine())),
      ));
}

/// The opening spiral holds the exact footprint of the finished vine.
class _Vine extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Paper.cream, BlendMode.src);
    final paint = Paint()..color = Paper.green;
    final center = size.center(Offset.zero);
    final radius = size.width * .42;
    for (var i = 0; i < 120; i++) {
      final t = math.sqrt((i + 3) / 122);
      canvas.drawCircle(center + Offset.fromDirection(25 * t, radius * t),
          size.width * .014, paint);
    }
  }

  @override
  bool shouldRepaint(_Vine old) => false;
}
