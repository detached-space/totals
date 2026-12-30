import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_preferences.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';
import 'package:totals/providers/theme_provider.dart';

WrappedYear tinyYear() => WrappedYear(
    year: 2026,
    days: [WrappedDay(date: DateTime(2026, 12, 31), spent: 10)],
    biggestDayTo: const WrappedRecipient(name: 'Dawit'));

/// Records painted timestamps instead of relying on screenshots of moving marks.
class TestPlan implements WrappedFilmPlan {
  TestPlan(this.year, {this.count = 3});
  final int count;
  final WrappedYear year;
  final frames = <double>[];
  final lead = <double>[];
  WrappedFilmOptions? painted;
  final pages = <int>[];
  Size? size;
  @override
  WrappedFilm film(WrappedFilmOptions options) => _TestFilm(this, options);
}

class _TestFilm implements WrappedFilm {
  _TestFilm(this.plan, this.options);
  final TestPlan plan;
  @override
  final WrappedFilmOptions options;
  @override
  WrappedYear get year => plan.year;
  @override
  double get seconds => plan.count * 3.0;
  @override
  int get barsToLastPage => 12;
  @override
  List<WrappedCue> get cues => const [];
  @override
  List<double> get pulses => const [1, 4, 7];
  @override
  Color pageColorAt(double t) =>
      t < 3 ? const Color(0xff124335) : const Color(0xfffff9ed);
  @override
  List<WrappedChapter> get chapters => [
        for (var i = 0; i < plan.count; i++)
          WrappedChapter(
              scene: WrappedScene.values[i],
              start: 3.0 * i,
              end: 3.0 * i + 3,
              stillAt: 3.0 * i + 1.5,
              sentence: 'Chapter $i${options.showAmounts ? ' 10 birr' : ''}'),
      ];
  @override
  void paint(Canvas canvas, Size size, double t) {
    plan.frames.add(t);
    plan.painted = options;
    plan.size = size;
    canvas.drawColor(pageColorAt(t), BlendMode.src);
  }

  @override
  void paintLead(Canvas canvas, Size size, Offset from, double k) {
    plan.lead.add(k);
    plan.painted = options;
    plan.size = size;
    canvas.drawColor(pageColorAt(0), BlendMode.src);
  }

  @override
  void paintCover(Canvas canvas, Size size) {
    plan.painted = options;
    plan.size = size;
    canvas.drawColor(pageColorAt(0), BlendMode.src);
  }

  @override
  void paintPage(Canvas canvas, Size size, WrappedChapter chapter) {
    plan.pages.add(chapter.scene.index);
    paintCover(canvas, size);
  }
}

/// Position and focus can change independently from the test ticker.
class TestAudio implements WrappedAudio {
  final seeks = <double>[];
  bool playing = false;
  bool disposed = false;
  bool fails = false;
  double? report;
  @override
  VoidCallback? interrupted;
  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> play(double at) async {
    if (fails) throw StateError('unavailable');
    seeks.add(at);
    playing = true;
  }

  @override
  Future<double?> position() async => report;
  @override
  Future<void> dispose() async {
    disposed = true;
    playing = false;
  }
}

Future<WrappedPreferences> preferences({bool amharic = false}) async {
  SharedPreferences.setMockInitialValues(
      {'app_language': amharic ? 'am' : 'en'});
  return WrappedPreferences(await SharedPreferences.getInstance());
}

Widget host(Widget child,
    {bool reduced = false,
    bool accessible = false,
    bool dark = false,
    double zoom = 1,
    double scale = 1,
    EdgeInsets padding = const EdgeInsets.only(top: 24, bottom: 16),
    GlobalKey<ScaffoldMessengerState>? messenger,
    ThemeData? theme}) {
  return ChangeNotifierProvider<ThemeProvider>(
      key: UniqueKey(),
      create: (_) => ThemeProvider(),
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? (dark ? ThemeData.dark() : ThemeData.light()),
          scaffoldMessengerKey: messenger,
          builder: (context, navigator) {
            final data = MediaQuery.of(context);
            final size = data.size / zoom;
            return MediaQuery(
                data: data.copyWith(
                    disableAnimations: reduced,
                    accessibleNavigation: accessible,
                    padding: padding,
                    textScaler: TextScaler.linear(scale)),
                child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: size.width,
                    maxWidth: size.width,
                    minHeight: size.height,
                    maxHeight: size.height,
                    child: Transform.scale(
                        scale: zoom,
                        alignment: Alignment.topLeft,
                        child: navigator)));
          },
          home: child));
}

void phone(WidgetTester tester, [Size size = const Size(390, 844)]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}
