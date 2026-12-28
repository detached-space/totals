import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';

import '../look/paper.dart';
import 'wrapped_clock.dart';

/// A 36 dp line with a further 12 dp of touch space below the icons.
class WrappedControls extends StatelessWidget {
  static const height = 36.0;
  static const errorHeight = 34.0;
  const WrappedControls(
      {super.key,
      required this.clock,
      required this.sheet,
      required this.failed,
      required this.ink,
      required this.share,
      required this.toggleSound,
      required this.stills,
      required this.unit});

  final WrappedClock clock;
  final AnimationController sheet;
  final bool failed;
  final Color ink;
  final VoidCallback? share;
  final VoidCallback toggleSound;
  final bool stills;
  final double unit;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: sheet,
      builder: (_, child) {
        final disabled = clock.held || sheet.value > 0 || sheet.isAnimating;
        return ExcludeFocus(
          excluding: disabled,
          child: IgnorePointer(
            ignoring: disabled,
            child: Opacity(opacity: 1 - sheet.value, child: child),
          ),
        );
      },
      child: AnimatedOpacity(
        duration: Paper.still(context)
            ? Duration.zero
            : const Duration(milliseconds: 140),
        opacity: clock.pressing ? 0 : 1,
        child: Stack(children: [
          _line(context),
          if (failed) _failure(context),
        ]),
      ),
    );
  }

  Widget _failure(BuildContext context) {
    final message = context.l10nText('Could not share the picture.');
    return IgnorePointer(
      child: Semantics(
        liveRegion: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16 * unit, height * unit, 16 * unit, 0),
          child: SizedBox(
            width: double.infinity,
            height: errorHeight * unit,
            child: FittedBox(
              alignment: Alignment.topRight,
              fit: BoxFit.scaleDown,
              child: Text(message,
                  style: Paper.type(context, message, 19 * unit,
                      hand: true, color: ink)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(BuildContext context) {
    Widget button(String text, IconData icon, VoidCallback? tap,
            {double offset = 0}) =>
        Tooltip(
          message: context.l10nText(text),
          triggerMode: TooltipTriggerMode.manual,
          child: SizedBox.square(
            dimension: 48 * unit,
            child: IconButton(
              style: Paper.iconStyle(ink).copyWith(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: tap,
              icon: Icon(icon,
                  color: tap == null ? ink.withValues(alpha: .5) : ink),
              padding: EdgeInsets.only(
                  left: 2 * offset * unit, bottom: (48 - height) * unit),
              iconSize: 20 * unit,
            ),
          ),
        );
    final audible = clock.sound && clock.available;
    return Material(
      type: MaterialType.transparency,
      child: Row(children: [
        SizedBox(width: 18 * unit),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: (48 - height) * unit),
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.fromHeight(3 * unit),
                painter: _Progress(clock, ink, stills),
              ),
            ),
          ),
        ),
        if (!stills)
          button(
              !clock.available
                  ? 'Sound unavailable'
                  : audible
                      ? 'Mute'
                      : 'Unmute',
              audible
                  ? PhosphorIconsRegular.speakerHigh
                  : PhosphorIconsRegular.speakerSlash,
              clock.available ? toggleSound : null,
              offset: 5)
        else
          SizedBox(width: 4 * unit),
        button('Share this page', AppIcons.share_outline, share),
      ]),
    );
  }
}

class _Progress extends CustomPainter {
  _Progress(this.clock, this.ink, this.stills) : super(repaint: clock);
  final WrappedClock clock;
  final Color ink;
  final bool stills;

  @override
  void paint(Canvas canvas, Size size) {
    final chapters = clock.film.chapters;
    // Keep about a quarter of each step clear on the longer films.
    final unit = size.height / 3;
    final gap = (size.width / chapters.length / 4).clamp(2 * unit, 4 * unit);
    final step = (size.width + gap) / chapters.length;
    final width = step - gap;
    final radius = Radius.circular(size.height / 2);
    final track = Paint()..color = ink.withValues(alpha: .3);
    final filled = Paint()..color = ink;
    for (var i = 0; i < chapters.length; i++) {
      final chapter = chapters[i];
      final fraction = stills
          ? (i <= clock.chapter ? 1.0 : 0.0)
          : ((clock.time - chapter.start) / (chapter.end - chapter.start))
              .clamp(0.0, 1.0);
      final rect = Rect.fromLTWH(i * step, 0, width, size.height);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), track);
      if (fraction > 0) {
        final progress =
            Rect.fromLTWH(rect.left, 0, width * fraction, size.height);
        canvas.drawRRect(RRect.fromRectAndRadius(progress, radius), filled);
      }
    }
  }

  @override
  bool shouldRepaint(_Progress old) =>
      ink != old.ink || stills != old.stills || clock != old.clock;
}
