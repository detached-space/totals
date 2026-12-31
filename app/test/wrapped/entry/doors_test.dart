import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_home.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_season.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_cover.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_covers.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_entry.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_opening.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_preview.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_thumbnail.dart';
import 'package:totals/providers/transaction_provider.dart';

import '../player/fixture.dart';
import 'fixture.dart';

class _Idle extends Fake with ChangeNotifier implements TransactionProvider {
  @override
  int get dataVersion => 0;
  @override
  bool get isLoading => false;
  @override
  bool get hasCompleteTotals => false;
  @override
  WrappedHome? get wrappedHome => null;
}

WrappedHome _summary({int profile = 4, int days = 60}) {
  final summary =
      WrappedHome(profile: profile, year: 2026, today: DateTime(2027));
  for (var i = 1; i <= days; i++) {
    summary.record(DateTime(2026, 1, i), spent: i <= 20 ? 15 : 0);
  }
  return summary;
}

class _Source extends TestSource {
  Completer<void>? loading;
  @override
  Future<WrappedYear?> load(int edition) async {
    final result = super.load(edition);
    await loading?.future;
    return result;
  }
}

class _Tabs {
  final source = _Source()..year = tinyYear();
  final covers = WrappedCovers();
  final version = ValueNotifier(1);
  int token = 10, profile = 4, scans = 0;
  late final library = make();
  WrappedLibrary make(
          {DateTime? today,
          Future<WrappedSwitch> Function(WrappedSeason)? settings}) =>
      WrappedLibrary(
        source: source,
        season: WrappedSeason(today: today ?? DateTime(2027)),
        profile: () async => profile,
        settings: settings,
        covers: covers,
        version: () => version.value,
        payments: (_, year) async {
          scans++;
          return (stamp: token, load: () => source.load(year));
        },
        prepare: source.library().prepare,
      );
  WrappedCoverSlot get slot => covers.slot(profile, 2026);
  Future<void> seed() async {
    await slot.replace(await wrappedThumbnail(tinyYear()), token);
  }

  Widget show(
          {WrappedLibrary? withLibrary,
          bool reduced = false,
          bool both = true}) =>
      host(
          Scaffold(
              body: SingleChildScrollView(
                  child: Column(children: [
            ValueListenableBuilder<int>(
                valueListenable: version,
                builder: (_, value, __) => Column(children: [
                      for (final home in [true, if (both) false])
                        WrappedDoor(
                            library: withLibrary ?? library,
                            home: home,
                            year: 2026,
                            version: (value, false)),
                    ])),
            const SizedBox(height: 1400),
          ]))),
          reduced: reduced);
}

void main() {
  final card = find.text('Your 2026 is ready');
  final covers = find.byType(WrappedCover);
  const quiet = Duration(seconds: 3);
  late _Tabs tabs;
  setUp(() {
    tabs = _Tabs();
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
  });

  testWidgets('the first Home frame is tappable before disk or network replies',
      (tester) async {
    phone(tester);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('active_profile_id', 4);
    final folder = Completer<Directory>();
    final requested = Completer<void>();
    final server = Completer<WrappedSwitch>();
    final summary = _summary();
    final library = WrappedLibrary(
      source: tabs.source,
      prepare: tabs.library.prepare,
      soundtrack: (_) async => TestAudio(),
      profile: tabs.library.profile,
      season: tabs.library.season,
      covers: WrappedCovers(directory: () {
        requested.complete();
        return folder.future;
      }),
      settings: (_) => server.future,
      home: () => summary,
      payments: (_, __) => throw StateError('Home already counted these days'),
    );
    final warming = library.preload();
    await requested.future;
    await tester.pumpWidget(tabs.show(withLibrary: library, both: false));
    expect(card, findsOneWidget);
    expect(tester.getSize(find.byType(WrappedDoor)).height, 90);
    expect(tester.widget<WrappedCover>(covers).image, isNull);
    expect(tabs.source.loads, 0);
    expect(tabs.source.prepared, isEmpty);
    final pending = tabs.source.loading = Completer<void>();
    await tester.tap(card);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(WrappedOpening), findsOneWidget);
    expect(tabs.source.loads, 1);
    pending.complete();
    folder.completeError(const FileSystemException('No saved cover'));
    server.complete(const WrappedSwitch());
    await warming;
    await tester.pumpAndSettle();
    expect(tabs.source.prepared, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one calendar supplies both thumbnails without reading a film',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('active_profile_id', 4);
    final summary = _summary();
    final library = WrappedLibrary(
      source: tabs.source,
      prepare: tabs.library.prepare,
      profile: tabs.library.profile,
      season: tabs.library.season,
      covers: tabs.covers,
      home: () => summary,
    );
    await library.preload();
    await tester.pumpWidget(tabs.show(withLibrary: library));
    expect(covers, findsNWidgets(2));
    final top = tester.getTopLeft(card);
    await tester.pumpAndSettle();
    expect(tabs.slot.value, isNotNull);
    expect(tester.getTopLeft(card), top);
    expect(tabs.slot.stamp, summary.stamp);
    await tester.pump(quiet);
    expect(tabs.source.loads, 0);
    expect(tabs.source.prepared, isEmpty);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(tabs.show(withLibrary: library));
    expect(card, findsNothing);
    expect(covers, findsOneWidget);
  });

  testWidgets('a profile change never shows the old cover for a frame',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('active_profile_id', tabs.profile);
    await tester.runAsync(tabs.seed);
    final previous = tabs.slot;
    var summary = _summary();
    final library = WrappedLibrary(
      source: tabs.source,
      prepare: tabs.library.prepare,
      profile: tabs.library.profile,
      season: tabs.library.season,
      covers: tabs.covers,
      version: () => tabs.version.value,
      home: () => summary,
    );
    await library.preload();
    await tester.pumpWidget(tabs.show(withLibrary: library, both: false));
    expect(tester.widget<WrappedCover>(covers).image, same(previous.value));
    tabs.profile = 7;
    await prefs.setInt('active_profile_id', tabs.profile);
    tabs.version.value++;
    await tester.pump();
    expect(covers, findsNothing);
    await tester.pump(quiet);
    expect(tabs.source.loads, 0);
    expect(previous.value, isNotNull);
    summary = _summary(profile: 7);
    tabs.version.value++;
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(
        tester.widget<WrappedCover>(covers).image, isNot(same(previous.value)));
  });

  for (final reason in ['off', 'dismissed', 'another profile', 'short year']) {
    testWidgets('no first-frame flash for $reason', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('active_profile_id', tabs.profile);
      if (reason == 'off') {
        await prefs.setString('wrapped.config', '{"on":false}');
      }
      if (reason == 'dismissed') await tabs.library.season.history(4).dismiss();
      await tester.runAsync(tabs.seed);
      final summary = _summary(days: reason == 'short year' ? 59 : 60);
      final library = WrappedLibrary(
        source: tabs.source,
        prepare: tabs.library.prepare,
        profile: tabs.library.profile,
        season: tabs.library.season,
        covers: tabs.covers,
        settings: (_) async => WrappedSwitch.cached(prefs),
        home: () => summary,
      );
      await library.preload();
      if (reason == 'another profile') {
        tabs.profile++;
        await prefs.setInt('active_profile_id', tabs.profile);
        tabs.source.year = null;
      }
      await tester.pumpWidget(tabs.show(withLibrary: library, both: false));
      expect(card, findsNothing);
      await tester.pumpAndSettle();
      expect(card, findsNothing);
    });
  }

  testWidgets(
      'both cached doors stand at once and ignore reloads without new payments',
      (tester) async {
    await tester.runAsync(tabs.seed);
    await tester.pumpWidget(tabs.show());
    await tester.pump();
    expect(covers, findsNWidgets(2));
    expect(tester.getSize(find.byType(WrappedDoor).first).height, 90);
    expect(tabs.scans, 0);
    await tester.pump(const Duration(milliseconds: 2900));
    final touch = await tester.startGesture(const Offset(210, 230));
    await tester.pump(quiet);
    expect(tabs.scans, 0);
    await touch.up();
    await tester.pump(const Duration(milliseconds: 2999));
    expect(tabs.scans, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tabs.scans, 1);
    tabs.version.value++;
    await tester.pump();
    await tester.pump(quiet);
    expect(tabs.scans, 2);
    expect(tabs.source.loads, 0);
    expect(tabs.source.prepared, isEmpty);
    final old = tabs.slot.value;
    tabs.token++;
    tabs.version.value++;
    await tester.pump();
    await tester.pump(quiet);
    await tester.pumpAndSettle();
    expect(tabs.slot.value, isNot(same(old)));
    expect(tabs.source.loads, 1);
    tabs.token++;
    tabs.version.value++;
    await tester.pump();
    await tester.pump(quiet);
    expect(tabs.source.loads, 1);
    expect(tabs.source.prepared, isEmpty);
  });

  testWidgets('after a quiet check both doors go when eligibility is lost',
      (tester) async {
    await tester.runAsync(tabs.seed);
    tabs.token++;
    tabs.source.year = null;
    await tester.pumpWidget(tabs.show());
    await tester.pump();
    expect(covers, findsNWidgets(2));
    await tester.pump(quiet);
    await tester.pump();
    expect(tabs.source.loads, 1);
    expect(tabs.slot.value, isNull);
    expect(covers, findsNothing);
  });

  for (final change in ['profile', 'payment', 'background', 'clear']) {
    testWidgets('a $change while checking cannot publish a stale vine',
        (tester) async {
      await tester.runAsync(tabs.seed);
      final slot = tabs.slot;
      final old = slot.value;
      tabs.token++;
      final pending = tabs.source.loading = Completer<void>();
      await tester.pumpWidget(tabs.show());
      await tester.pump(quiet);
      expect(tabs.source.loads, 1);
      switch (change) {
        case 'profile':
          tabs.profile = 7;
          tabs.version.value++;
        case 'payment':
          tabs.token++;
          tabs.version.value++;
        case 'background':
          tester.binding
              .handleAppLifecycleStateChanged(AppLifecycleState.paused);
        case 'clear':
          await tabs.covers.clear();
      }
      await tester.pump();
      pending.complete();
      await tester.pumpAndSettle();
      if (change == 'clear') {
        expect(covers, findsNothing);
        expect(slot.value, isNull);
        return;
      }
      expect(slot.value, same(old));
      if (change == 'background') {
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
      }
      await tester.pump(quiet);
      await tester.pumpAndSettle();
      expect(tabs.slot.value, isNot(same(old)));
      expect(tabs.slot.stamp, tabs.token);
      expect(tabs.source.prepared, isEmpty);
    });
  }

  testWidgets('arrival waits for contact and scrolling and freezes mid-growth',
      (tester) async {
    final pending = tabs.source.loading = Completer<void>();
    await tester.pumpWidget(tabs.show(both: false));
    await tester.pump();
    final finger = await tester.startGesture(const Offset(120, 260));
    pending.complete();
    await tester.pump(quiet);
    expect(card, findsNothing);
    final position =
        tester.state<ScrollableState>(find.byType(Scrollable)).position;
    unawaited(position.animateTo(120,
        duration: const Duration(milliseconds: 500), curve: Curves.linear));
    await finger.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsNothing);
    await tester.pump(const Duration(milliseconds: 201));
    await tester.pump();
    double height() => tester.getSize(find.byType(WrappedDoor)).height;
    expect(height(), 0);
    await tester.pump(const Duration(milliseconds: 125));
    final halfway = height();
    expect(halfway, inExclusiveRange(0, 90));
    final hold = await tester.startGesture(const Offset(50, 320));
    await tester.pump(quiet);
    expect(height(), halfway);
    await hold.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 125));
    expect(height(), 90);
  });

  testWidgets('no animation when motion is off, and dismissal is per profile',
      (tester) async {
    await tester.pumpWidget(tabs.show(reduced: true, both: false));
    await tester.pump();
    await tester.pump();
    expect(tester.getSize(find.byType(WrappedDoor)).height, 90);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    tabs.token++;
    tabs.version.value++;
    await tester.pump();
    await tester.pump(quiet);
    expect(tabs.source.loads, 1);
    tabs.profile++;
    tabs.version.value++;
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
  });

  testWidgets(
      'cached off hides both before a reply, a new off also removes both',
      (tester) async {
    await tester.runAsync(tabs.seed);
    final prefs = await SharedPreferences.getInstance();
    for (final on in [false, true]) {
      await prefs.setString('wrapped.config', '{"on":$on}');
      final response = Completer<WrappedSwitch>();
      final library = tabs.make(settings: (_) => response.future);
      await tester.pumpWidget(tabs.show(withLibrary: library));
      await tester.pumpAndSettle();
      expect(covers, on ? findsNWidgets(2) : findsNothing);
      response.complete(WrappedSwitch(on: !on));
      await tester.pumpAndSettle();
      expect(covers, on ? findsNothing : findsNWidgets(2));
      expect(tabs.source.loads, 0);
    }
  });

  testWidgets('Home and You roll over at local midnight', (tester) async {
    final preview = wrappedPreview();
    for (final (midnight, before, after) in [
      (DateTime(2027), 2, 2),
      (DateTime(2027, 3), 2, preview ? 3 : 2),
      (DateTime(2028), preview ? 3 : 2, 3),
    ]) {
      var now = midnight.subtract(const Duration(seconds: 1));
      await tester.pumpWidget(host(ChangeNotifierProvider<TransactionProvider>(
          create: (_) => _Idle(),
          child: Column(children: [
            for (final home in [true, false])
              WrappedEntry(home: home, now: () => now),
          ]))));
      final doors = find.byType(WrappedDoor);
      expect(doors, findsNWidgets(before));
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(doors, findsNWidgets(after));
      expect(tester.widget<WrappedDoor>(doors.last).home, isFalse);
    }
  });

  testWidgets(
      'a running year gains a new day, then becomes the finished one in January',
      (tester) async {
    for (final date in [
      DateTime(2026, 12, 30),
      DateTime(2026, 12, 31),
      DateTime(2027)
    ]) {
      await tester.pumpWidget(tabs.show(withLibrary: tabs.make(today: date)));
      await tester.pump(quiet);
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
    }
    expect(tabs.source.loads, 3);
    expect(tabs.source.prepared, isEmpty);
  });
}
