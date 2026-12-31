import 'package:flutter/widgets.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

/// The film of one year: a pure function of time, so it can be paused, moved
/// back and forth, drawn as a still, and later drawn into a video.
///
/// Everything a screen may use is here; nothing else of the film's folder is
/// imported from outside.
abstract class WrappedFilm {
  WrappedYear get year;
  WrappedFilmOptions get options;

  /// Length in seconds. Always a whole number of bars up to the last page.
  double get seconds;

  /// The scenes this year has, in order. A scene without data is not in it.
  List<WrappedChapter> get chapters;

  /// Bars of music (four beats, 60 / 95.4 s each) before the last page opens.
  /// 21 in the original nine-chapter film.
  int get barsToLastPage;

  /// The soft sounds of this year, in order of time.
  List<WrappedCue> get cues;

  /// The few big beats that may also be felt, in seconds.
  List<double> get pulses;

  /// Draws the moment [t] (seconds) over the whole [size]. The page colour
  /// fills the screen; the drawing keeps clear of [WrappedFilmOptions.insets].
  void paint(Canvas canvas, Size size, double t);

  /// The moment before the first. The days of the year unwind from one place on
  /// the screen, [from], and at [k] 1 they are where `paint` has them at 0.
  void paintLead(Canvas canvas, Size size, Offset from, double k);

  /// The picture of the year: the finished vine, no name and no amount.
  void paintCover(Canvas canvas, Size size);

  /// The picture to share of one page: its still, which always says Totals.
  /// The last page is shared as the cover.
  void paintPage(Canvas canvas, Size size, WrappedChapter chapter);

  /// The page colour at the top of the screen, for status bar and buttons.
  Color pageColorAt(double t);
}

/// A year made ready to be drawn. The slow part (how every leaf swings) runs in
/// the background once per year; changing the options after that is instant.
abstract class WrappedFilmPlan {
  WrappedFilm film(WrappedFilmOptions options);
}

/// Implemented by `prepareWrappedFilm` in `film/film.dart`. Screens take it as a
/// parameter, so that tests can hand in a small stand-in.
typedef PrepareWrappedFilm = Future<WrappedFilmPlan> Function(WrappedYear year);

class WrappedFilmOptions {
  const WrappedFilmOptions({
    this.showAmounts = true,
    this.insets = EdgeInsets.zero,
  });

  /// Off: every birr amount leaves the picture, the counts of days stay.
  final bool showAmounts;

  /// Room for the status bar and the buttons above the drawing.
  final EdgeInsets insets;
}

enum WrappedScene {
  opening,
  firstWeek,
  run,
  months,
  biggestDay,
  smallestDay,
  categories,
  places,
  hour,
  person,
  people,
  shared,
  loans,
  accounts,
  fees,
  income,
  pay,
  stayed,
  lastPage,
}

class WrappedChapter {
  const WrappedChapter({
    required this.scene,
    required this.start,
    required this.end,
    required this.stillAt,
    required this.sentence,
  });

  final WrappedScene scene;

  /// Seconds, on the clock of [WrappedFilm.paint].
  final double start;
  final double end;

  /// The moment that shows the scene best, for the still pages.
  final double stillAt;

  /// What the scene says, for TalkBack and under the still page. Respects
  /// [WrappedFilmOptions.showAmounts].
  final String sentence;
}

enum WrappedCueKind { note, tick, smile }

/// One sound of the score, as in `mix.mjs` of the approved film.
class WrappedCue {
  const WrappedCue({
    required this.at,
    required this.kind,
    this.notes = const [],
    required this.level,
    this.pan = 0,
    this.alone,
  });

  /// Seconds.
  final double at;
  final WrappedCueKind kind;

  /// MIDI notes, only E flat, F, A flat, B flat and C.
  final List<int> notes;

  /// Place in the mix, in dB (`lu` in `mix.mjs`).
  final double level;

  /// -1 left to 1 right.
  final double pan;

  /// Fixed peak in dB instead of one that follows the music.
  final double? alone;
}
