import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_controls.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_end.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_player.dart';

import 'fixture.dart';

class _SlowAudio extends TestAudio {
  final started = Completer<void>();
  final positionResult = Completer<double?>();
  @override
  Future<void> play(double at) async {
    await started.future;
    if (!disposed) await super.play(at);
  }

  @override
  Future<double?> position() => positionResult.future;
}

void main() {
  const beat = Duration(milliseconds: 100);
  testWidgets('nineteen even bars still leave two full touch targets',
      (tester) async {
    phone(tester);
    for (final width in [320.0, 360.0, 390.0, 440.0]) {
      tester.view.physicalSize = Size(width, 640);
      for (final zoom in [.5, 1.0, 1.5]) {
        await tester.pumpWidget(host(
            WrappedPlayer(
                plan: TestPlan(tinyYear(), count: 19),
                preferences: await preferences(),
                audio: TestAudio()),
            zoom: zoom));
        final line = find.byType(WrappedControls);
        final tracks = find.descendant(
            of: line,
            matching: find.byWidgetPredicate((w) =>
                w is CustomPaint && (w.size.height * zoom - 3).abs() < .01));
        final size = tester.getSize(tracks);
        final gap = (size.width / 19 / 4)
            .clamp(2 * size.height / 3, 4 * size.height / 3);
        final step = (size.width + gap) / 19;
        expect(gap * zoom, inInclusiveRange(2, 4));
        expect((step - gap) * zoom, greaterThanOrEqualTo(5));
        final bars = paints;
        for (var i = 0; i < 19; i++) {
          bars.rrect(
              rrect: RRect.fromRectAndRadius(
                  Rect.fromLTWH(i * step, 0, step - gap, size.height),
                  Radius.circular(size.height / 2)));
        }
        expect(tester.renderObject(tracks), bars);
        for (final action in ['Hide amounts', 'Share this page']) {
          expect(tester.getSize(find.byTooltip(action)) * zoom,
              const Size.square(48));
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('the sheet scales the picture, fades the line and reopens',
      (tester) async {
    phone(tester, const Size(360, 640));
    await tester.runAsync(() async {
      final type = FontLoader('WrappedFell');
      type.addFont(rootBundle.load('assets/wrapped/fonts/Fell.ttf'));
      await type.load();
    });
    final plan = TestPlan(tinyYear());
    await tester.pumpWidget(
        host(WrappedPlayer(plan: plan, preferences: await preferences())));
    await tester.pump();
    final controls = find.byType(WrappedControls);
    final tracks = find
        .descendant(of: controls, matching: find.byType(CustomPaint))
        .evaluate()
        .where((e) => e.size?.height == 3);
    expect(tracks.single.size, const Size(246, 3));
    for (final action in ['Pause', 'Play', 'Mute', 'Unmute', 'Close']) {
      expect(find.byTooltip(action), findsNothing);
    }
    for (final action in ['Hide amounts', 'Share this page']) {
      expect(tester.getSize(find.byTooltip(action)), const Size.square(48));
    }
    final inset = plan.painted!.insets;
    expect(640 - inset.vertical, greaterThanOrEqualTo(.88 * 640));
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 2499));
    expect(find.byType(WrappedEnd), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));

    Rect artwork() {
      final stage = tester.widget<WrappedStage>(find.byType(WrappedStage));
      final box = tester.renderObject<RenderBox>(find.byWidget(stage.picture));
      return Rect.fromPoints(box.localToGlobal(Offset(0, inset.top)),
          box.localToGlobal(Offset(360, 640 - inset.bottom)));
    }

    final original = artwork();
    await tester.pump(const Duration(milliseconds: 175));
    final middle = artwork();
    final sheet = tester.widget<WrappedStage>(find.byType(WrappedStage)).sheet;
    final fade = find.descendant(of: controls, matching: find.byType(Opacity));
    expect(tester.widget<Opacity>(fade.first).opacity,
        closeTo(1 - sheet.value, .001));
    expect(find.byTooltip('Share this page').hitTestable(), findsNothing);
    expect(middle.top, closeTo(original.top, .01));
    expect(middle.width, lessThan(original.width));
    expect(middle.bottom,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(WrappedEnd)).dy));
    await tester.pump(const Duration(milliseconds: 175));
    final end = artwork();
    expect(tester.widget<Opacity>(fade.first).opacity, 0);
    expect(find.byTooltip('Share this page').hitTestable(), findsNothing);
    expect(end.top, closeTo(original.top, .01));
    expect(end.center.dx, closeTo(180, .01));
    expect(end.width, lessThan(middle.width));
    expect(end.bottom,
        closeTo(tester.getTopLeft(find.byType(WrappedEnd)).dy, .01));
    expect(tester.getSize(find.byType(WrappedEnd)).height, closeTo(156, 3));
    expect(tester.getCenter(find.text('Watch again')).dy,
        closeTo(tester.getCenter(find.text('Done')).dy, 1));
    await tester.drag(find.text('Share picture'), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(find.byType(WrappedEnd), findsNothing);
    expect(artwork(), original);
    expect(tester.widget<Opacity>(fade.first).opacity, 1);
    expect(find.byTooltip('Share this page').hitTestable(), findsOneWidget);
    await tester.tapAt(const Offset(30, 350));
    await tester.pumpAndSettle();
    expect(artwork(), end);
    expect(plan.frames.last, 9);
  });

  testWidgets(
      'a late focus grant cannot restart a paused film and late positions are ignored',
      (tester) async {
    phone(tester);
    final audio = _SlowAudio();
    await tester.pumpWidget(host(WrappedPlayer(
        plan: TestPlan(tinyYear()),
        preferences: await preferences(),
        audio: audio)));
    await tester.pump();
    final clock =
        tester.widget<WrappedControls>(find.byType(WrappedControls)).clock;
    audio.interrupted!();
    audio.started.complete();
    await tester.pump();
    expect(audio.playing, isFalse);
    clock.play();
    await tester.pump();
    await tester.pump(beat);
    await tester.pumpWidget(const SizedBox());
    audio.positionResult.complete(8);
    clock.seek(2);
    clock.play();
    await tester.pump();
    expect(audio.interrupted, isNull);
    expect(audio.disposed, isTrue);
    expect(clock.playing, isFalse);
    expect(clock.time, lessThan(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'an unresponsive audio backend is released and the picture keeps going',
      (tester) async {
    phone(tester);
    final audio = _SlowAudio();
    final plan = TestPlan(tinyYear());
    await tester.pumpWidget(host(WrappedPlayer(
        plan: plan, preferences: await preferences(), audio: audio)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump(beat);
    expect(plan.frames.last, greaterThan(0));
    expect(audio.disposed, isTrue);
    expect(find.byTooltip('Hide amounts').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Hide amounts'));
    await tester.pump();
    expect(plan.painted!.showAmounts, isFalse);
    audio.started.complete();
    await tester.pump();
    expect(audio.playing, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('slow raster frames reduce paints evenly without slowing time',
      (tester) async {
    phone(tester);
    final plan = TestPlan(tinyYear());
    await tester.pumpWidget(
        host(WrappedPlayer(plan: plan, preferences: await preferences())));
    await tester.pump();
    tester.platformDispatcher.onReportTimings!(List.filled(
        30,
        FrameTiming(
            vsyncStart: 0,
            buildStart: 0,
            buildFinish: 5000,
            rasterStart: 5000,
            rasterFinish: 27000,
            rasterFinishWallTime: 27000)));
    plan.frames.clear();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(microseconds: 16667));
    }
    expect(plan.frames.length, 30);
    expect(plan.frames.last, closeTo(1, .001));
    for (var i = 1; i < plan.frames.length; i++) {
      expect(plan.frames[i] - plan.frames[i - 1], closeTo(1 / 30, .001));
    }
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'edge taps, hold, manual pause, amount visibility, end and replay',
      (tester) async {
    phone(tester);
    final prefs = await preferences();
    final plan = TestPlan(tinyYear());
    final audio = TestAudio();
    await tester.pumpWidget(
        host(WrappedPlayer(plan: plan, preferences: prefs, audio: audio)));
    await tester.pump();
    await tester.pump(beat);
    expect(audio.playing, isTrue);
    await tester.tapAt(const Offset(310, 380));
    await tester.pump();
    expect(audio.seeks.last, 3);
    await tester.tapAt(const Offset(40, 380));
    await tester.pump();
    expect(audio.seeks.last, 0);
    final hold = await tester.startGesture(const Offset(300, 380));
    await tester.pump(const Duration(milliseconds: 650));
    expect(audio.playing, isFalse);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byTooltip('Hide amounts').hitTestable(), findsNothing);
    expect(find.byIcon(PhosphorIconsFill.pause), findsNothing);
    final frozen = plan.frames.last;
    await tester.pump(beat);
    expect(plan.frames.last, frozen);
    await hold.up();
    await tester.pump();
    expect(audio.playing, isTrue);
    final seeks = audio.seeks.length;
    expect(find.byIcon(PhosphorIconsRegular.eye), findsOneWidget);
    await tester.tap(find.byTooltip('Hide amounts'));
    await tester.pump();
    expect(audio.playing, isTrue);
    expect(audio.seeks, hasLength(seeks));
    expect(prefs.sound, isTrue);
    expect(plan.painted!.showAmounts, isFalse);
    expect(prefs.amounts, isFalse);
    expect(find.byIcon(PhosphorIconsRegular.eyeSlash), findsOneWidget);
    expect(find.bySemanticsLabel('Chapter 0'), findsOneWidget);
    await tester.tapAt(const Offset(195, 380));
    await tester.pump();
    await tester.pump(beat);
    expect(find.byIcon(PhosphorIconsFill.pause), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byIcon(PhosphorIconsFill.pause), findsNothing);
    await tester.tapAt(const Offset(320, 380));
    await tester.pump();
    await tester.pump(beat);
    expect(plan.frames.last, 3);
    expect(plan.painted!.showAmounts, isFalse);
    await tester.tapAt(const Offset(195, 380));
    await tester.pump();
    await tester.pump(beat);
    expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byIcon(PhosphorIconsFill.play), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    expect(plan.frames.last, 9);
    expect(find.text('Watch again'), findsNothing);
    await tester.pump(const Duration(milliseconds: 2499));
    expect(find.text('Watch again'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Share picture'), findsOneWidget);
    await tester.tap(find.text('Watch again'));
    await tester.pump();
    expect(plan.frames.last, 0);
    expect(plan.painted!.showAmounts, isFalse);
    expect(audio.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(audio.disposed, isTrue);
  });

  testWidgets(
      'the eye repaints a paused frame in place and remembers the choice',
      (tester) async {
    phone(tester);
    final prefs = await preferences()
      ..amounts = false;
    final plan = TestPlan(tinyYear());
    final audio = TestAudio();
    await tester.pumpWidget(
        host(WrappedPlayer(plan: plan, preferences: prefs, audio: audio)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 4250));
    await tester.tapAt(const Offset(195, 380));
    await tester.pumpAndSettle();
    final at = plan.frames.last;
    final inset = plan.painted!.insets;
    expect(at, closeTo(4.25, .01));
    expect(find.bySemanticsLabel('Chapter 1'), findsOneWidget);
    for (final visible in [true, false, true]) {
      await tester
          .tap(find.byTooltip(visible ? 'Show amounts' : 'Hide amounts'));
      await tester.pumpAndSettle();
      expect(plan.frames.last, at);
      expect(plan.painted!.insets, inset);
      expect(plan.painted!.showAmounts, visible);
      expect(prefs.amounts, visible);
      expect(prefs.names, isTrue);
      expect(audio.playing, isFalse);
      expect(audio.seeks, [0.0]);
      expect(find.bySemanticsLabel('Chapter 1 10 birr'),
          visible ? findsOneWidget : findsNothing);
    }
    await tester
        .pumpWidget(host(WrappedPlayer(plan: plan, preferences: prefs)));
    await tester.pump();
    expect(find.byTooltip('Hide amounts'), findsOneWidget);
    expect(plan.painted!.showAmounts, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone, focus, opaque route and dialog leave the film paused',
      (tester) async {
    phone(tester);
    final audio = TestAudio();
    await tester.pumpWidget(host(WrappedPlayer(
        plan: TestPlan(tinyYear()),
        preferences: await preferences(),
        audio: audio)));
    await tester.pump();
    audio.interrupted!();
    await tester.pump();
    expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
    for (final dialog in [true, false]) {
      await tester.tapAt(const Offset(350, 420));
      await tester.pump();
      final context = tester.element(find.byType(WrappedPlayer));
      final navigator = Navigator.of(context);
      if (dialog) {
        showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(title: Text('Update')));
      } else {
        navigator
            .push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      }
      await tester.pumpAndSettle();
      expect(audio.playing, isFalse);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
    }
    await tester.tapAt(const Offset(350, 420));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(audio.playing, isFalse);
    expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
  });

  testWidgets('no shell notice reaches the film and back dismisses it',
      (tester) async {
    phone(tester);
    final key = GlobalKey<ScaffoldMessengerState>();
    final prefs = await preferences();
    await tester
        .pumpWidget(host(const Scaffold(body: Text('Home')), messenger: key));
    final navigator = Navigator.of(tester.element(find.text('Home')));
    navigator.push(MaterialPageRoute<void>(
        builder: (_) =>
            WrappedPlayer(plan: TestPlan(tinyYear()), preferences: prefs)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    key.currentState!
        .showSnackBar(const SnackBar(content: Text('Bank notice')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Bank notice'), findsNothing);
    expect(find.byType(Scaffold), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Bank notice'), findsOneWidget);
  });

  for (final accessible in [false, true]) {
    testWidgets('manual pages, TalkBack $accessible, opt in at normal speed',
        (tester) async {
      phone(tester);
      final plan = TestPlan(tinyYear());
      await tester.pumpWidget(host(
          WrappedPlayer(plan: plan, preferences: await preferences()),
          reduced: !accessible,
          accessible: accessible));
      await tester.pumpAndSettle();
      expect(plan.frames, contains(1.5));
      expect(find.text('Chapter 0 10 birr'), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 800);
      await tester.pumpAndSettle();
      expect(find.text('Chapter 1 10 birr'), findsOneWidget);
      expect(plan.frames, contains(4.5));
      expect(find.byTooltip('Sound unavailable'), findsNothing);
      await tester.tap(find.byTooltip('Hide amounts'));
      await tester.pumpAndSettle();
      expect(find.text('Chapter 1'), findsOneWidget);
      expect(find.textContaining('birr'), findsNothing);
      expect(find.byTooltip('Show amounts'), findsOneWidget);
      expect(find.byTooltip('Share this page'), findsOneWidget);
      await tester.tap(find.text('Play film'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(plan.frames.last, closeTo(1, .01));
      expect(plan.painted!.showAmounts, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('audio leads, late reports never move back, failure uses ticker',
      (tester) async {
    phone(tester);
    final audio = TestAudio()..report = .8;
    final plan = TestPlan(tinyYear());
    await tester.pumpWidget(host(WrappedPlayer(
        plan: plan, preferences: await preferences(), audio: audio)));
    await tester.pump();
    await tester.pump(beat);
    await tester.pump(beat);
    expect(plan.frames.last, greaterThan(.7));
    final high = plan.frames.last;
    audio.report = .1;
    await tester.pump(beat);
    await tester.pump(beat);
    expect(plan.frames.last, greaterThanOrEqualTo(high));
    audio.fails = true;
    await tester.tapAt(const Offset(310, 300));
    await tester.pump();
    await tester.pump(beat);
    await tester.pump(beat);
    expect(plan.frames.last, greaterThan(3));
    expect(audio.disposed, isTrue);
    expect(find.byTooltip('Hide amounts').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'real zoom transform, text scale two, controls, stills and end fit',
      (tester) async {
    phone(tester);
    for (final size in [const Size(320, 568), const Size(440, 1000)]) {
      tester.view.physicalSize = size;
      for (final zoom in [.5, .9, 1.5]) {
        final plan = TestPlan(tinyYear());
        final prefs = await preferences(amharic: true);
        await tester.pumpWidget(host(
            WrappedPlayer(plan: plan, preferences: prefs),
            zoom: zoom,
            scale: 2,
            dark: zoom > .5,
            reduced: true));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final play = find.ancestor(
            of: find.text('ፊልሙን አጫውት'), matching: find.byType(TextButton));
        expect(tester.getSize(play).height * zoom, greaterThanOrEqualTo(48));
        await tester.tap(find.text('ፊልሙን አጫውት'));
        await tester.pump();
        expect(plan.size!.width, closeTo(size.width / zoom, .01));
        expect(tester.getSize(find.byType(WrappedControls)).height * zoom,
            closeTo(48, .01));
        await tester.pump(const Duration(seconds: 10));
        await tester.pump(const Duration(milliseconds: 2500));
        expect(find.text('ምስሉን አጋራ'), findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.text('ምስሉን አጋራ'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('icons and bars share one line above the artwork at every zoom',
      (tester) async {
    phone(tester);
    for (final size in const [
      Size(320, 568),
      Size(360, 640),
      Size(390, 844),
      Size(412, 915)
    ]) {
      tester.view.physicalSize = size;
      final padding = size.width >= 390
          ? const EdgeInsets.only(top: 47, bottom: 24)
          : const EdgeInsets.only(top: 24, bottom: 16);
      for (final zoom in [.5, .9, 1.0, 1.5]) {
        for (final am in [false, true]) {
          final plan = TestPlan(tinyYear());
          final prefs = await preferences(amharic: am);
          await tester.pumpWidget(host(
              WrappedPlayer(plan: plan, preferences: prefs, audio: TestAudio()),
              zoom: zoom,
              padding: padding,
              dark: am,
              scale: 2));
          await tester.pump();
          final line = find.byType(WrappedControls);
          final tracks = find.descendant(
              of: line,
              matching: find.byWidgetPredicate((w) =>
                  w is CustomPaint && (w.size.height * zoom - 3).abs() < .01));
          expect(tester.getCenter(tracks).dy, closeTo(padding.top + 18, .01));
          for (final label in am
              ? ['መጠኑን ደብቅ', 'ይህን ገጽ አጋራ']
              : ['Hide amounts', 'Share this page']) {
            final button = find.byTooltip(label);
            final icon =
                find.descendant(of: button, matching: find.byType(Icon));
            expect(tester.getSize(button).width * zoom, closeTo(48, .01));
            expect(tester.getSize(button).height * zoom, closeTo(48, .01));
            expect(tester.getSize(icon).height * zoom, closeTo(20, .01));
            expect(tester.getCenter(icon).dy, closeTo(padding.top + 18, .01));
          }
          final inset = plan.painted!.insets * zoom;
          // The very top of the film's lettering is below y = 36 of 960.
          final header = inset.top + (size.height - inset.vertical) * 36 / 960;
          expect(header, greaterThan(padding.top + WrappedControls.height));
          expect(tester.takeException(), isNull);
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
