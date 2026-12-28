import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';

import '../film/wrapped_film.dart';
import '../look/paper.dart';

/// The visible sheet height and picture scale follow the same animation.
class WrappedStage extends StatelessWidget {
  const WrappedStage({
    super.key,
    required this.sheet,
    required this.unit,
    required this.film,
    required this.replay,
    required this.share,
    required this.failed,
    required this.slide,
    required this.reduced,
    required this.picture,
    required this.gestures,
  });

  final AnimationController sheet;
  final double unit;
  final WrappedFilm film;
  final VoidCallback replay;
  final VoidCallback? share;
  final bool failed;
  final ValueChanged<double> slide;
  final bool reduced;
  final Widget picture, gestures;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = box.biggest;
        final inset = film.options.insets;
        final space = size.height - inset.vertical;
        final height =
            math.min(space, (size.width - inset.horizontal) * 16 / 9);
        final top = inset.top + (space - height) / 2;
        final bottom = size.height - top - height;
        return AnimatedBuilder(
          animation: sheet,
          child: SizedBox.fromSize(size: size, child: picture),
          builder: (context, frame) {
            final progress = sheet.value;
            return Column(children: [
              Expanded(
                  child: Stack(fit: StackFit.expand, children: [
                LayoutBuilder(builder: (context, remaining) {
                  // Reclaim the lower letterbox as the sheet rises. Keep the top fixed.
                  final used =
                      size.height - remaining.maxHeight - progress * bottom;
                  final scale =
                      height > 0 ? (1 - used / height).clamp(0.0, 1.0) : 1.0;
                  return OverflowBox(
                    alignment: Alignment.topCenter,
                    minHeight: size.height,
                    maxHeight: size.height,
                    child: Transform.scale(
                      alignment: Alignment.topCenter,
                      origin: Offset(0, top),
                      scale: scale,
                      child: frame,
                    ),
                  );
                }),
                gestures,
              ])),
              if (progress > 0)
                ClipRect(
                    child: Align(
                  heightFactor: progress,
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                      width: size.width,
                      child: FittedBox(
                        fit: BoxFit.fitWidth,
                        child: SizedBox(
                          width: size.width / unit,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                                maxHeight: size.height / unit * .52),
                            child: WrappedEnd(
                              share: share,
                              failed: failed,
                              replay: replay,
                              onDrag: (dy) {
                                if (!reduced) {
                                  sheet.value =
                                      (sheet.value - dy).clamp(.01, 1);
                                }
                              },
                              onRelease: (dismiss) => slide(dismiss ? 0 : 1),
                            ),
                          ),
                        ),
                      )),
                )),
            ]);
          },
        );
      });
}

/// The end actions stay on the player route so the picture remains tappable.
class WrappedEnd extends StatefulWidget {
  const WrappedEnd(
      {super.key,
      required this.share,
      required this.failed,
      required this.replay,
      required this.onDrag,
      required this.onRelease});
  final VoidCallback replay;
  final VoidCallback? share;
  final bool failed;
  final ValueChanged<double> onDrag;
  final ValueChanged<bool> onRelease;
  @override
  State<WrappedEnd> createState() => _WrappedEndState();
}

class _WrappedEndState extends State<WrappedEnd> {
  double _drag = 0;

  @override
  Widget build(BuildContext context) {
    final message = context.l10nText('Could not share the picture.');
    return GestureDetector(
      onVerticalDragStart: (_) => _drag = 0,
      onVerticalDragUpdate: (details) {
        final dy = details.primaryDelta! / context.size!.height;
        _drag += dy;
        widget.onDrag(dy);
      },
      onVerticalDragEnd: (details) {
        widget.onRelease(_drag > .2 || details.primaryVelocity! > 350);
        _drag = 0;
      },
      onVerticalDragCancel: () {
        if (_drag != 0) widget.onRelease(false);
        _drag = 0;
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light.copyWith(
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: Material(
            color: Paper.green,
            shape: const PaperCut(page: true),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 15, 20, 9),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                          child: Container(
                        width: 36,
                        height: 3,
                        decoration: BoxDecoration(
                            color: Paper.cream.withValues(alpha: .6),
                            borderRadius: BorderRadius.circular(2)),
                      )),
                      const SizedBox(height: 10),
                      PaperButton(context.l10nText('Share picture'),
                          fill: Paper.cream,
                          color: Paper.green,
                          height: 54,
                          press: widget.share,
                          busy: widget.share == null,
                          icon: AppIcons.share_outline),
                      if (widget.failed)
                        Text(message,
                            textAlign: TextAlign.center,
                            style: Paper.type(context, message, 20,
                                hand: true, color: Paper.cream)),
                      const SizedBox(height: 2),
                      Row(children: [
                        Expanded(
                            flex: 3,
                            child: PaperButton(context.l10nText('Watch again'),
                                press: widget.replay,
                                size: 19,
                                height: 48,
                                padding: 4,
                                fill: Colors.transparent,
                                icon: PhosphorIconsRegular
                                    .arrowCounterClockwise)),
                        Expanded(
                            flex: 2,
                            child: PaperButton(context.l10nText('Done'),
                                press: () => Navigator.pop(context),
                                size: 19,
                                height: 48,
                                padding: 4,
                                fill: Colors.transparent)),
                      ]),
                    ]),
              ),
            ),
          )),
    );
  }
}
