import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_view.dart';

import 'teach_questions.dart';

/// The questions, their answers, and the way back and forth between them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('asks one question at a time and picks nothing itself',
      (tester) async {
    await openQuestions(tester, [example, sibling]);

    expect(find.text('Siinqee · 2 messages like this one'), findsOneWidget);
    expect(find.text('Did money come in or go out?'), findsOneWidget);
    expect(find.text('It came into my account'), findsOneWidget);
    expect(find.text('It went out of my account'), findsOneWidget);
    for (final label in ['AMOUNT', 'ACCOUNT', 'TO', 'BALANCE', 'REF']) {
      expect(find.text(label), findsNothing, reason: label);
    }

    // "Show me" explains, but doesn't answer.
    await press(tester, 'Show me');
    expect(find.text('It says “debited”, so money went out.'), findsOneWidget);
    await answer(tester, 'Money out');

    expect(find.text('Which account number is yours?'), findsOneWidget);
    expect(
      find.text('Tap it. It often has stars, like 1000****5678.'),
      findsOneWidget,
    );
    expect(find.text("Mine isn't here"), findsOneWidget);
    await answer(tester, '1000****5678');

    expect(find.text('How much was the payment?'), findsOneWidget);
    expect(
      find.text('Tap the amount without fees, not your balance.'),
      findsOneWidget,
    );
    expect(find.text('AMOUNT'), findsNothing);
    await answer(tester, '1,250.00');

    expect(find.text('Who got the money?'), findsOneWidget);
    expect(find.text('Tap the first word of the name.'), findsOneWidget);
    expect(find.text("There's no name"), findsOneWidget);
    await press(tester, 'ABEBE');
    expect(find.text('To: ABEBE'), findsOneWidget);
    expect(
      find.text('If the name is longer, tap its last word too.'),
      findsOneWidget,
    );
    await press(tester, 'KEBEDE');
    expect(find.text('To: ABEBE KEBEDE'), findsOneWidget);
    await press(tester, 'Next');

    expect(find.text('What was your balance?'), findsOneWidget);
    expect(
      find.text('Tap the money left in your account after this.'),
      findsOneWidget,
    );
    expect(find.text("There's no balance"), findsOneWidget);
    await answer(tester, '8,420.15');

    // No number is left for a fee, so that question doesn't come.
    expect(find.text('Is there a transaction number?'), findsOneWidget);
    expect(find.text('Tap the receipt or reference number.'), findsOneWidget);
    expect(find.text("There's no number"), findsOneWidget);
    await answer(tester, 'FT25301XK9');

    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.text('It went to ABEBE KEBEDE.'), findsOneWidget);
    expect(find.text('−300.00'), findsOneWidget, reason: 'reads the sibling');
    expect(
      find.text('Totals can read both messages like this one.'),
      findsOneWidget,
    );
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('the line above says how many messages the answers are for',
      (tester) async {
    await openQuestions(tester, [example]);
    expect(find.text('Siinqee · 1 message like this one'), findsOneWidget);
    await openQuestions(tester, [example, sibling], leftOver: true);
    expect(
      find.text('Siinqee · 2 messages, worded differently'),
      findsOneWidget,
    );
    await openQuestions(tester, [example], leftOver: true);
    expect(
      find.text('Siinqee · 1 message, worded differently'),
      findsOneWidget,
    );
  });

  testWidgets('a wrong tap says why, and a second tap takes an answer back',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await press(tester, 'account');
    expect(find.text("That's not an account number."), findsOneWidget);
    expect(
      find.text("If yours isn't in the message, tap “Mine isn't here”."),
      findsOneWidget,
    );
    await press(tester, "Mine isn't here");

    expect(find.text('How much was the payment?'), findsOneWidget);
    await press(tester, 'debited');
    expect(find.text("That's not a number."), findsOneWidget);
    expect(find.text('How much was the payment?'), findsOneWidget);
    await press(tester, 'Show me');
    expect(find.text('AMOUNT'), findsNothing, reason: 'hints never pick');

    await tester.tap(word('1,250.00'));
    await pass(tester, 200);
    expect(find.text('AMOUNT'), findsOneWidget);
    // A change of mind before it moves on.
    await pass(tester, 250);
    await tester.tap(word('1,250.00'));
    await moveOn(tester);
    expect(find.text('AMOUNT'), findsNothing);
    expect(find.text('How much was the payment?'), findsOneWidget);
  });

  testWidgets('a whole amount is not offered as the account number',
      (tester) async {
    String transfer(String amount, String name, String reference) =>
        'Dear Customer, you have transferred ETB $amount to $name on '
        '27/10/2026. Ref: $reference. Thank you for banking with us.';
    await openQuestions(tester, [
      transfer('5000', 'ABEBE KEBEDE', 'FT25301XK9'),
      transfer('12500', 'SELAM CAFE', 'FT25300AB12'),
    ]);
    await answer(tester, 'Money out');
    // No account number in it: straight to the amount.
    expect(find.text('How much was the payment?'), findsOneWidget);
    await answer(tester, '5000');
    expect(find.text('Who got the money?'), findsOneWidget);
  });

  testWidgets('a name with a small number in the middle is one name',
      (tester) async {
    String paid(String amount, String shop, int day) =>
        'Dear Customer, you have paid ETB $amount to $shop on $day/12/2026. '
        'Ref: FT263${10 + day}QANHJ. Balance: ETB 900.0$day.';
    await openQuestions(tester, [
      paid('150.00', 'HILLTOP 22 CAFE', 5),
      paid('75.50', 'SHOP 7', 4),
      paid('40.00', 'HANA GIRMA', 3),
    ]);
    await answer(tester, 'Money out');
    await answer(tester, '150.00');
    expect(find.text('Who got the money?'), findsOneWidget);
    await press(tester, 'HILLTOP');
    await press(tester, 'CAFE');
    expect(find.text('To: HILLTOP 22 CAFE'), findsOneWidget);
    await press(tester, 'Next');
    await answer(tester, '900.05');
    await answer(tester, 'FT26315QANHJ');
    expect(find.text('It went to HILLTOP 22 CAFE.'), findsOneWidget);
    expect(
      find.text('Totals can read all 3 messages like this one.'),
      findsOneWidget,
    );
  });

  testWidgets('an account after a # and a date with dots can be taught',
      (tester) async {
    String message(String amount, String place, String date, String balance) =>
        'Dear Customer, your A/C #1000****5678 has been debited with ETB '
        '$amount at $place $date. Balance: ETB $balance.';
    await openQuestions(tester, [
      message('1,250.00', 'Bole', '27.10.2026', '8,420.15'),
      message('300.00', 'Piassa', '26.10.2026', '9,670.15'),
      message('75.50', 'Merkato', '25.10.2026', '9,970.15'),
    ]);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await press(tester, "There's no name");
    await answer(tester, '8,420.15');

    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.text("Totals couldn't follow this one"), findsNothing);
    expect(
      find.text('Totals can read all 3 messages like this one.'),
      findsOneWidget,
    );
  });

  testWidgets('teaches an Amharic message, name and all', (tester) async {
    await openQuestions(tester, amharicType);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');

    // "Show me" finds the name by what changes between the messages.
    expect(find.text('Who got the money?'), findsOneWidget);
    await press(tester, 'Show me');
    expect(
      find.text(
        'These words change from one message to the next, so they are likely '
        'the name.',
      ),
      findsOneWidget,
    );
    await answerName(tester, 'ለአበበ', 'ከበደ');
    await answer(tester, '8,420.15');
    await answer(tester, 'FT25301XK9');

    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.text('It went to ለአበበ ከበደ.'), findsOneWidget);
    expect(
      find.text('Totals can read both messages like this one.'),
      findsOneWidget,
    );
  });

  testWidgets('a name grows and shrinks at both ends', (tester) async {
    await openQuestions(tester, longType);
    await answer(tester, 'Money out');
    await answer(tester, '5107******011');
    await answer(tester, '1,300.00');
    expect(find.text('Who got the money?'), findsOneWidget);

    await press(tester, 'SELAM');
    expect(find.text('TO'), findsOneWidget);
    // Two taps are enough for a name of any length.
    await press(tester, 'BEKELE');
    expect(find.text('To: SELAM TESFAYE BEKELE'), findsOneWidget);
    expect(stateOf(tester, 'TESFAYE'), TeachWordState.picked);
    // The last word again takes it off.
    await press(tester, 'BEKELE');
    expect(find.text('To: SELAM TESFAYE'), findsOneWidget);
    // Not over a number or into the next sentence: that's a new start.
    await press(tester, 'charge');
    expect(find.text('To: charge'), findsOneWidget);
    await press(tester, 'SELAM');
    expect(find.text('To: SELAM'), findsOneWidget);
    // And the only word takes the name back.
    await press(tester, 'SELAM');
    expect(find.text('TO'), findsNothing);
    expect(find.text("There's no name"), findsOneWidget);
    // Still on the same question: nothing moves on by itself.
    await pass(tester, 2000);
    expect(find.text('Who got the money?'), findsOneWidget);
  });

  group('fees', () {
    Future<void> upToFees(WidgetTester tester) async {
      await openQuestions(tester, feesType);
      await answer(tester, 'Money out');
      // No account number in this message, so that question doesn't come.
      expect(find.text('How much was the payment?'), findsOneWidget);
      await answer(tester, '1,250.00');
      await answerName(tester, 'ABEBE', 'KEBEDE');
      await answer(tester, '8,408.15');
      expect(find.text('Any fees?'), findsOneWidget);
      expect(
        find.text('Tap each fee or VAT the bank charged.'),
        findsOneWidget,
      );
    }

    testWidgets('one tap marks each of them, and the note adds them up',
        (tester) async {
      await upToFees(tester);
      await press(tester, '10.00');
      expect(find.text('Fees: 10.00'), findsOneWidget);
      expect(
        find.text('Tap the next one, if there is one.'),
        findsOneWidget,
      );
      await press(tester, '1.50');
      await press(tester, '0.50');
      expect(find.text('Fees: 12.00'), findsOneWidget);
      expect(find.text('FEE'), findsNWidgets(2));
      // The message says VAT right before that one.
      expect(word('VAT'), findsNWidgets(2), reason: 'a word, and the name');

      // A payment has room for three.
      await press(tester, '1,262.00');
      expect(find.text('Totals can add three fees at most.'), findsOneWidget);
      expect(stateOf(tester, '1,262.00'), TeachWordState.lit);
      await press(tester, 'Next');

      // Nothing left that looks like a reference: straight to the last page.
      expect(find.text('Is this right?'), findsOneWidget);
      expect(find.text('The fees were 12.00.'), findsOneWidget);
      expect(
        find.text('Totals can read both messages like this one.'),
        findsOneWidget,
      );
    });

    testWidgets('a second tap takes one off again', (tester) async {
      await upToFees(tester);
      await press(tester, '10.00');
      await press(tester, '1.50');
      await press(tester, '10.00');
      expect(find.text('Fees: 1.50'), findsOneWidget);
      expect(stateOf(tester, '10.00'), TeachWordState.lit);
      await press(tester, '1.50');
      expect(find.textContaining('Fees:'), findsNothing);
      expect(find.text('Next'), findsNothing);
      await press(tester, 'There are no fees');
      expect(find.text('Is this right?'), findsOneWidget);
      expect(find.text('There are no fees.'), findsOneWidget);
    });

    testWidgets('each is kept where Totals counts it', (tester) async {
      // In any order, and also when none of them is called VAT.
      await upToFees(tester);
      await press(tester, '1.50');
      await press(tester, '0.50');
      await press(tester, '1,262.00');
      expect(find.text('Fees: 1,264.00'), findsOneWidget);
      await press(tester, '10.00');
      expect(find.text('Totals can add three fees at most.'), findsOneWidget);
      await press(tester, 'Next');
      expect(find.text('The fees were 1,264.00.'), findsOneWidget);
    });
  });

  testWidgets(
      "a number that's in the other messages too can't be the transaction "
      'number', (tester) async {
    await openQuestions(tester, agentType);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await answerName(tester, 'ABEBE', 'KEBEDE');
    await answer(tester, '8,420.15');
    expect(find.text('Is there a transaction number?'), findsOneWidget);

    // The agent's number is in every message. Picked as the transaction
    // number, Totals would keep one payment and drop the rest as copies.
    await press(tester, '771204');
    expect(find.text("That's in your other messages too."), findsOneWidget);
    expect(find.text('REF'), findsNothing);
    // Nor can a word.
    await press(tester, 'Customer');
    await press(tester, 'Ref');
    expect(find.text("That's in your other messages too."), findsOneWidget);
    await press(tester, 'KEBEDE');
    expect(find.text('You tapped ABEBE KEBEDE as the name.'), findsOneWidget);

    await answer(tester, 'FT25301XK9');
    expect(find.text('Is this right?'), findsOneWidget);
    expect(
      find.text('Totals can read all 3 messages like this one.'),
      findsOneWidget,
    );
  });

  group('a grey word', () {
    /// "How much was the payment?" answered with the balance, and on to the
    /// question about the balance.
    Future<void> balanceAsAmount(WidgetTester tester) async {
      await openQuestions(tester, [example, sibling]);
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      await answer(tester, '8,420.15');
      await answerName(tester, 'ABEBE', 'KEBEDE');
      expect(find.text('What was your balance?'), findsOneWidget);
    }

    testWidgets('says what it was tapped as, and a tap never moves it',
        (tester) async {
      await openQuestions(tester, [example, sibling]);
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      // An account number can't be the amount, so there's nothing to offer.
      await press(tester, '1000****5678');
      expect(
        find.text('You tapped 1000****5678 as your account number.'),
        findsOneWidget,
      );
      expect(find.textContaining("No, it's"), findsNothing);

      await answer(tester, '1,250.00');
      await press(tester, '1,250.00');
      expect(find.text('You tapped 1,250.00 as the amount.'), findsOneWidget);
      // Nor can a number be a name.
      expect(find.textContaining("No, it's"), findsNothing);
      await answerName(tester, 'ABEBE', 'KEBEDE');

      for (var tap = 0; tap < 3; tap++) {
        await press(tester, '1,250.00');
      }
      expect(find.text("No, it's my balance"), findsOneWidget);
      expect(stateOf(tester, '1,250.00'), TeachWordState.answered);
      expect(find.text('BALANCE'), findsNothing);
      // The whole name, also when one word of it is tapped.
      await press(tester, 'KEBEDE');
      expect(
        find.text('You tapped ABEBE KEBEDE as the name.'),
        findsOneWidget,
      );
      expect(find.textContaining("No, it's"), findsNothing);

      await answer(tester, '8,420.15');
      await press(tester, '8,420.15');
      expect(find.text('You tapped 8,420.15 as your balance.'), findsOneWidget);
      expect(find.textContaining("No, it's"), findsNothing);
    });

    testWidgets('moves by the button, and the amount is asked for next',
        (tester) async {
      await balanceAsAmount(tester);
      await press(tester, '8,420.15');
      expect(find.text('You tapped 8,420.15 as the amount.'), findsOneWidget);
      await tester.tap(find.text("No, it's my balance"));
      await tester.pumpAndSettle();
      expect(stateOf(tester, '8,420.15'), TeachWordState.picked);
      expect(find.text('Balance: 8,420.15'), findsOneWidget);
      await moveOn(tester);

      expect(find.text('How much was the payment?'), findsOneWidget);
      expect(stateOf(tester, '8,420.15'), TeachWordState.answered);
      await answer(tester, '1,250.00');
      // The name was answered already: on to what is left.
      expect(find.text('Is there a transaction number?'), findsOneWidget);
      await answer(tester, 'FT25301XK9');
      expect(find.text('The payment was 1,250.00'), findsOneWidget);
      expect(find.text('Your balance after this was 8,420.15'), findsOneWidget);
    });

    testWidgets('when both questions had an answer the two change places',
        (tester) async {
      await balanceAsAmount(tester);
      await answer(tester, '1,250.00');
      await answer(tester, 'FT25301XK9');
      // Only noticed on the last page.
      expect(find.text('The payment was 8,420.15'), findsOneWidget);
      expect(find.text('Your balance after this was 1,250.00'), findsOneWidget);
      await press(tester, 'The payment was 8,420.15');
      expect(find.text('How much was the payment?'), findsOneWidget);
      await press(tester, '1,250.00');
      expect(
        find.text('You tapped 1,250.00 as your balance.'),
        findsOneWidget,
      );
      await tester.tap(find.text("No, it's the amount"));
      await tester.pumpAndSettle();
      expect(find.text('Amount: 1,250.00'), findsOneWidget);
      expect(find.text('Balance: 8,420.15'), findsOneWidget);
      await moveOn(tester);

      expect(find.text('Is this right?'), findsOneWidget);
      expect(find.text('The payment was 1,250.00'), findsOneWidget);
      expect(find.text('Your balance after this was 8,420.15'), findsOneWidget);
    });

    testWidgets('a whole amount tapped as the account is no dead end',
        (tester) async {
      // With one other message any number could be the account.
      String transfer(String amount, String name, String balance) =>
          'You have transferred $amount to $name. Balance $balance';
      await openQuestions(tester, [
        transfer('5000', 'ABEBE KEBEDE', '8420'),
        transfer('300', 'SELAM CAFE', '9670'),
      ]);
      await answer(tester, 'Money out');
      await answer(tester, '5000');
      expect(find.text('How much was the payment?'), findsOneWidget);
      await press(tester, '5000');
      expect(
        find.text('You tapped 5000 as your account number.'),
        findsOneWidget,
      );
      await tester.tap(find.text("No, it's the amount"));
      await moveOn(tester);
      await answerName(tester, 'ABEBE', 'KEBEDE');
      await answer(tester, '8420');
      expect(find.text('The payment was 5,000.00'), findsOneWidget);
      expect(
        find.text("Your account number isn't in the message."),
        findsOneWidget,
      );
    });

    testWidgets('a fee tapped as the balance can become a fee', (tester) async {
      await openQuestions(tester, feesType);
      await answer(tester, 'Money out');
      await answer(tester, '1,250.00');
      await answerName(tester, 'ABEBE', 'KEBEDE');
      await answer(tester, '10.00');
      expect(find.text('Any fees?'), findsOneWidget);
      await press(tester, '10.00');
      await press(tester, "No, it's a fee");
      expect(find.text('Fees: 10.00'), findsOneWidget);
      await press(tester, 'Next');
      expect(find.text('There is no balance.'), findsOneWidget);
      expect(find.text('The fees were 10.00.'), findsOneWidget);
    });
  });

  group('back', () {
    testWidgets('goes to the question before and keeps its answer',
        (tester) async {
      final closed = await openQuestions(tester, [example, sibling]);
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      await answer(tester, '1,250.00');
      expect(find.text('Who got the money?'), findsOneWidget);

      await _back(tester);
      expect(find.text('How much was the payment?'), findsOneWidget);
      expect(find.text('AMOUNT'), findsOneWidget, reason: 'the answer stays');
      expect(find.text('Next'), findsOneWidget);

      // The phone's back button does the same.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Which account number is yours?'), findsOneWidget);
      await _back(tester);
      expect(find.text('Did money come in or go out?'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      expect(closed.done, isFalse);
    });

    testWidgets('three questions and one other answer, then on where it was',
        (tester) async {
      await openQuestions(tester, [example, sibling]);
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      await answer(tester, '1,250.00');
      await answerName(tester, 'ABEBE', 'KEBEDE');
      expect(find.text('What was your balance?'), findsOneWidget);
      await _back(tester);
      await _back(tester);
      await _back(tester);
      expect(find.text('Which account number is yours?'), findsOneWidget);
      await press(tester, "1000****5678");
      await press(tester, "Mine isn't here");

      expect(find.text('What was your balance?'), findsOneWidget);
      expect(find.text('ACCOUNT'), findsNothing);
      expect(find.text('AMOUNT'), findsOneWidget);
      expect(find.text('TO'), findsOneWidget);
      await answer(tester, '8,420.15');
      await answer(tester, 'FT25301XK9');
      expect(
        find.text("Your account number isn't in the message."),
        findsOneWidget,
      );
      expect(find.text('It went to ABEBE KEBEDE.'), findsOneWidget);
    });

    testWidgets('without a new answer the old one comes back', (tester) async {
      await openQuestions(tester, [example, sibling]);
      await answerAll(tester);
      await press(tester, 'The payment was 1,250.00');
      await press(tester, '1,250.00');
      expect(find.text('AMOUNT'), findsNothing);
      await _back(tester);
      expect(find.text('Is this right?'), findsOneWidget);
      expect(find.text('The payment was 1,250.00'), findsOneWidget);
    });

    testWidgets(
        'from the first question it leaves, but asks when there is '
        'something to lose', (tester) async {
      final closed = await openQuestions(tester, [example, sibling]);
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      await _back(tester);
      await _back(tester);
      await _back(tester);
      expect(find.text('Stop teaching this message?'), findsOneWidget);
      await press(tester, 'Keep going');
      expect(find.text('Did money come in or go out?'), findsOneWidget);
      await press(tester, 'Next');
      expect(find.text('How much was the payment?'), findsOneWidget);
      expect(find.text('ACCOUNT'), findsOneWidget);
      expect(closed.done, isFalse);

      // The same for "No money came in or went out".
      await _back(tester);
      await _back(tester);
      await press(tester, 'No money came in or went out');
      expect(find.text('Stop teaching this message?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Stop'));
      await tester.pumpAndSettle();
      expect(closed.result, isA<TeachNotAPayment>());
    });

    testWidgets('leaves at once when nothing was answered', (tester) async {
      final closed = await openQuestions(tester, [example, sibling]);
      await _back(tester);
      expect(closed.done, isTrue);
      expect(closed.result, isNull);
    });
  });

  testWidgets('stopping asks first once something is answered', (tester) async {
    final closed = await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');

    await tester.tap(find.byTooltip('Stop'));
    await tester.pumpAndSettle();
    expect(find.text('Stop teaching this message?'), findsOneWidget);
    await press(tester, 'Keep going');
    expect(find.text('Which account number is yours?'), findsOneWidget);
    expect(closed.done, isFalse);

    await tester.tap(find.byTooltip('Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Stop'));
    await tester.pumpAndSettle();
    expect(closed.done, isTrue);
    expect(closed.result, isNull, reason: 'nothing saved');
  });

  testWidgets(
      'stopping in the moment before the next question waits for the '
      'answer', (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await tester.tap(word('1000****5678'));
    await pass(tester, 300);
    await tester.tap(find.byTooltip('Stop'));
    await pass(tester, 2000);
    await press(tester, 'Keep going');
    expect(find.text('Which account number is yours?'), findsOneWidget);
    await press(tester, 'Next');
    expect(find.text('How much was the payment?'), findsOneWidget);
  });

  testWidgets('a word is never the transaction number', (tester) async {
    // Nothing to compare it with here.
    await openQuestions(tester, [example]);
    await answer(tester, 'Money out');
    await press(tester, "Mine isn't here");
    await answer(tester, '1,250.00');
    await press(tester, "There's no name");
    await answer(tester, '8,420.15');
    while (find.text('Is there a transaction number?').evaluate().isEmpty) {
      await press(tester, 'There are no fees');
    }
    await press(tester, 'Ref');
    expect(find.text("That's not a transaction number."), findsOneWidget);
    expect(find.text('REF'), findsNothing);
    await answer(tester, 'FT25301XK9');
    expect(
      find.text('The transaction number is FT25301XK9.'),
      findsOneWidget,
    );
  });

  testWidgets('"No money came in or went out" closes and says so',
      (tester) async {
    final closed = await openQuestions(tester, [example, sibling]);
    await press(tester, 'No money came in or went out');
    expect(closed.done, isTrue);
    expect(closed.result, isA<TeachNotAPayment>());
  });

  testWidgets('money in after all: the other party is who it came from',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answerAll(tester);
    await press(tester, 'Money went out.');
    expect(find.text('Did money come in or go out?'), findsOneWidget);
    await answer(tester, 'Money in');
    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.text('Money came in.'), findsOneWidget);
    expect(find.text('It came from ABEBE KEBEDE.'), findsOneWidget);
    expect(find.text('+300.00'), findsOneWidget);
    expect(
      find.text('Totals can read both messages like this one.'),
      findsOneWidget,
    );
  });
}

Future<void> _back(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Back'));
  await pass(tester, 420);
  await tester.pumpAndSettle();
}

String _agentMessage(
  String amount,
  String name,
  String date,
  String balance,
  String reference,
) =>
    'Dear Customer, your account 1000****5678 has been debited with ETB '
    '$amount to $name on $date at agent 771204. Balance: ETB $balance. Ref: '
    '$reference';

final agentType = [
  _agentMessage(
      '1,250.00', 'ABEBE KEBEDE', '27/10/2026', '8,420.15', 'FT25301XK9'),
  _agentMessage(
      '300.00', 'SELAM CAFE PLC', '26/10/2026', '9,670.15', 'FT25300AB12'),
  _agentMessage('75.50', 'HANA GIRMA', '25/10/2026', '9,970.15', 'FT25299ZZ7Q'),
];
