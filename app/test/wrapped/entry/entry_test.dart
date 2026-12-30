import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_cover.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_opening.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_preview.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import 'package:totals/_redesign/wrapped/look/growing_line.dart';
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

/// Starts to load only when told to, like a phone with a long history.
class _Slow {
  _Slow() {
    source = TestSource(year: tinyYear());
    final ready = source.library();
    library = WrappedLibrary(
      source: source,
      season: ready.season,
      profile: ready.profile,
      prepare: (_) {
        order.add('film');
        return plan.future;
      },
      soundtrack: (_) {
        order.add('sound');
        return mix.future;
      },
    );
  }
  final order = <String>[];
  final plan = Completer<WrappedFilmPlan>();
  final mix = Completer<WrappedAudio?>();
  late final TestSource source;
  late final WrappedLibrary library;

  Future<bool> get watched => library.season.history(4).watched;

  /// Nothing may be left waiting when a test ends.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    if (!plan.isCompleted) plan.complete(TestPlan(tinyYear()));
    if (!mix.isCompleted) mix.complete(null);
    await tester.pump();
  }
}

final _home = find.text('Your 2026 is ready');
final _film = find.byType(WrappedPlayer);
final _waiting = find.text('Getting ready');

Future<void> _tap(WidgetTester tester, [Finder? door]) async {
  await tester.tap(door ?? _home);
  // Preferences and the profile are looked up first.
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

/// The year unwinds from the paper into the film's first picture.
Future<void> _unwind(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 460));
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

GrowingLine _line(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((paint) => paint.painter)
    .whereType<GrowingLine>()
    .single;

void main() {
  testWidgets('a tap opens the film, and closing it leads back to Home',
      (tester) async {
    phone(tester);
    await preferences();
    final library = TestSource(year: tinyYear()).library();
    await tester.pumpWidget(host(doors(library)));
    await tester.pumpAndSettle();
    await _tap(tester);
    // Home stays in sight while the page grows out of the finger.
    await tester.pump(const Duration(milliseconds: 280));
    expect(_home, findsOneWidget);
    expect(_film, findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    await _unwind(tester);
    expect(_film, findsOneWidget);
    expect(_waiting, findsNothing);
    final audio = tester.widget<WrappedPlayer>(_film).audio! as TestAudio;
    await tester.pump(const Duration(milliseconds: 20));
    expect(audio.playing, isTrue);
    expect(audio.seeks, [0.0]);
    expect(await library.season.history(4).watched, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(audio.disposed, isTrue);
    expect(find.byType(WrappedOpening), findsNothing);
    expect(_home, findsOneWidget);
  });

  testWidgets('the page grows from where the finger was, at any app zoom',
      (tester) async {
    phone(tester);
    for (final zoom in [1.0, .9, 1.5]) {
      await preferences();
      final slow = _Slow();
      await tester.pumpWidget(host(doors(slow.library), zoom: zoom));
      await tester.pumpAndSettle();
      final finger = tester.getCenter(_home) + const Offset(-20, 6);
      await tester.tapAt(finger);
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      final from =
          tester.widget<WrappedOpening>(find.byType(WrappedOpening)).from!;
      expect((from * zoom - finger).distance, lessThan(.01));
      await slow.close(tester);
    }
  });

  for (final reduced in [false, true]) {
    testWidgets(
        'a slow phone waits on the first page, then starts by itself, '
        'reduced=$reduced', (tester) async {
      phone(tester);
      await preferences();
      final slow = _Slow();
      await tester.pumpWidget(host(doors(slow.library), reduced: reduced));
      await tester.pumpAndSettle();
      await _tap(tester);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_waiting, reduced ? findsOneWidget : findsNothing);
      // The stem never says that it is done before it is.
      final progress = _line(tester).progress;
      var before = progress.value;
      Future<void> grows() async {
        await tester.pump(const Duration(milliseconds: 750));
        expect(progress.value, inExclusiveRange(before, 1));
        before = progress.value;
      }

      await grows();
      await grows();
      expect(_waiting, findsOneWidget);
      expect(slow.order, ['film']);
      slow.plan.complete(TestPlan(tinyYear()));
      await tester.pump();
      expect(slow.order, ['film', 'sound']);
      await grows();
      expect(_film, findsNothing);
      slow.mix.complete(TestAudio());
      await tester.pump();
      if (!reduced) {
        await tester.pump(const Duration(milliseconds: 200));
        expect(progress.value, 1);
        expect(_film, findsNothing);
      }
      await _unwind(tester);
      expect(_film, findsOneWidget);
      expect(find.text('Play film'), reduced ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the film goes on exactly where the year unwinds to',
      (tester) async {
    phone(tester);
    for (final zoom in [1.0, .9, 1.5]) {
      await preferences();
      final slow = _Slow(), plan = TestPlan(tinyYear());
      await tester.pumpWidget(host(doors(slow.library), zoom: zoom));
      await tester.pumpAndSettle();
      await _tap(tester);
      await tester.pump(const Duration(seconds: 1));
      slow.plan.complete(plan);
      slow.mix.complete(TestAudio());
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 440));
      expect(plan.lead.first, 0);
      expect(plan.lead.last, inExclusiveRange(.95, 1));
      expect(plan.frames, isEmpty);
      final (room, size) = (plan.painted!.insets, plan.size);
      await tester.pump(const Duration(milliseconds: 20));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(_film, findsOneWidget);
      expect(plan.frames.first, 0);
      expect(plan.painted!.insets, room);
      expect(plan.size, size);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('closing it while the year unwinds opens no film',
      (tester) async {
    phone(tester);
    await preferences();
    final slow = _Slow(), audio = TestAudio();
    await tester.pumpWidget(host(doors(slow.library)));
    await tester.pumpAndSettle();
    await _tap(tester);
    slow.plan.complete(TestPlan(tinyYear()));
    slow.mix.complete(audio);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(_line(tester).paper.leaving.value, greaterThan(0));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_film, findsNothing);
    expect(_home, findsOneWidget);
    expect(audio.disposed, isTrue);
    expect(await slow.watched, isFalse);
  });

  testWidgets('the next opening goes on with other things', (tester) async {
    phone(tester);
    final seen = <int>[];
    for (var i = 0; i < 2; i++) {
      await preferences();
      final slow = _Slow();
      await tester.pumpWidget(host(doors(slow.library)));
      await tester.pumpAndSettle();
      await _tap(tester);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 900));
      seen.add(_line(tester).paper.first);
      await slow.close(tester);
    }
    expect(seen.first, isNot(seen.last));
  });

  for (final paused in [false, true]) {
    testWidgets(
        'going back or leaving the app while it gets ready opens no film, '
        'paused=$paused', (tester) async {
      phone(tester);
      await preferences();
      final slow = _Slow();
      await tester.pumpWidget(host(doors(slow.library)));
      await tester.pumpAndSettle();
      await _tap(tester);
      slow.plan.complete(TestPlan(tinyYear()));
      await tester.pump(const Duration(seconds: 1));
      if (paused) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(find.byType(WrappedOpening), findsNothing);
      expect(_home, findsOneWidget);
      final late = TestAudio();
      slow.mix.complete(late);
      await tester.pumpAndSettle();
      expect(late.disposed, isTrue);
      expect(_film, findsNothing);
      expect(await slow.watched, isFalse);
    });
  }

  testWidgets('the film plays without a sound that never comes',
      (tester) async {
    phone(tester);
    await preferences();
    final slow = _Slow();
    await tester.pumpWidget(host(doors(slow.library)));
    await tester.pumpAndSettle();
    await _tap(tester);
    slow.plan.complete(TestPlan(tinyYear()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 11900));
    expect(_film, findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.widget<WrappedPlayer>(_film).audio, isNull);
    final late = TestAudio();
    slow.mix.complete(late);
    await tester.pump();
    expect(late.disposed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a film that cannot be made says so on Home', (tester) async {
    phone(tester);
    await preferences();
    final slow = _Slow();
    await tester.pumpWidget(host(doors(slow.library)));
    await tester.pumpAndSettle();
    await _tap(tester);
    slow.plan.completeError(StateError('broken'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Could not open your year. Please try again.'),
        findsOneWidget);
    expect(find.byType(WrappedOpening), findsNothing);
    expect(_home, findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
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
    final before = source.loads;
    lookup.complete(4);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(source.loads, before + 1);
    expect(_film, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_film, findsNothing);
    expect(find.byType(WrappedOpening), findsNothing);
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
    // A correction can take a year below what a film needs.
    source.year = null;
    await _tap(tester, find.text('Your 2026'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('There are too few payments for a film.'), findsOneWidget);
    expect(may.covers.slot(4, 2026).value, isNull);
    expect(find.textContaining('2026'), findsNothing);
    expect(find.byType(WrappedOpening), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('the first page fits in English and Amharic at both extremes',
      (tester) async {
    phone(tester);
    for (final size in [const Size(320, 568), const Size(440, 1000)]) {
      for (final zoom in [.5, .9, 1.5]) {
        for (final am in [false, true]) {
          tester.view.physicalSize = size;
          await preferences(amharic: am);
          final slow = _Slow();
          await tester.pumpWidget(
              host(doors(slow.library), zoom: zoom, scale: 2, dark: am));
          await tester.pumpAndSettle();
          await _tap(tester,
              find.text(am ? 'የ2026 ታሪክዎ ዝግጁ ነው' : 'Your 2026 is ready'));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 1500));
          expect(find.text(am ? 'በመዘጋጀት ላይ' : 'Getting ready'), findsOneWidget);
          expect(tester.takeException(), isNull);
          tester.view.physicalSize = size.flipped;
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'turned');
          await slow.close(tester);
        }
      }
    }
  });
}
