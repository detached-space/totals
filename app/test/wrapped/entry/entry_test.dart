import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_cover.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_intro.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_preview.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_thumbnail.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/look/paper.dart';
import 'package:totals/_redesign/wrapped/sound/wrapped_audio.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_player.dart';

import '../player/fixture.dart';
import 'fixture.dart';

class _PendingSource extends TestSource {
  final loaded = Completer<void>();
  @override
  Future<WrappedYear?> load(int edition) async {
    await loaded.future;
    return tinyYear();
  }
}

Widget doors(WrappedLibrary library) => Scaffold(
        body: SingleChildScrollView(
            child: Column(children: [
      for (final home in [true, false])
        WrappedDoor(library: library, home: home, year: 2026),
    ])));

void main() {
  for (final question in [true, false]) {
    testWidgets(
        'a kept vine opens before data, film and sound, question=$question',
        (tester) async {
      phone(tester);
      await preferences();
      final source = _PendingSource()..hasQuestion = question;
      final plan = Completer<WrappedFilmPlan>();
      final mix = Completer<WrappedAudio?>();
      final order = <String>[];
      final library = WrappedLibrary(
        source: source,
        season: source.library().season,
        profile: () async => 4,
        prepare: (_) {
          order.add('film');
          return plan.future;
        },
        soundtrack: (_) {
          order.add('sound');
          return mix.future;
        },
      );
      final slot = library.covers.slot(4, 2026);
      await tester.runAsync(
          () async => slot.replace(await wrappedThumbnail(tinyYear()), 1));
      await tester.pumpWidget(host(doors(library), reduced: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Your 2026'));
      await tester.pumpAndSettle();
      final still = tester.widget<WrappedCover>(find.byType(WrappedCover));
      expect(still.image!.isCloneOf(slot.value!), isTrue);
      expect(still.film, isNull);
      expect(order, isEmpty);
      await tester.tap(find.text('Watch'));
      await tester.pump();
      expect(find.text('Getting ready'), findsOneWidget);
      source.loaded.complete();
      await tester.pump();
      await tester.pump();
      expect(order, ['film']);
      plan.complete(TestPlan(tinyYear()));
      await tester.pump();
      expect(order, ['film', 'sound']);
      expect(find.byType(WrappedPlayer), findsNothing);
      mix.complete(TestAudio());
      await tester.pumpAndSettle();
      if (question) {
        expect(find.byType(WrappedPlayer), findsNothing);
        await tester.tap(find.text('Yes'));
        await tester.pumpAndSettle();
        expect(find.byType(WrappedPlayer), findsNothing);
        await tester.tap(find.text('Watch'));
        await tester.pumpAndSettle();
      }
      expect(find.byType(WrappedPlayer), findsOneWidget);
      expect(find.text('Play film'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'closing after an early Watch releases the late mix without playback',
      (tester) async {
    phone(tester);
    final prefs = await preferences();
    final source = TestSource(year: tinyYear())..hasQuestion = false;
    final library = source.library();
    final pending = Completer<WrappedAudio?>();
    await tester.pumpWidget(host(WrappedIntro(
      year: source.year,
      history: library.season.history(4),
      source: source,
      prepare: library.prepare,
      preferences: prefs,
      soundtrack: (_) => pending.future,
    )));
    await tester.pump();
    await tester.tap(find.text('Watch'));
    await tester.pump();
    expect(find.text('Getting ready'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final lateAudio = TestAudio();
    pending.complete(lateAudio);
    await tester.pump();
    expect(lateAudio.disposed, isTrue);
    expect(await library.season.history(4).watched, isFalse);
  });

  test('preview follows QA and debug, never stable profile or release', () {
    expect(wrappedPreview(requested: false, flavor: null), isFalse);
    expect(
        wrappedPreview(debug: true, flavor: 'stable', testing: false), isTrue);
    expect(wrappedPreview(debug: false, flavor: 'qa'), isTrue);
    expect(wrappedPreview(debug: false, flavor: 'stable', requested: true),
        isFalse);
    expect(wrappedPreview(debug: false, flavor: 'stable'), isFalse);
    expect(wrappedPreview(debug: false, flavor: null, requested: true), isTrue);
  });

  testWidgets('Watch nudges the question and stays pinned as it folds away',
      (tester) async {
    phone(tester);
    for (final reduced in [false, true]) {
      await preferences();
      final source = TestSource(year: tinyYear());
      await tester.pumpWidget(host(doors(source.library()), reduced: reduced));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Your 2026 is ready'));
      await tester.pumpAndSettle();
      final prompt = find.text('Was this spending?');
      final original = tester.getCenter(prompt);
      final watch = find.text('Watch');
      final button = tester.getCenter(watch);
      expect(button.dy, greaterThan(760));
      await tester.tap(watch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 65));
      expect((tester.getCenter(prompt).dx - original.dx).abs(),
          closeTo(reduced ? 0 : 5, .1));
      expect(source.answers, isEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(watch), button);
      expect(prompt, findsNothing);
      await tester.tap(watch);
      await tester.pump();
      if (!reduced) {
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(WrappedPlayer), findsNothing);
        await tester.pump(const Duration(milliseconds: 320));
      }
      await tester.pump();
      expect(find.byType(WrappedPlayer), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
      'backgrounding during the opening cancels navigation until a new tap',
      (tester) async {
    phone(tester);
    final prefs = await preferences();
    final source = TestSource(year: tinyYear())..hasQuestion = false;
    final library = source.library();
    final audio = TestAudio();
    await tester.pumpWidget(host(WrappedIntro(
      year: source.year!,
      history: library.season.history(4),
      source: source,
      prepare: library.prepare,
      preferences: prefs,
      soundtrack: (_) async => audio,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(audio.playing, isFalse);
    expect(await library.season.history(4).watched, isFalse);
    await tester.tap(find.text('Watch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.byType(WrappedPlayer), findsOneWidget);
    expect(tester.widget<WrappedPlayer>(find.byType(WrappedPlayer)).audio,
        same(audio));
    expect(audio.disposed, isFalse);
    expect(find.byTooltip('Hide amounts'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 20));
    expect(audio.seeks, [0.0]);
    expect(audio.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(audio.disposed, isTrue);
  });

  testWidgets('a second open cannot race a profile lookup from the other tab',
      (tester) async {
    phone(tester);
    await preferences();
    final source = TestSource(year: tinyYear());
    final original = source.library();
    final lookup = Completer<int?>();
    var taps = 0;
    var tapped = false;
    final library = WrappedLibrary(
        source: source,
        prepare: original.prepare,
        profile: () async {
          if (!tapped) return 4;
          taps++;
          return lookup.future;
        },
        season: original.season,
        soundtrack: original.soundtrack);
    await tester.pumpWidget(host(doors(library)));
    await tester.pumpAndSettle();
    tapped = true;
    await tester.tap(find.text('Your 2026'));
    await tester.tap(find.text('Your 2026 is ready'));
    await tester.pump();
    expect(taps, 1);
    lookup.complete(4);
    await tester.pumpAndSettle();
    expect(source.questions, 1);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(WrappedIntro), findsNothing);
  });

  testWidgets('a profile change while loading cannot reveal the last cover',
      (tester) async {
    await preferences();
    var profile = 4;
    final source = _PendingSource();
    final original = source.library();
    final library = WrappedLibrary(
        source: source,
        prepare: original.prepare,
        profile: () async => profile,
        season: original.season);
    await tester.pumpWidget(host(doors(library)));
    await tester.pump();
    profile = 5;
    source.loaded.complete();
    await tester.pumpAndSettle();
    expect(source.prepared, isEmpty);
    expect(find.byType(WrappedCover), findsNothing);
  });

  testWidgets('a reload under another route reads only the latest version',
      (tester) async {
    await preferences();
    final current = ValueNotifier(TestSource(year: tinyYear()).library());
    addTearDown(current.dispose);
    await tester.pumpWidget(host(ValueListenableBuilder<WrappedLibrary>(
        valueListenable: current,
        builder: (_, library, __) => doors(library))));
    await tester.pumpAndSettle();
    final nav = Navigator.of(tester.element(find.text('Your 2026')));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    final discarded = TestSource(year: tinyYear());
    current.value = discarded.library();
    await tester.pumpAndSettle();
    final latest = TestSource(year: tinyYear());
    current.value = latest.library();
    await tester.pumpAndSettle();
    expect(discarded.loads, 0);
    expect(latest.loads, 0);
    nav.pop();
    await tester.pumpAndSettle();
    expect(discarded.prepared, isEmpty);
    expect(latest.loads, 1);
    expect(latest.prepared, isEmpty);
    expect(find.byType(WrappedCover), findsNWidgets(2));
  });

  for (final taps in [2, 3]) {
    testWidgets(
        'rapidly switching names $taps times prepares only the final choice',
        (tester) async {
      phone(tester);
      final source = TestSource(year: tinyYear())..hasQuestion = false;
      final prefs = await preferences();
      final pending = Completer<WrappedFilmPlan>();
      final mixed = <WrappedYear>[];
      await tester.pumpWidget(host(WrappedIntro(
          year: source.year,
          history: source.library().season.history(4),
          source: source,
          preferences: prefs,
          prepare: (year) async {
            source.prepared.add(year);
            if (source.prepared.length == 1) return pending.future;
            return TestPlan(year);
          },
          soundtrack: (film) async {
            mixed.add(film.year);
            return null;
          })));
      for (var i = 0; i < taps; i++) {
        await tester.tap(find.text('Show names'));
        await tester.pump();
      }
      expect(source.prepared, hasLength(1));
      expect(mixed, isEmpty);
      pending.complete(TestPlan(source.year!));
      await tester.pumpAndSettle();
      expect(source.prepared, hasLength(taps.isEven ? 1 : 2));
      expect(mixed.single.biggestDayTo != null, taps.isEven);
      expect(mixed.single, same(source.prepared.last));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'background and close release unfinished mixes without opening a film',
      (tester) async {
    phone(tester);
    final source = TestSource(year: tinyYear())..hasQuestion = false;
    final library = source.library();
    final pending = <Completer<WrappedAudio?>>[];
    await tester.pumpWidget(host(WrappedIntro(
        year: source.year!,
        history: library.season.history(4),
        source: source,
        prepare: library.prepare,
        preferences: await preferences(),
        soundtrack: (_) {
          pending.add(Completer<WrappedAudio?>());
          return pending.last.future;
        })));
    await tester.pump();
    await tester.tap(find.text('Watch'));
    await tester.pump();
    expect(find.text('Getting ready'), findsOneWidget);
    expect(tester.widget<PaperButton>(find.byType(PaperButton)).press, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final first = TestAudio();
    pending.single.complete(first);
    await tester.pump();
    expect(first.disposed, isTrue);
    expect(pending, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(pending, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    final second = TestAudio();
    pending.last.complete(second);
    await tester.pump();
    expect(second.disposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'an audio timeout offers silent playback and disposes a late result',
      (tester) async {
    phone(tester);
    final source = TestSource(year: tinyYear())..hasQuestion = false;
    final library = source.library();
    final pending = Completer<WrappedAudio?>();
    await tester.pumpWidget(host(WrappedIntro(
        year: source.year!,
        history: library.season.history(4),
        source: source,
        prepare: library.prepare,
        preferences: await preferences(),
        soundtrack: (_) => pending.future)));
    await tester.pump();
    await tester.tap(find.text('Watch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 11999));
    expect(find.text('Getting ready'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(
        tester.widget<WrappedPlayer>(find.byType(WrappedPlayer)).audio, isNull);
    expect(find.byTooltip('Hide amounts'), findsOneWidget);
    final lateAudio = TestAudio();
    pending.complete(lateAudio);
    await tester.pump();
    expect(lateAudio.disposed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'a silent Watch skips the mix and sound can be restored before watching',
      (tester) async {
    phone(tester);
    final prefs = await preferences()
      ..sound = false;
    final source = TestSource(year: tinyYear())..hasQuestion = false;
    final library = source.library();
    final pending = Completer<WrappedAudio?>();
    var mixes = 0;
    Future<void> open() async {
      await tester.pumpWidget(host(WrappedIntro(
          year: source.year!,
          history: library.season.history(4),
          source: source,
          prepare: library.prepare,
          preferences: prefs,
          soundtrack: (_) {
            mixes++;
            return pending.future;
          })));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text('Watch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(mixes, 0);
    expect(find.byType(WrappedPlayer), findsOneWidget);
    await open();
    await tester.tap(find.text('Play sound'));
    await tester.pump();
    expect(mixes, 1);
    expect(prefs.sound, isTrue);
    await tester.tap(find.text('Watch'));
    await tester.pump();
    expect(find.text('Getting ready'), findsOneWidget);
    await tester.tap(find.text('Play sound'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(prefs.sound, isFalse);
    expect(
        tester.widget<WrappedPlayer>(find.byType(WrappedPlayer)).audio, isNull);
    final lateAudio = TestAudio();
    pending.complete(lateAudio);
    await tester.pump();
    expect(lateAudio.disposed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one deferred load, dismissal persists on Home, You stays',
      (tester) async {
    phone(tester);
    await preferences();
    final source = TestSource(year: tinyYear());
    final library = source.library();
    await tester.pumpWidget(host(doors(library)));
    expect(find.text('Your 2026 is ready'), findsNothing);
    await tester.pumpAndSettle();
    expect(source.loads, 1);
    expect(source.prepared, isEmpty);
    expect(find.text('Your 2026 is ready'), findsOneWidget);
    expect(find.text('Your 2026'), findsOneWidget);
    final covers = tester.widgetList<WrappedCover>(find.byType(WrappedCover));
    expect(covers, hasLength(2));
    expect(covers.every((cover) => cover.film == null), isTrue);
    expect(covers.first.image, same(covers.last.image));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(host(doors(source.library())));
    await tester.pumpAndSettle();
    expect(find.text('Your 2026 is ready'), findsNothing);
    expect(find.text('Your 2026'), findsOneWidget);
  });

  testWidgets('too little data and corrected years, in any month',
      (tester) async {
    await preferences();
    final source = TestSource();
    await tester.pumpWidget(host(doors(source.library())));
    await tester.pumpAndSettle();
    expect(find.textContaining('2026'), findsNothing);
    source.year = tinyYear();
    final may = source.library(month: 5);
    await tester.pumpWidget(host(doors(may)));
    await tester.pumpAndSettle();
    expect(find.text('Your 2026 is ready'), findsOneWidget);
    await tester.tap(find.text('Your 2026'));
    await tester.pumpAndSettle();
    source.year = null;
    await tester.ensureVisible(find.text('No, my own money'));
    await tester.tap(find.text('No, my own money'));
    await tester.pumpAndSettle();
    expect(find.text('There are too few payments for a film.'), findsOneWidget);
    expect(may.covers.slot(4, 2026).value, isNull);
    expect(find.text('Watch'), findsNothing);
  });

  for (final yes in [true, false]) {
    testWidgets('payment answers and private playback, yes=$yes',
        (tester) async {
      phone(tester);
      final prefs = await preferences();
      final source = TestSource(year: tinyYear());
      final library = source.library();
      await tester.pumpWidget(host(doors(library)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Your 2026 is ready'));
      await tester.pumpAndSettle();
      expect(find.text('38,500 birr on 14 March, to Dawit.'), findsOneWidget);
      for (var i = 0; i < (yes ? 1 : 3); i++) {
        await tester.tap(find.text(yes ? 'Yes' : 'No, my own money'));
        await tester.pumpAndSettle();
      }
      expect(source.answers, List.filled(yes ? 1 : 3, yes));
      expect(source.questions, yes ? 1 : 3);
      expect(source.loads, yes ? 2 : 5);
      expect(find.text('Was this spending?'), findsNothing);
      await tester.tap(find.text('Show names'));
      await tester.pumpAndSettle();
      expect(source.prepared.last.biggestDayTo, isNull);
      await tester.tap(find.text('Show amounts'));
      await tester.pumpAndSettle();
      expect(prefs.amounts, isFalse);
      await tester.tap(find.text('Watch'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(WrappedPlayer), findsOneWidget);
      expect(find.byTooltip('Show amounts'), findsOneWidget);
      expect(find.bySemanticsLabel('Chapter 0'), findsOneWidget);
      await tester.tap(find.byTooltip('Show amounts'));
      await tester.pump();
      expect(find.bySemanticsLabel('Chapter 0 10 birr'), findsOneWidget);
      expect(prefs.names, isFalse);
      expect(await library.season.history(4).watched, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(WrappedIntro), findsNothing);
    });
  }

  testWidgets('rotating a small phone while mixing keeps the controls usable',
      (tester) async {
    phone(tester);
    final mix = Completer<WrappedAudio?>();
    final source = TestSource(year: tinyYear())..hasQuestion = false;
    final library = source.library();
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpWidget(host(
        WrappedIntro(
            year: source.year!,
            history: library.season.history(4),
            source: source,
            prepare: library.prepare,
            preferences: await preferences(),
            soundtrack: (_) => mix.future),
        zoom: 1.5,
        scale: 2));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'portrait');
    tester.view.physicalSize = const Size(568, 320);
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'landscape');
    expect(find.text('Watch'), findsOneWidget);
    mix.complete(null);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Watch'));
    await tester.pumpAndSettle();
    expect(find.text('Watch').hitTestable(), findsOneWidget);
  });

  testWidgets('doors and question fit in English and Amharic at both extremes',
      (tester) async {
    phone(tester);
    for (final size in [const Size(320, 568), const Size(440, 1000)]) {
      tester.view.physicalSize = size;
      for (final zoom in [.5, .9, 1.5]) {
        for (final am in [false, true]) {
          await preferences(amharic: am);
          final source = TestSource(year: tinyYear());
          await tester.pumpWidget(
              host(doors(source.library()), zoom: zoom, scale: 2, dark: am));
          await tester.pumpAndSettle();
          final ready =
              find.text(am ? 'የ2026 ታሪክዎ ዝግጁ ነው' : 'Your 2026 is ready');
          await tester.tap(ready);
          await tester.pumpAndSettle();
          expect(find.text(am ? 'ይህ ወጪ ነበር?' : 'Was this spending?'),
              findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    }
  });
}
