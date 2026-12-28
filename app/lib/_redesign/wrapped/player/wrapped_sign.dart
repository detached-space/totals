import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// A hand-cut disc centred on the screen, independent of the safe area.
class WrappedSign extends StatelessWidget {
  const WrappedSign({
    super.key,
    required this.play,
    required this.ink,
    required this.paper,
    required this.unit,
    required this.reduced,
    this.flash,
  });

  final bool play, reduced;
  final Color ink, paper;
  final double unit;
  final Animation<double>? flash;

  @override
  Widget build(BuildContext context) {
    final disc = SizedBox.square(
      dimension: 64 * unit,
      child: CustomPaint(
        painter: _Disc(ink),
        child: Padding(
          padding: EdgeInsets.only(left: play ? 4 * unit : 0),
          child: Icon(play ? PhosphorIconsFill.play : PhosphorIconsFill.pause,
              color: paper, size: 30 * unit),
        ),
      ),
    );
    final animation = flash;
    return IgnorePointer(
      child: Center(
        child: animation == null
            ? disc
            : AnimatedBuilder(
                animation: animation,
                child: disc,
                builder: (_, child) {
                  final t = animation.value;
                  if (t == 1 || animation.isDismissed) {
                    return const SizedBox.shrink();
                  }
                  if (reduced) return child!;
                  final enter =
                      const Interval(0, .32, curve: Curves.easeOutBack)
                          .transform(t);
                  final exit =
                      const Interval(.68, 1, curve: Curves.easeIn).transform(t);
                  return Opacity(
                    opacity: (t / .1).clamp(0, 1) * (1 - exit),
                    child: Transform.scale(
                        scale: .84 + .16 * enter - .05 * exit, child: child),
                  );
                },
              ),
      ),
    );
  }
}

class _Disc extends CustomPainter {
  const _Disc(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    canvas.drawPath(
        Path()
          ..moveTo(31, .4)
          ..cubicTo(49, -1, 63.5, 14, 63.6, 30)
          ..cubicTo(65, 49, 50, 64, 33, 63.5)
          ..cubicTo(15, 65, .2, 50, .6, 33)
          ..cubicTo(-.8, 16, 14, .9, 31, .4)
          ..close(),
        Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_Disc oldDelegate) => ink != oldDelegate.ink;
}
