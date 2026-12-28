import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/home_page.dart';
import 'package:totals/_redesign/screens/settings_page.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_covers.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_intro.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_controls.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_end.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_player.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_route.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_share.dart';
import 'package:totals/_redesign/wrapped/sound/qoa.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';
import 'package:totals/models/summary_models.dart';
import 'package:totals/providers/transaction_provider.dart';

import '../film/long_year.dart';
import '../player/fixture.dart';
import '../support/odd_years.dart';
import 'fixture.dart';

class _Loaded extends TransactionProvider {
  @override
  List<AccountSummary> get accountSummaries => [
        AccountSummary(
            bankId: 1,
            accountNumber: '001',
            accountHolderName: 'Personal',
            totalTransactions: 312,
            totalCredit: 684200,
            totalDebit: 561900,
            settledBalance: 122300,
            balance: 122300,
            pendingCredit: 0)
      ];
  @override
  String get monthlyInsight => 'You spent less this month than last month.';
  @override
  int get dataVersion => 1;
  @override
  Future<void> ensureDataLoaded() async {}
}

Future<void> _fonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in manifest) {
    final loader = FontLoader(family['family']);
    for (final font in family['fonts']) {
      loader.addFont(rootBundle.load(font['asset']));
    }
    await loader.load();
  }
  final body = FontLoader('LocalScreenText');
  for (final name in ['ebrima', 'ebrimabd']) {
    body.addFont(File('C:/Windows/Fonts/$name.ttf')
        .readAsBytes()
        .then(ByteData.sublistView));
  }
  await body.load();
}

void main() {
  final folder = Platform.environment['WRAPPED_SHOTS'];
  if (folder == null || folder.isEmpty) return;
  testWidgets('The nineteen chapters and both doors',
      (tester) => _longSheet(tester, folder));
  testWidgets('Wrapped player and share sheets',
      (tester) => _playerSheets(tester, folder));
  testWidgets('Wrapped screens with the sample year', (tester) async {
    phone(tester);
    dotenv.loadFromString(
        envString: 'SHARED_EXPENSES_URL=https://offline.invalid');
    final year = sampleYear();
    final plan = (await tester.runAsync(() async {
      await _fonts();
      return prepareWrappedFilm(year);
    }))!;
    final source = TestSource(year: year);
    final library = source.library(plan: plan);
    final prefs = await preferences();
    final frame = GlobalKey();

    Future<void> show(Widget child,
        {bool dark = false,
        bool reduced = false,
        bool am = false,
        Size size = const Size(390, 844),
        double scale = 1,
        double zoom = .9}) async {
      tester.view.physicalSize = size;
      await preferences(amharic: am);
      final theme = ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          useMaterial3: true,
          fontFamily: 'LocalScreenText');
      await tester.pumpWidget(RepaintBoundary(
          key: frame,
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<TransactionProvider>(
                  create: (_) => _Loaded()),
              Provider<WrappedLibrary>.value(value: library),
            ],
            child: host(child,
                theme: theme, zoom: zoom, scale: scale, reduced: reduced),
          )));
      await tester.pump();
    }

    Future<void> shot(String name) async {
      final boundary =
          frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await Directory(folder).create(recursive: true);
        await File('$folder/$name.png')
            .writeAsBytes(Uint8List.sublistView(bytes!));
      });
    }

    await show(const RedesignHomePage());
    await tester.pumpAndSettle();
    expect(find.text('Your 2026 is ready'), findsOneWidget);
    await shot('01-home');
    await show(const RedesignHomePage(), dark: true);
    await tester.pumpAndSettle();
    expect(find.text('Your 2026 is ready'), findsOneWidget);
    await shot('17-dark-home');
    await show(const RedesignSettingsPage(), dark: true);
    await tester.pumpAndSettle();
    expect(find.text('Your 2026'), findsOneWidget);
    await shot('18-you');
    WrappedIntro intro({PrepareAudio? soundtrack}) => WrappedIntro(
        year: year,
        history: library.season.history(4),
        source: source,
        prepare: library.prepare,
        soundtrack: soundtrack ?? library.soundtrack,
        preferences: prefs,
        initialPlan: plan);

    await show(intro());
    await tester.pumpAndSettle();
    await shot('02-question');
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    await shot('03-answered');
    final press =
        await tester.startGesture(tester.getCenter(find.text('Watch')));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    await shot('13-pressed');
    await press.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    await shot('14-opening');
    await tester.pump(const Duration(milliseconds: 90));
    await shot('15-opening');
    await tester.pump(const Duration(milliseconds: 80));
    await shot('16-opening');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byType(WrappedPlayer), findsOneWidget);
    final loading = Completer<WrappedAudio?>();
    source.hasQuestion = false;
    await show(intro(soundtrack: (_) => loading.future), dark: true, am: true);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byType(TextButton).last);
    await tester.pump();
    expect(find.text('በመዘጋጀት ላይ'), findsOneWidget);
    await shot('04-preparing');
    loading.complete(null);
    await tester.pump();
    final english = Completer<WrappedAudio?>();
    await show(intro(soundtrack: (_) => english.future));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Watch'));
    await tester.pump();
    expect(find.text('Getting ready'), findsOneWidget);
    await shot('19-getting-ready');
    english.complete(null);
    await tester.pump();
    await show(
        WrappedPlayer(plan: plan, preferences: prefs, audio: TestAudio()),
        reduced: true);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1000);
    await tester.pumpAndSettle();
    await shot('20-stills');

    for (final size in [
      const Size(390, 844),
      const Size(360, 640),
      const Size(320, 568)
    ]) {
      final compact = size.width == 320;
      await show(
          WrappedPlayer(plan: plan, preferences: prefs, audio: TestAudio()),
          size: size,
          dark: size.width == 360,
          scale: compact ? 2 : 1,
          am: compact,
          zoom: compact ? 1.5 : .9);
      if (size.width == 390) {
        await tester.pump(const Duration(milliseconds: 1500));
        await shot('05-green');
        await tester.pump(const Duration(milliseconds: 17300));
        await shot('06-cream');
      }
      await tester.pump(const Duration(seconds: 60));
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pumpAndSettle();
      expect(
          find.text(compact ? 'እንደገና ይመልከቱ' : 'Watch again'), findsOneWidget);
      if (!compact) {
        expect(tester.getSize(find.byType(WrappedEnd)).height, closeTo(157, 3));
      }
      await shot(compact
          ? '12-small-end'
          : size.width == 360
              ? '08-dark-end'
              : '07-end');
    }

    source.hasQuestion = true;
    await show(intro(), dark: true, am: true);
    await tester.pumpAndSettle();
    await shot('09-amharic');
    await show(intro(), size: const Size(440, 1000));
    await tester.pumpAndSettle();
    await shot('10-tall');
    await show(intro(),
        size: const Size(320, 568), scale: 2, zoom: 1, am: true, dark: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ይመልከቱ'));
    await tester.pumpAndSettle();
    await shot('11-small-question');
    await tester.runAsync(() async {
      final film = plan.film(const WrappedFilmOptions());
      final png = await wrappedPagePng(plan, film.chapters.length - 1);
      final header = ByteData.sublistView(png);
      expect(header.getUint32(16), 1080);
      expect(header.getUint32(20), 1920);
      await File('$folder/21-share.png').writeAsBytes(png);
      // The on-screen legend names a person. Nothing printed there may leak
      // into the picture sent to another app.
      final renamed = await prepareWrappedFilm(WrappedYear(
          year: year.year,
          days: year.days,
          stillOwed: year.stillOwed,
          loans: year.loans,
          paydays: year.paydays,
          biggestDayTo: const WrappedRecipient(name: 'Selam'),
          person: WrappedPerson(name: 'Marta', paid: year.person!.paid)));
      final privatePng =
          await wrappedPagePng(renamed, film.chapters.length - 1);
      expect(listEquals(png, privatePng), isTrue);
      final wav = File('$folder/sample-score.wav');
      try {
        expect(film.cues, isNotEmpty);
        await writeWrappedAudio(wav, film);
        expect(
            await wav.length(), 44 + 4 * (film.seconds * sampleRate).round());
      } finally {
        if (await wav.exists()) await wav.delete();
      }
    });
  });
}

Future<void> _playerSheets(WidgetTester tester, String folder) async {
  phone(tester);
  dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://offline.invalid');
  final year = sampleYear();
  final plan = (await tester.runAsync(() async {
    await _fonts();
    await Directory(folder).create(recursive: true);
    return prepareWrappedFilm(year);
  }))!;
  final library = TestSource(year: year).library(plan: plan);
  const large = Size(390, 844);
  final frame = GlobalKey();
  final player = _Sheet(1990, 1567);
  final shared = _Sheet(1950, 1374);

  Future<TestAudio> show(
      {Size size = large, bool am = false, bool home = false}) async {
    tester.view.physicalSize = size;
    final audio = TestAudio();
    final prefs = await preferences(amharic: am);
    final film = WrappedPlayer(plan: plan, preferences: prefs, audio: audio);
    await tester.pumpWidget(RepaintBoundary(
      key: frame,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<TransactionProvider>(create: (_) => _Loaded()),
          Provider<WrappedLibrary>.value(value: library),
        ],
        child: host(home ? const RedesignHomePage() : film,
            theme: ThemeData(useMaterial3: true, fontFamily: 'LocalScreenText'),
            padding: size == large
                ? const EdgeInsets.only(top: 47, bottom: 24)
                : const EdgeInsets.only(top: 24, bottom: 16),
            zoom: .9),
      ),
    ));
    if (home) {
      await tester.pumpAndSettle();
      final nav = Navigator.of(tester.element(find.text('Your 2026 is ready')));
      nav.push(WrappedPlayerRoute(builder: (_) => film));
      await tester.pump();
    }
    await tester.pump();
    return audio;
  }

  Future<void> shot(int index) async {
    final boundary =
        frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final width = index < 6 ? 320.0 : boundary.size.width;
      final left =
          index < 6 ? 10.0 + index * 330 : [445.0, 785.0, 1165.0][index - 6];
      player.add(image, Offset(left, index < 6 ? 10 : 713), width);
    });
  }

  const cream = Duration(milliseconds: 18800);
  const middle = Offset(195, 422);
  final audio = await show();
  await tester.pump(cream);
  await shot(0);
  await tester.pump(const Duration(milliseconds: 22300));
  await shot(1);
  await tester.tapAt(middle);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 230));
  await shot(2);
  audio.interrupted!();
  await tester.pumpAndSettle();
  await shot(3);
  await show(home: true);
  await tester.pump(cream);
  final drag = await tester.startGesture(middle);
  await drag.moveBy(const Offset(0, 211));
  await tester.pump();
  await shot(4);
  await drag.up();
  await tester.pumpAndSettle();
  for (final am in [false, true]) {
    await show(am: am);
    await tester.pump(const Duration(seconds: 60));
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pumpAndSettle();
    expect(find.text(am ? 'እንደገና ይመልከቱ' : 'Watch again'), findsOneWidget);
    await shot(am ? 8 : 5);
  }
  await show(size: const Size(320, 568));
  await tester.pump(cream);
  await shot(6);
  await show(size: const Size(360, 640));
  await tester.pump(cream);
  await shot(7);
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(() async {
    await player.save('$folder/player.png');
    final chapters = plan.film(const WrappedFilmOptions()).chapters;
    expect(chapters, hasLength(9));
    for (var i = 0; i < chapters.length; i++) {
      final codec =
          await ui.instantiateImageCodec(await wrappedPagePng(plan, i));
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      expect(Size(image.width.toDouble(), image.height.toDouble()),
          const Size(1080, 1920));
      shared.add(image, Offset(10.0 + i % 5 * 388, 10.0 + i ~/ 5 * 682), 378);
    }
    await shared.save('$folder/shared.png');
  });
}

class _Sheet {
  _Sheet(this.width, this.height) {
    canvas.drawColor(const Color(0xff282c29), BlendMode.src);
  }
  final int width, height;
  final recorder = ui.PictureRecorder();
  late final canvas = Canvas(recorder);

  void add(ui.Image image, Offset at, double width) {
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        at & Size(width, width * image.height / image.width),
        Paint()..filterQuality = FilterQuality.high);
    image.dispose();
  }

  Future<void> save(String path) async {
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File(path).writeAsBytes(Uint8List.sublistView(bytes!));
  }
}

Future<void> _longSheet(WidgetTester tester, String folder) async {
  phone(tester);
  dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://offline.invalid');
  final source = TestSource(year: longYear())..hasQuestion = false;
  final frame = GlobalKey();
  final result = _Sheet(1998, 1712);
  final prefs = await preferences();
  late WrappedFilmPlan plan;
  late WrappedLibrary library;
  await tester.runAsync(() async {
    await _fonts();
    await Directory(folder).create(recursive: true);
    final scratch = await Directory(folder).createTemp('covers-');
    try {
      WrappedLibrary start() => WrappedLibrary(
            source: source,
            prepare: prepareWrappedFilm,
            profile: () async => 4,
            season: source.library().season,
            covers: WrappedCovers(directory: () async => scratch),
          );
      final watch = Stopwatch()..start();
      final first = start();
      final cold = first.covers.slot(4, 2026);
      await cold.restore();
      var shown = 0;
      cold.addListener(() {
        if (cold.value != null) shown = watch.elapsedMicroseconds;
      });
      await first.check(cold, () => true);
      final saved = watch.elapsedMicroseconds;
      cold.invalidate();
      watch.reset();
      library = start();
      final slot = library.covers.slot(4, 2026);
      await slot.restore();
      final warm = watch.elapsedMicroseconds;
      expect(slot.value, isNotNull);
      await library.check(slot, () => true);
      expect(source.loads, 1);
      watch.reset();
      final year = await library.open(slot);
      plan = await library.prepare(year!);
      final film = plan.film(const WrappedFilmOptions(showAmounts: false));
      final ready = watch.elapsedMicroseconds;
      expect(film.chapters, hasLength(19));
      final file = File('${scratch.path}/mix.wav');
      await writeWrappedAudio(file, film);
      final sound = watch.elapsedMicroseconds;
      expect(await file.length(), 44 + (film.seconds * sampleRate).round() * 4);
      debugPrint(
          'RESULT long sample us: cold $shown, saved $saved, kept $warm, film $ready, WAV $sound');
    } finally {
      await scratch.delete(recursive: true);
    }
  });

  const large = Size(390, 844);
  final loading = Completer<WrappedAudio?>();
  Future<void> show(Widget child,
      {Size size = large, bool dark = false}) async {
    tester.view.physicalSize = size;
    await tester.pumpWidget(RepaintBoundary(
      key: frame,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<TransactionProvider>(create: (_) => _Loaded()),
          Provider<WrappedLibrary>.value(value: library),
        ],
        child: host(child,
            theme: ThemeData(
                brightness: dark ? Brightness.dark : Brightness.light,
                useMaterial3: true,
                fontFamily: 'LocalScreenText'),
            padding: size == large
                ? const EdgeInsets.only(top: 47, bottom: 24)
                : const EdgeInsets.only(top: 24, bottom: 16),
            zoom: .9),
      ),
    ));
    await tester.pump();
  }

  Future<void> shot(int i) async {
    final boundary =
        frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final w = boundary.size.width;
      result.add(
          image, Offset(8 + 398 * (i % 5) + (390 - w) / 2, i < 5 ? 8 : 860), w);
    });
  }

  Widget player() =>
      WrappedPlayer(plan: plan, preferences: prefs, audio: TestAudio());
  Future<void> page(WrappedScene scene, int index) async {
    final clock =
        tester.widget<WrappedControls>(find.byType(WrappedControls)).clock;
    final target = clock.film.chapters.singleWhere((c) => c.scene == scene);
    await tester.pump(
        Duration(microseconds: ((target.stillAt - clock.time) * 1e6).round()));
    expect(clock.film.chapters[clock.chapter].scene, scene);
    await shot(index);
  }

  await show(player());
  await page(WrappedScene.categories, 0);
  await page(WrappedScene.places, 1);
  await page(WrappedScene.hour, 2);
  await page(WrappedScene.people, 3);
  await tester.pump(const Duration(seconds: 140));
  await tester.pump(const Duration(milliseconds: 2500));
  await tester.pumpAndSettle();
  expect(find.byType(WrappedEnd), findsOneWidget);
  await shot(4);
  await show(player(), size: const Size(320, 568));
  await page(WrappedScene.categories, 5);
  await show(player(), size: const Size(360, 640));
  await page(WrappedScene.places, 6);
  for (final dark in [false, true]) {
    await show(const RedesignHomePage(), dark: dark);
    await tester.pumpAndSettle();
    expect(find.text('Your 2026 is ready'), findsOneWidget);
    await shot(dark ? 8 : 7);
  }
  await show(WrappedIntro(
    year: source.year,
    history: library.season.history(4),
    cover: library.covers.slot(4, 2026).value,
    source: source,
    prepare: library.prepare,
    initialPlan: plan,
    soundtrack: (_) => loading.future,
    preferences: prefs,
  ));
  await tester.tap(find.text('Watch'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  expect(find.text('Getting ready'), findsOneWidget);
  await shot(9);
  await tester.pumpWidget(const SizedBox());
  loading.complete(null);
  await tester.pump();
  await tester.runAsync(() => result.save('$folder/long.png'));
}
