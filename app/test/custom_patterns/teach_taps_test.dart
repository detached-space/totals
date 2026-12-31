import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_view.dart';

import 'teach_questions.dart';

/// Taps that were meant for something else: twice on the same place, or too
/// late, when the next question is already there.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  const noMoney = 'No money came in or went out';

  for (final delay in [120, 200, 300, 400, 500, 600, 700]) {
    testWidgets('Start tapped twice, $delay ms apart, puts nothing away',
        (tester) async {
      final closed = await showStart(tester, questionPage([example, sibling]));
      final start = tester.getCenter(find.text('Start'));
      await tester.tapAt(start);
      await pass(tester, delay);
      await tester.tapAt(start);
      await tester.pumpAndSettle();

      expect(closed.done, isFalse);
      expect(find.text('Did money come in or go out?'), findsOneWidget);
      // That is where the second tap was.
      final button = tester.getRect(find.widgetWithText(TextButton, noMoney));
      expect(button.contains(start), isTrue);
      await tester.tapAt(start);
      await tester.pumpAndSettle();
      expect(closed.result, isA<TeachNotAPayment>());
    });

    testWidgets('Money in tapped twice, $delay ms apart, stays Money in',
        (tester) async {
      await openQuestions(tester, [example, sibling]);
      final moneyIn = tester.getCenter(find.text('It came into my account'));
      await tester.tapAt(moneyIn);
      await pass(tester, delay);
      // Nothing has moved: it's the same card.
      expect(
        tester.getCenter(find.text('It came into my account')),
        moneyIn,
      );
      await tester.tapAt(moneyIn);
      await moveOn(tester);

      expect(find.text('Which account number is yours?'), findsOneWidget);
      await press(tester, "Mine isn't here");
      await answer(tester, '1,250.00');
      expect(find.text('Who sent you the money?'), findsOneWidget);
    });
  }

  testWidgets('no Next while the page is about to move on by itself',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    await tester.tap(find.text('Money out'));
    await pass(tester, 500);
    expect(find.text('Next'), findsNothing);
    await moveOn(tester);

    // The button leaves its place empty, and nothing else moves.
    final skip = tester.getRect(
      find.widgetWithText(OutlinedButton, "Mine isn't here"),
    );
    final showMe = tester.getRect(find.text('Show me'));
    await tester.tap(word('1000****5678'));
    await pass(tester, 500);
    expect(find.text('Next'), findsNothing);
    expect(find.text("Mine isn't here"), findsNothing);
    expect(tester.getRect(find.text('Show me')), showMe);
    expect(
      tester.getCenter(find.text('Account: 1000****5678')).dy,
      closeTo(skip.center.dy, 2),
    );
    await moveOn(tester);
    expect(find.text('How much was the payment?'), findsOneWidget);
    expect(tester.getRect(find.text('Show me')), showMe);
  });

  for (final late in [300, 700, 820, 900, 1000, 1100, 1200, 1280]) {
    testWidgets('a tap on Next $late ms after an answer answers nothing',
        (tester) async {
      await openQuestions(tester, [example, sibling]);
      await answer(tester, 'Money out');
      final button = tester.getCenter(find.text("Mine isn't here"));
      await answer(tester, '1000****5678');
      await tester.tap(word('1,250.00'));
      await pass(tester, late);
      await tester.tapAt(button);
      await moveOn(tester);
      await moveOn(tester);

      // The name is still a question, and "There's no name" wasn't tapped.
      expect(find.text('Who got the money?'), findsOneWidget);
      expect(find.text("There's no name"), findsOneWidget);
    });
  }

  testWidgets('Next tapped twice leaves the question after it alone',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await press(tester, 'ABEBE');
    final next = tester.getCenter(find.text('Next'));
    await tester.tapAt(next);
    await pass(tester, 150);
    await tester.tapAt(next);
    await moveOn(tester);
    expect(find.text('What was your balance?'), findsOneWidget);

    // The same for a button that says there's nothing to tap.
    await tester.tapAt(next);
    await pass(tester, 250);
    await tester.tapAt(next);
    await moveOn(tester);
    expect(find.text('Any fees?'), findsOneWidget);
  });

  testWidgets('an early tap on Save does nothing', (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await answerName(tester, 'ABEBE', 'KEBEDE');
    await answer(tester, '8,420.15');
    final button = tester.getCenter(find.text("There's no number"));

    // Twice on "There's no number": the second one is on Save.
    await tester.tapAt(button);
    for (var tap = 0; tap < 4; tap++) {
      await pass(tester, 110);
      await tester.tapAt(button);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    }
    await tester.pumpAndSettle();
    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Then it works.
    await tester.tapAt(button);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await pass(tester, 500);
  });

  testWidgets('two quick taps on a word are one, and a slow one takes it back',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await tester.tap(word('1000****5678'));
    await pass(tester, 200);
    await tester.tap(word('1000****5678'));
    await pass(tester, 100);
    expect(stateOf(tester, '1000****5678'), TeachWordState.picked);
    await moveOn(tester);
    expect(find.text('How much was the payment?'), findsOneWidget);

    await tester.tap(word('1,250.00'));
    await pass(tester, 450);
    await tester.tap(word('1,250.00'));
    await moveOn(tester);
    expect(find.text('How much was the payment?'), findsOneWidget);
    expect(stateOf(tester, '1,250.00'), TeachWordState.lit);

    // Quick taps on two words are two: a name is tapped like that.
    await answer(tester, '1,250.00');
    await tester.tap(word('ABEBE'));
    await pass(tester, 120);
    await tester.tap(word('KEBEDE'));
    await tester.pumpAndSettle();
    expect(find.text('To: ABEBE KEBEDE'), findsOneWidget);
  });

  testWidgets(
      "a tap that's still for the last question doesn't answer this "
      'one', (tester) async {
    // The same word again, just as the next question comes up under it.
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await tester.tap(word('1000****5678'));
    await pass(tester, 860);
    expect(find.text('How much was the payment?'), findsOneWidget);
    await tester.tapAt(tester.getCenter(word('1,250.00').last));
    await moveOn(tester);
    expect(find.text('How much was the payment?'), findsOneWidget);
    expect(stateOf(tester, '1,250.00'), TeachWordState.lit);
  });

  testWidgets('back tapped twice goes back one question', (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await tester.tap(find.byTooltip('Back'));
    await pass(tester, 180);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('How much was the payment?'), findsOneWidget);
  });

  testWidgets('a second tap on "Keep going" is not one on the page under it',
      (tester) async {
    // On a small phone the message is right under that button.
    await openQuestions(
      tester,
      [example, sibling],
      size: const Size(360, 640),
    );
    await answer(tester, 'Money out');
    await press(tester, "Mine isn't here");
    await tester.tap(find.byTooltip('Stop'));
    await tester.pumpAndSettle();
    final keepGoing = tester.getCenter(find.text('Keep going'));
    await tester.tapAt(keepGoing);
    // The dialog fades out first.
    for (final wait in [200, 80, 60]) {
      await pass(tester, wait);
      await tester.tapAt(keepGoing);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining("That's not"), findsNothing);
    expect(find.textContaining('Amount:'), findsNothing);
    expect(find.text('Show me'), findsOneWidget);
  });

  testWidgets('a word moved by the button stays there when tapped twice',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '8,420.15');
    await answerName(tester, 'ABEBE', 'KEBEDE');
    await press(tester, '8,420.15');
    final move = tester.getCenter(find.text("No, it's my balance"));
    await tester.tapAt(move);
    await pass(tester, 150);
    await tester.tapAt(move);
    await moveOn(tester);
    expect(find.text('How much was the payment?'), findsOneWidget);
    expect(stateOf(tester, '8,420.15'), TeachWordState.answered);
  });

  group('with a screen reader', () {
    Future<void> readAloud(WidgetTester tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }

    ElevatedButton next(WidgetTester tester) => tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Next'),
        );

    testWidgets('no page moves by itself, and every question has a Next',
        (tester) async {
      await readAloud(tester);
      await openQuestions(tester, [example, sibling]);

      expect(next(tester).onPressed, isNull, reason: 'nothing to go on with');
      await answer(tester, 'Money out');
      expect(find.text('Did money come in or go out?'), findsOneWidget);
      await press(tester, 'Next');

      for (final (question, tapped) in [
        ('Which account number is yours?', '1000****5678'),
        ('How much was the payment?', '1,250.00'),
        ('Who got the money?', 'ABEBE'),
        ('What was your balance?', '8,420.15'),
        ('Is there a transaction number?', 'FT25301XK9'),
      ]) {
        expect(find.text(question), findsOneWidget);
        await answer(tester, tapped);
        await pass(tester, 3000);
        expect(find.text(question), findsOneWidget, reason: 'waits');
        expect(next(tester).onPressed, isNotNull);
        await press(tester, 'Next');
      }
      expect(find.text('Is this right?'), findsOneWidget);
    });

    testWidgets('words are buttons, and answers are read out', (tester) async {
      final semantics = tester.ensureSemantics();
      await readAloud(tester);
      await openQuestions(tester, [example, sibling]);
      // On the first question the message is only there to be read.
      expect(
        find.bySemanticsLabel(RegExp(r'^Dear Customer, your account')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.text('Did money come in or go out?')),
        containsSemantics(isLiveRegion: true, isHeader: true),
      );
      await press(tester, 'Money out');
      await press(tester, 'Next');
      await press(tester, "Mine isn't here");

      expect(
        tester.getSemantics(find.text('How much was the payment?')),
        containsSemantics(isLiveRegion: true, isHeader: true),
      );
      expect(
        tester.getSemantics(word('1,250.00')),
        containsSemantics(
          label: '1,250.00',
          isButton: true,
          isSelected: false,
          hasTapAction: true,
        ),
      );
      tester.semantics.tap(find.semantics.byLabel('1,250.00'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(word('1,250.00')),
        containsSemantics(
          label: 'Amount: 1,250.00',
          isButton: true,
          isSelected: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.text('Amount: 1,250.00')),
        containsSemantics(label: 'Amount: 1,250.00', isLiveRegion: true),
      );
      // A comma is nothing to stop at.
      expect(find.semantics.byLabel(','), findsNothing);
      semantics.dispose();
    });
  });
}
