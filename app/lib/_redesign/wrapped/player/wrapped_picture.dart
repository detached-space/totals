import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:totals/l10n/app_localizations.dart';

import '../film/wrapped_film.dart';
import '../look/paper.dart';
import 'wrapped_clock.dart';

/// The same frame painter for the running clock and a fixed chapter time.
class WrappedPicture extends CustomPainter {
  WrappedPicture(this.film, {this.clock, this.at})
      : assert((clock == null) != (at == null)),
        super(repaint: clock);
  final WrappedFilm film;
  final WrappedClock? clock;
  final double? at;
  @override
  void paint(Canvas canvas, Size size) =>
      film.paint(canvas, size, at ?? clock!.time);
  @override
  bool shouldRepaint(WrappedPicture old) =>
      old.film != film || old.at != at || old.clock != clock;
}

/// Chapter pages for reduced motion and accessible navigation.
class WrappedStills extends StatefulWidget {
  const WrappedStills(
      {super.key,
      required this.film,
      required this.unit,
      required this.clock,
      required this.play,
      required this.ink});
  final WrappedFilm film;
  final WrappedClock clock;
  final double unit;
  final VoidCallback play;
  final Color ink;
  @override
  State<WrappedStills> createState() => _WrappedStillsState();
}

class _WrappedStillsState extends State<WrappedStills> {
  late final _pages = PageController(initialPage: widget.clock.chapter);
  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final film = widget.film;
    return Column(children: [
      Expanded(
          child: PageView.builder(
        controller: _pages,
        allowImplicitScrolling: true,
        itemCount: film.chapters.length,
        onPageChanged: widget.clock.seek,
        itemBuilder: (context, index) {
          final chapter = film.chapters[index];
          final color = film.pageColorAt(chapter.stillAt);
          return ColoredBox(
              color: color,
              child: LayoutBuilder(builder: (context, box) {
                return Column(children: [
                  Expanded(
                      child: SizedBox.expand(
                          child: RepaintBoundary(
                              child: CustomPaint(
                                  painter: WrappedPicture(film,
                                      at: chapter.stillAt))))),
                  ConstrainedBox(
                      constraints: BoxConstraints(
                          maxHeight: math.max(0, box.maxHeight * .42)),
                      child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 8),
                          child: Text(chapter.sentence,
                              textAlign: TextAlign.center,
                              style: Paper.type(context, chapter.sentence, 20,
                                  color: color.computeLuminance() < .35
                                      ? Paper.cream
                                      : Paper.ink)))),
                ]);
              }));
        },
      )),
      PaperButton(context.l10nText('Play film'),
          height: math.max(52, 48 * widget.unit),
          press: widget.play,
          color: widget.ink,
          fill: Colors.transparent,
          icon: PhosphorIconsFill.play),
    ]);
  }
}
