import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_controls.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_player.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_route.dart';

import 'fixture.dart';

const _middle = Offset(195, 420);

Future<TestAudio> _open(WidgetTester tester,
    {bool reduced = false, double zoom = 1}) async {
  phone(tester);
  final audio = TestAudio();
  final prefs = await preferences();
  await tester.pumpWidget(
      host(const Scaffold(body: Text('Home')), reduced: reduced, zoom: zoom));
  final nav = Navigator.of(tester.element(find.text('Home')));
  nav.push(WrappedPlayerRoute(
      builder: (_) => WrappedPlayer(
          plan: TestPlan(tinyYear()), preferences: prefs, audio: audio)));
  await tester.pump();
  await tester.pump();
  expect(find.text('Home'), findsNothing);
  expect(tester.getTopLeft(find.byType(WrappedPlayer)), Offset.zero);
  return audio;
}

void main() {
  for (final zoom in [.5, 1.5]) {
    testWidgets('a short pull returns before playback resumes at zoom $zoom',
        (tester) async {
      final audio = await _open(tester, zoom: zoom);
      final clock =
          tester.widget<WrappedControls>(find.byType(WrappedControls)).clock;
      await tester.pump(const Duration(milliseconds: 200));
      final gesture = await tester.startGesture(_middle);
      await gesture.moveBy(const Offset(0, 120));
      await tester.pump();
      expect(audio.playing, isFalse);
      expect(find.text('Home'), findsOneWidget);
      expect(
          tester.getTopLeft(find.byType(WrappedPlayer)).dy, closeTo(120, .1));
      final stopped = clock.time;
      await tester.pump(const Duration(seconds: 1));
      expect(clock.time, stopped);
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(audio.playing, isFalse);
      expect(tester.getTopLeft(find.byType(WrappedPlayer)).dy,
          inExclusiveRange(0, 120));
      await tester.tapAt(_middle);
      await tester.pump();
      expect(audio.playing, isFalse);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(audio.playing, isTrue);
      expect(audio.seeks.last, stopped);
      expect(find.text('Home'), findsNothing);
      expect(find.byIcon(PhosphorIconsFill.play), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a pull preserves a manual pause, a call overrides a hold',
      (tester) async {
    final audio = await _open(tester);
    await tester.tapAt(_middle);
    await tester.pump();
    await tester.dragFrom(_middle, const Offset(0, 110));
    await tester.pumpAndSettle();
    expect(audio.playing, isFalse);
    expect(find.byIcon(PhosphorIconsFill.play), findsNothing);
    await tester.tapAt(_middle);
    await tester.pump();
    final held = await tester
        .startGesture(tester.getCenter(find.byTooltip('Share this page')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 160));
    expect(audio.playing, isFalse);
    expect(find.byTooltip('Share this page').hitTestable(), findsNothing);
    audio.interrupted!();
    await held.moveBy(const Offset(0, 220));
    await held.up();
    await tester.pumpAndSettle();
    expect(audio.playing, isFalse);
    expect(find.text('Home'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
    await tester.tapAt(const Offset(380, 415));
    await tester.pump();
    expect(audio.playing, isTrue);
    expect(audio.seeks.last, lessThan(3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a cancelled pull cannot resume after leaving the foreground',
      (tester) async {
    final audio = await _open(tester);
    final drag = await tester.startGesture(_middle);
    await drag.moveBy(const Offset(0, 205));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await drag.cancel();
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(WrappedPlayer), findsOneWidget);
    expect(find.text('Home'), findsNothing);
    expect(audio.playing, isFalse);
    expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
    await tester.tapAt(const Offset(5, 380));
    await tester.pump();
    expect(audio.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  for (final exit in ['back', 'Done', 'pull', 'flick']) {
    testWidgets('$exit slides the stopped page down and releases the audio',
        (tester) async {
      final audio = await _open(tester);
      switch (exit) {
        case 'back':
          await tester.binding.handlePopRoute();
        case 'Done':
          await tester.pump(const Duration(seconds: 10));
          await tester.pump(const Duration(milliseconds: 2500));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Done'));
        case 'pull':
          await tester.dragFrom(_middle, const Offset(0, 171));
        case 'flick':
          await tester.flingFrom(_middle, const Offset(0, 100), 1300);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      expect(audio.playing, isFalse);
      expect(find.text('Home'), findsOneWidget);
      final y = tester.getTopLeft(find.byType(WrappedPlayer)).dy;
      expect(
          y,
          exit == 'back' || exit == 'Done'
              ? closeTo(422, 1)
              : greaterThan(170));
      await tester.pump(const Duration(milliseconds: 135));
      await tester.pump();
      expect(find.byType(WrappedPlayer), findsNothing);
      expect(audio.disposed, isTrue);
    });
  }

  testWidgets('reduced motion never translates the page, including a pull',
      (tester) async {
    await _open(tester, reduced: true);
    final drag = await tester.startGesture(_middle);
    await drag.moveBy(const Offset(0, 200));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(WrappedPlayer)), Offset.zero);
    expect(find.text('Home'), findsNothing);
    await drag.up();
    await tester.pump();
    await tester.pump();
    expect(find.byType(WrappedPlayer), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('film sentence offers tap, next, back and dismiss',
      (tester) async {
    final audio = await _open(tester);
    final node = find.semantics.byLabel(RegExp('Chapter [0-2] 10 birr'));
    void action(SemanticsAction value) =>
        tester.semantics.performAction(node, value);
    action(SemanticsAction.tap);
    await tester.pump();
    expect(audio.playing, isFalse);
    action(SemanticsAction.increase);
    await tester.pump();
    expect(node.evaluate().single.label, 'Chapter 1 10 birr');
    expect(audio.playing, isFalse);
    action(SemanticsAction.decrease);
    await tester.pump();
    expect(node.evaluate().single.label, 'Chapter 0 10 birr');
    action(SemanticsAction.tap);
    await tester.pump();
    expect(audio.playing, isTrue);
    action(SemanticsAction.dismiss);
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(audio.disposed, isTrue);
  });
}
