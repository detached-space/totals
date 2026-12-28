import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../film/wrapped_film.dart';
import '../look/paper.dart';

/// A cropped still of the centre of the privacy-safe share artwork.
class WrappedCover extends StatelessWidget {
  const WrappedCover({super.key, this.film, this.image, required this.side});
  final WrappedFilm? film;
  final ui.Image? image;
  final double side;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
          child: RepaintBoundary(
        child: film == null && image != null
            ? RawImage(
                image: image,
                width: side,
                height: side,
                filterQuality: FilterQuality.medium)
            : ClipRect(
                child:
                    CustomPaint(size: Size.square(side), painter: _Vine(film))),
      ));
}

class _Vine extends CustomPainter {
  _Vine(this.film);
  final WrappedFilm? film;
  @override
  void paint(Canvas canvas, Size size) {
    if (film == null) {
      // The opening spiral holds the exact footprint of the finished vine.
      canvas.drawColor(Paper.cream, BlendMode.src);
      final paint = Paint()..color = Paper.green;
      final center = size.center(Offset.zero);
      final radius = size.width * .42;
      for (var i = 0; i < 120; i++) {
        final t = math.sqrt((i + 3) / 122);
        canvas.drawCircle(center + Offset.fromDirection(25 * t, radius * t),
            size.width * .014, paint);
      }
      return;
    }
    canvas.save();
    canvas.scale(size.width / 540);
    // The finished coil is centred at (270, 354) on the 540 x 960 cover.
    canvas.translate(0, -84);
    film!.paintCover(canvas, const Size(540, 960));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Vine old) => old.film?.year != film?.year;
}
