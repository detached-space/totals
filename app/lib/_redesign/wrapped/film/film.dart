import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart'
    show visibleForTesting, LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

import 'ink.dart';
import 'motion.dart';
import 'plant.dart';
import 'shot.dart';
import 'wrapped_film.dart';

part 'alphabet.dart';
part 'art.dart';
part 'scale.dart';
part 'script.dart';
part 'staging.dart';
part 'opening.dart';
part 'camera.dart';
part 'leaves.dart';
part 'names.dart';
part 'pen.dart';
part 'outside.dart';
part 'spacing.dart';
part 'loans.dart';
part 'flowers.dart';
part 'drawing.dart';
part 'preload.dart';
part 'vine.dart';
part 'words.dart';
part 'counters.dart';
part 'lettering.dart';
part 'score.dart';
part 'reel.dart';
part 'copy.dart';
part 'accents.dart';
part 'flight.dart';
part 'labels.dart';
part 'passages.dart';
part 'detail.dart';
part 'smallest.dart';
part 'cutouts.dart';
part 'nesting.dart';
part 'categories.dart';
part 'scroll.dart';
part 'places.dart';
part 'clock_flower.dart';
part 'hour.dart';
part 'sprigs.dart';
part 'decorous.dart';
part 'handwriting.dart';
part 'signatures.dart';
part 'people.dart';
part 'clovers.dart';
part 'meadow.dart';
part 'roots.dart';
part 'root_paths.dart';
part 'earth.dart';
part 'fees.dart';
part 'pay.dart';
part 'regrow.dart';

/// Simulates the springs once, off the UI thread. No canvas objects cross isolates.
Future<WrappedFilmPlan> prepareWrappedFilm(WrappedYear year) async {
  _registerDecorous();
  final story = await Isolate.run(() => _Story(year));
  final plan = _Plan(story, year);
  await plan.art.prepare();
  return plan;
}

class _Plan implements WrappedFilmPlan {
  _Plan(this.story, this.year);
  final _Story story;
  final WrappedYear year;
  late final _Art art = _Art(story);
  @override
  WrappedFilm film(WrappedFilmOptions options) => _Film(this, options);
}

class _Film implements WrappedFilm {
  _Film(this.plan, this.options) : art = plan.art;
  final _Art art;
  final _Plan plan;
  _Story get story => plan.story;
  @override
  final WrappedFilmOptions options;
  @override
  WrappedYear get year => plan.year;
  @override
  late final List<WrappedChapter> chapters = story.reel.chapters(options.showAmounts);
  @override
  int get barsToLastPage => story.reel.bars;
  @override
  double get seconds => story.reel.seconds;
  @override
  List<WrappedCue> get cues => story.cues;
  @override
  List<double> get pulses => story.pulses;
  @override
  Color pageColorAt(double t) => story.topAt(t);
  @override
  void paint(Canvas canvas, Size size, double t) =>
      _draw(canvas, size, clamp(t, 0, seconds), false);
  @override
  void paintLead(Canvas canvas, Size size, Offset from, double k) =>
      _draw(canvas, size, 0, false, lead: (from, k));
  @override
  void paintCover(Canvas canvas, Size size) => _draw(canvas, size, seconds, true);
  @override
  void paintPage(Canvas canvas, Size size, WrappedChapter chapter) =>
      chapter.scene == WrappedScene.lastPage
          ? paintCover(canvas, size)
          : _draw(canvas, size, chapter.stillAt, false, signed: true);
  void _draw(Canvas canvas, Size size, double t, bool cover,
      {bool signed = false, (Offset, double)? lead}) {
    final e = options.insets;
    final w = size.width - (cover ? 0 : e.horizontal), h = size.height - (cover ? 0 : e.vertical);
    final scale = math.min(w / 540, h / 960);
    if (scale <= 0) return;
    final x = (w - 540 * scale) / 2 + (cover ? 0 : e.left),
        y = (h - 960 * scale) / 2 + (cover ? 0 : e.top);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(x, y);
    canvas.scale(scale);
    final cut = story.reel.at(t);
    final frame = _Frame(
        art,
        canvas,
        story.reel.sourceTime(cut, t),
        options.showAmounts && !signed && !cover,
        cover,
        Rect.fromLTWH(-x / scale, -y / scale, size.width / scale, size.height / scale),
        signed: signed);
    frame.probe = probe;
    if (lead case (final from, final k)?) {
      frame.lead = (((from.dx - x) / scale, (from.dy - y) / scale), clamp(k));
    }
    frame.play(cut, t);
    canvas.restore();
    calls = frame.calls;
    shapes = frame.shapes;
  }

  int calls = 0, shapes = 0;
  FilmProbe? probe;
}

/// Optional observations of the actual draw pass for offline frame checks.
@visibleForTesting
abstract interface class FilmProbe {
  void camera(double scale, double x, double y, double degrees);
  void mark(String kind, int i, P center, double turn, double length, double width, Color color);
  void word(String v, Rect box, Color color);
}

@visibleForTesting
void wrappedObserve(WrappedFilm film, FilmProbe? probe) => (film as _Film).probe = probe;

@visibleForTesting
({
  List<double> heights,
  List<(String, String, double, double)> legend,
  List<double> dates,
  List<double> lengths,
  List<P> origins,
  NameVine? nameVine,
  List<NameLeaf> nameLeaves
}) wrappedLayout(WrappedFilm film) {
  final a = (film as _Film).plan.art, s = a.s;
  return (
    heights: [for (final m in s.field.stems) m.h],
    legend: a.legend,
    dates: [
      for (final d in a.dates)
        if (d != null) d.size
    ],
    lengths: [for (final d in s.days) d.len],
    origins: [for (final g in s.pages.values) g.mid(g.t0)],
    nameVine: s.writing?.vine,
    nameLeaves: s.writing?.leaves ?? const []
  );
}

/// The petals of the page about the time of day, from the back to the front.
@visibleForTesting
List<({int hour, int days, double length, bool main})> wrappedPetals(WrappedFilm film) => [
      for (final p in (film as _Film).story.clockFlower.layers)
        (hour: p.hour, days: p.days, length: p.length, main: p.isMain)
    ];

@visibleForTesting
int wrappedShapeCount(WrappedFilm film) => (film as _Film).shapes;

@visibleForTesting
int wrappedDrawCalls(WrappedFilm film) => (film as _Film).calls;

@visibleForTesting
List<double> wrappedCoordinates(WrappedFilm film, double t) {
  final s = (film as _Film).story;
  final c = s.camera.state(t);
  final values = [c.$1, c.$2, c.$3, c.$4];
  for (final p in s.pages.values) {
    final m = p.mid(t);
    values.addAll([m.$1, m.$2, p.size(t)]);
    if (t >= p.t0 && t < p.t1) {
      for (final e in p.edge(t)) {
        values.addAll([e.$1, e.$2]);
      }
    }
  }
  if (t < 4.41) {
    for (final q in s.opening.dots) {
      final a = s.opening.pose(q, t);
      values.addAll([a.$1.$1, a.$1.$2, a.$2, a.$3]);
    }
    if (t >= s.opening.start) {
      final (p, a, x, y) = s.opening.drop(t);
      values.addAll([p.$1, p.$2, a, x, y]);
    }
  } else {
    for (var m = 0; m < s.months.length; m++) {
      values.add(s.slide(m, t));
    }
    for (final d in s.days) {
      if (d.quiet) {
        final p = s.foot(d, t);
        values.addAll([p.$1, p.$2, s.dotSize(d, t)]);
      } else {
        final p = s.marks[d.i]!.pose(t);
        values.addAll([p.$1.$1, p.$1.$2, p.$2, p.$3, p.$4]);
      }
    }
  }
  for (final d in s.examples) {
    if (t >= s.rolls[d.i] && t < (d.quiet ? r3(_hit + .95) : s.run.sprout[d.i])) {
      final (p, a, x, y) = _rolling(s, d, t);
      values.addAll([p.$1, p.$2, a, x, y]);
    }
  }
  if (t >= _drop - .05 && t < _full + .4) {
    for (final d in s.days.skip(7)) {
      final ts = s.run.sprout[d.i];
      if (t < s.comes(d) || t >= (s.hidden(d) ? s.gone(d) : r3(d.quiet ? ts - .5 / 60 : ts + .1))) {
        continue;
      }
      final (p, v) = s.early(d, t);
      values.addAll([p.$1, p.$2, v]);
    }
  }
  for (final l in s.loans) {
    if (t < l.lent - .24) continue;
    final p = l.mid(t);
    values.addAll([p.$1, p.$2, l.spin(t), l.size(t) * l.tight(t)]);
    if (t >= l.go - (l.first ? 0 : .12)) {
      final b = l.where(t), v = l.squash(t);
      values.addAll([b.$1, b.$2, v.$1, v.$2]);
    }
  }
  for (final f in s.flowers) {
    if (t < f.open) continue;
    values.addAll([f.center.$1, f.center.$2, f.size(t), f.turn(t)]);
    for (final p in adey(f.radius, f.day.i)) {
      final u = (p.$2 > 180 ? p.$2 - 360 : p.$2).abs() / 180;
      values.addAll([f.fan(t, u), math.max(.001, step(t - f.open - u * .045, 3, .5))]);
    }
  }
  return values;
}

@visibleForTesting
List<(String, List<double>)> wrappedHeadlines(WrappedFilm film) {
  final art = (film as _Film).plan.art;
  final result = <(String, List<double>)>[];
  final seen = <String>{};
  for (var i = 0; i / 4 <= film.seconds; i++) {
    final recorder = PictureRecorder();
    final frame =
        _Frame(art, Canvas(recorder), i / 4, true, false, const Rect.fromLTWH(0, 0, 540, 960));
    frame.onHeadline = (text, at) {
      if (seen.add('$text $at')) result.add((text, at));
    };
    frame.words();
    recorder.endRecording().dispose();
  }
  return result;
}

/// Counts the marks with geometry on the finished page independently of the captions.
@visibleForTesting
({int leaves, int quiet, int unknown, int named, int rings, int back, int blooms}) wrappedMarks(
    WrappedFilm film) {
  final s = (film as _Film).story;
  final t = s.script.duration;
  final leaves = s.marks.values.where((m) => m.pose(t).$4 > .005);
  final dots = s.days.where((d) => d.quiet && s.dotSize(d, t) > .005);
  return (
    leaves: leaves.length,
    quiet: dots.where((d) => s.quietIndex.containsKey(d.i)).length,
    unknown: dots.where((d) => !s.quietIndex.containsKey(d.i)).length,
    named: leaves.where((m) => m.flight != null).length,
    rings: s.loans.where((r) => r.lent <= t && r.size(t) > .005).length,
    back: s.loans.where((r) => r.back <= t && r.squash(t).$1 > .005).length,
    blooms: s.flowers.where((f) => f.size(t) > .005).length,
  );
}
