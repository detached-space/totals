import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_controls.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_player.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_share.dart';

import 'fixture.dart';

void main() {
  test('a clean 1080 by 1920 picture of the page without amounts', () async {
    final plan = TestPlan(tinyYear());
    for (final chapter in [1, 2]) {
      final png = await wrappedPagePng(plan, chapter);
      final header = ByteData.sublistView(png);
      expect(header.getUint32(16), 1080);
      expect(header.getUint32(20), 1920);
      expect(plan.size, const Size(1080, 1920));
      expect(plan.painted!.insets, EdgeInsets.zero);
      expect(plan.painted!.showAmounts, isFalse);
      expect(plan.pages.last, chapter);
    }
    expect(plan.pages, hasLength(2));
  });

  testWidgets('sharing freezes the selected page immediately and only once',
      (tester) async {
    phone(tester);
    final prefs = await preferences();
    final plan = TestPlan(tinyYear());
    final audio = TestAudio();
    final pending = Completer<void>();
    final sent = <int>[];
    await tester.pumpWidget(host(WrappedPlayer(
        plan: plan,
        audio: audio,
        preferences: prefs,
        share: (source, index, current) {
          expect(source, same(plan));
          expect(current(), isTrue);
          sent.add(index);
          return pending.future;
        })));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3600));
    final controls = find.byType(WrappedControls);
    final clock = tester.widget<WrappedControls>(controls).clock;
    final at = clock.time;
    final button = find.byTooltip('Share this page');
    await tester.tap(button);
    expect(audio.playing, isFalse);
    await tester.pump();
    expect(sent, [1]);
    expect(tester.widget<WrappedControls>(controls).share, isNull);
    final icon = find.descendant(of: button, matching: find.byType(Icon));
    expect(tester.widget<Icon>(icon).color!.a, lessThan(1));
    await tester.tap(button);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [1]);
    expect(clock.time, at);
    expect(clock.interrupted, isTrue);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
    expect(prefs.amounts, isTrue);
    expect(plan.painted!.showAmounts, isTrue);
    await tester.tapAt(const Offset(370, 400));
    await tester.pump();
    expect(audio.playing, isTrue);
    expect(audio.seeks.last, at);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share picture'));
    await tester.pumpAndSettle();
    expect(sent, [1, 2]);
    expect(find.byIcon(PhosphorIconsFill.play), findsNothing);
    expect(audio.playing, isFalse);
  });

  testWidgets('the inline failure clears after three seconds or the next tap',
      (tester) async {
    phone(tester, const Size(320, 568));
    final audio = TestAudio();
    await tester.pumpWidget(host(
        WrappedPlayer(
            plan: TestPlan(tinyYear()),
            audio: audio,
            preferences: await preferences(),
            share: (_, __, ___) async => throw StateError('no handler')),
        zoom: 1.5,
        scale: 2));
    await tester.pump();
    final error = find.text('Could not share the picture.');
    final button = find.byTooltip('Share this page');
    await tester.tap(button);
    await tester.pump();
    expect(error, findsOneWidget);
    expect(
        tester.getTopRight(error).dy, greaterThan(tester.getCenter(button).dy));
    expect(audio.playing, isFalse);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(error, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(error, findsNothing);
    await tester.tap(button);
    await tester.pump();
    expect(error, findsOneWidget);
    await tester.tapAt(const Offset(15, 340));
    await tester.pump();
    expect(error, findsNothing);
    expect(audio.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('still pages share the visible chapter and never start sound',
      (tester) async {
    phone(tester);
    final audio = TestAudio();
    final sent = <int>[];
    final reduced = ValueNotifier(false);
    addTearDown(reduced.dispose);
    final player = WrappedPlayer(
        plan: TestPlan(tinyYear()),
        preferences: await preferences(amharic: true),
        audio: audio,
        share: (_, index, __) async {
          sent.add(index);
        });
    await tester.pumpWidget(host(ValueListenableBuilder<bool>(
        valueListenable: reduced,
        child: player,
        builder: (context, value, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: value),
            child: child!))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(audio.playing, isTrue);
    reduced.value = true;
    await tester.pumpAndSettle();
    expect(audio.playing, isFalse);
    expect(find.text('Chapter 1 10 birr'), findsOneWidget);
    final share = find.byTooltip('ይህን ገጽ አጋራ');
    expect(find.byType(IconButton), findsNWidgets(2));
    await tester.tap(find.byTooltip('መጠኑን ደብቅ'));
    await tester.pumpAndSettle();
    expect(find.text('Chapter 1'), findsOneWidget);
    expect(find.byTooltip('መጠኑን አሳይ'), findsOneWidget);
    await tester.tap(share);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-320, 0), 900);
    await tester.pumpAndSettle();
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(sent, [1, 2]);
    expect(audio.playing, isFalse);
    expect(find.text('Chapter 2'), findsOneWidget);
    expect(find.textContaining('birr'), findsNothing);
  });

  testWidgets('closing during export cancels the platform handoff',
      (tester) async {
    phone(tester);
    late bool Function() current;
    final pending = Completer<void>();
    await tester.pumpWidget(host(WrappedPlayer(
        plan: TestPlan(tinyYear()),
        preferences: await preferences(),
        share: (_, __, check) {
          current = check;
          return pending.future;
        })));
    await tester.tap(find.byTooltip('Share this page'));
    await tester.pump();
    expect(current(), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(current(), isFalse);
    pending.completeError(StateError('closed'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
