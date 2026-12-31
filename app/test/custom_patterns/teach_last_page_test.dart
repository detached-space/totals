import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_last_page.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/theme/app_calendar_option.dart';

import 'teach_questions.dart';

/// "Is this right?": the answers said back, the SMS, and what else the round
/// would read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// The lines of the card with the answers, from top to bottom.
  List<String> lines(WidgetTester tester) => [
        for (final line
            in tester.widget<TeachLastPage>(find.byType(TeachLastPage)).lines)
          line.blanks.entries.fold(
            line.sentence.replaceAll('*', ''),
            (text, blank) => text.replaceAll('{${blank.key}}', blank.value),
          ),
      ];

  Future<void> answerLong(WidgetTester tester) async {
    await answer(tester, 'Money out');
    await answer(tester, '5107******011');
    await answer(tester, '1,300.00');
    await answerName(tester, 'SELAM', 'BEKELE');
    await answer(tester, '86.91');
    await press(tester, '5');
    await press(tester, '0.75');
    await press(tester, '0.25');
    await press(tester, 'Next');
    await answer(tester, '107LTWS2634800WQ');
  }

  testWidgets('says every answer back in a sentence, value in bold',
      (tester) async {
    await openQuestions(tester, longType);
    await answerLong(tester);

    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.text('Tap a line to change it.'), findsOneWidget);
    expect(lines(tester), [
      'Money went out.',
      'The payment was 1,300.00',
      'Your balance after this was 86.91',
      'It went to SELAM TESFAYE BEKELE.',
      'The fees were 6.00.',
      'Your account number is 5107******011.',
      'The transaction number is 107LTWS2634800WQ.',
    ]);
    for (final line in lines(tester)) {
      expect(find.text(line), findsOneWidget, reason: line);
    }

    // The value stands out, and the two numbers people mix up are bigger.
    TextStyle? styleOf(String line, String part) {
      final text = tester.widget<Text>(find.text(line)).textSpan! as TextSpan;
      return text.children!
          .whereType<TextSpan>()
          .singleWhere((span) => span.text == part)
          .style;
    }

    expect(styleOf('Money went out.', 'went out')?.fontWeight, FontWeight.w800);
    final payment = styleOf('The payment was 1,300.00', '1,300.00')!;
    final balance = styleOf('Your balance after this was 86.91', '86.91')!;
    final fees = styleOf('The fees were 6.00.', '6.00')!;
    expect(payment.fontWeight, FontWeight.w800);
    expect(payment.fontSize, balance.fontSize);
    expect(payment.fontSize, greaterThan(fees.fontSize ?? 14));
    expect(styleOf('The fees were 6.00.', 'The fees were '), isNull);

    // Nothing says that the answers are right, and there's no bar for it.
    expect(
      find.descendant(
        of: find.byType(TeachLastPage),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(TeachLastPage),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Icon && widget.color == AppColors.incomeSuccess ||
              widget is Text && widget.style?.color == AppColors.incomeSuccess,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('amounts are written the same way, however the SMS does',
      (tester) async {
    String message(String amount, String name, String balance) =>
        'You have transferred ETB $amount to $name. Your balance is ETB '
        '$balance.';
    await openQuestions(tester, [
      message('12500', 'ABEBE KEBEDE', '1200345.1'),
      message('300', 'SELAM CAFE', '9670'),
    ]);
    await answer(tester, 'Money out');
    await answer(tester, '12500');
    await answerName(tester, 'ABEBE', 'KEBEDE');
    await answer(tester, '1200345.1');
    expect(find.text('The payment was 12,500.00'), findsOneWidget);
    expect(
      find.text('Your balance after this was 1,200,345.10'),
      findsOneWidget,
    );
  });

  testWidgets('what was skipped keeps its line, what never came has none',
      (tester) async {
    // No number in these can be an account.
    await openQuestions(tester, feesType);
    await answer(tester, 'Money out');
    await answer(tester, '1,250.00');
    await press(tester, "There's no name");
    await press(tester, "There's no balance");
    await press(tester, 'There are no fees');
    expect(lines(tester), [
      'Money went out.',
      'The payment was 1,250.00',
      'There is no balance.',
      'There is no name.',
      'There are no fees.',
    ]);

    // And it can still be added.
    await press(tester, 'There is no name.');
    expect(find.text('Who got the money?'), findsOneWidget);
    await answerName(tester, 'ABEBE', 'KEBEDE');
    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.text('It went to ABEBE KEBEDE.'), findsOneWidget);
  });

  testWidgets('every line opens its question, and the answer leads back',
      (tester) async {
    await openQuestions(tester, longType);
    await answerLong(tester);
    for (final (line, question) in [
      ('Money went out.', 'Did money come in or go out?'),
      ('The payment was 1,300.00', 'How much was the payment?'),
      ('Your balance after this was 86.91', 'What was your balance?'),
      ('It went to SELAM TESFAYE BEKELE.', 'Who got the money?'),
      ('The fees were 6.00.', 'Any fees?'),
      (
        'Your account number is 5107******011.',
        'Which account number is yours?'
      ),
      (
        'The transaction number is 107LTWS2634800WQ.',
        'Is there a transaction number?'
      ),
    ]) {
      await press(tester, line);
      expect(find.text(question), findsOneWidget, reason: line);
      await press(tester, 'Next');
      expect(find.text('Is this right?'), findsOneWidget);
    }
    // A new answer goes back by itself.
    await press(tester, 'The fees were 6.00.');
    await press(tester, '0.25');
    await press(tester, 'Next');
    expect(find.text('The fees were 5.75.'), findsOneWidget);
    await press(tester, 'The transaction number is 107LTWS2634800WQ.');
    await press(tester, '107LTWS2634800WQ');
    await press(tester, "There's no number");
    expect(find.text('There is no transaction number.'), findsOneWidget);
  });

  testWidgets('long names go on to a second line', (tester) async {
    const name = 'ABEBE KEBEDE WOLDEMARIAM TRADING AND IMPORT EXPORT';
    await openQuestions(
      tester,
      [example.replaceFirst('ABEBE KEBEDE', name), sibling],
      size: const Size(360, 1600),
    );
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await answerName(tester, 'ABEBE', 'EXPORT');
    await answer(tester, '8,420.15');
    await answer(tester, 'FT25301XK9');
    final line = find.text('It went to $name.');
    expect(line, findsOneWidget);
    expect(tester.widget<Text>(line).maxLines, isNull);
    expect(
      tester.getSize(line).height,
      greaterThan(tester.getSize(find.text('Money went out.')).height * 1.5),
    );
  });

  testWidgets('an amount never breaks in the middle, however large the text',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    String paid(String amount, String name) => 'Paid ETB $amount to $name.';
    await openQuestions(
      tester,
      [paid('12500000', 'ABEBE KEBEDE'), paid('300', 'SELAM CAFE')],
      size: const Size(360, 3000),
    );
    await answer(tester, 'Money out');
    await answer(tester, '12500000');
    await press(tester, "There's no name");
    final line = find.text('The payment was 12,500,000.00');
    final number = (tester.widget<Text>(line).textSpan! as TextSpan)
        .children!
        .last as TextSpan;
    // Every letter of the test font is as wide as it is high.
    final width = number.style!.fontSize! * 2 * number.text!.length;
    expect(number.text, '12,500,000.00');
    expect(width, lessThanOrEqualTo(tester.getSize(line).width));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the SMS stands under it, up to the last tapped word',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await press(tester, "There's no name");
    await answer(tester, '8,420.15');
    await press(tester, "There's no number");

    final short = find.text(
      'Dear Customer, your account 1000****5678 has been debited with ETB '
      '1,250.00 to ABEBE KEBEDE on 27/10/2026. Balance: ETB 8,420.15. …',
    );
    expect(short, findsOneWidget);
    final spans = [
      for (final span
          in (tester.widget<Text>(short).textSpan! as TextSpan).children!)
        span as TextSpan,
    ];
    expect(
      [
        for (final span in spans)
          if (span.style?.fontWeight == FontWeight.w800) span.text,
      ],
      ['1000****5678', '1,250.00', '8,420.15'],
    );

    // A tap shows the rest, and one more puts it away.
    await tester.tap(short);
    await tester.pumpAndSettle();
    expect(find.text(example), findsOneWidget);
    await tester.tap(find.text(example));
    await tester.pumpAndSettle();
    expect(short, findsOneWidget);
  });

  group('what the round would read', () {
    /// Forty transfers, and some more of another type.
    List<String> transfers(int count) => [
          for (var i = 0; i < count; i++)
            'Dear Customer, your account 1000****5678 has been debited with '
                'ETB ${100 + i}.00 to NAME${String.fromCharCode(65 + i % 26)} '
                'SHOP${String.fromCharCode(65 + i ~/ 26)} on 0${1 + i % 9}/10/'
                '2026. Balance: ETB ${9000 - i}.15.',
        ];

    Future<void> answerTransfer(WidgetTester tester) async {
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      await answer(tester, '100.00');
      await answerName(tester, 'NAMEA', 'SHOPA');
      await answer(tester, '9000.15');
      expect(find.text('Is this right?'), findsOneWidget);
    }

    testWidgets('three others, newest first, then the whole list in place',
        (tester) async {
      await openQuestions(
        tester,
        transfers(60),
        size: const Size(415, 6000),
      );
      await answerTransfer(tester);
      expect(
        find.text('Totals can read all 60 messages like this one.'),
        findsOneWidget,
      );
      // Not the message itself: its amounts are in the lines above.
      expect(find.text('NAMEA SHOPA · Oct 27'), findsNothing);
      for (final (who, amount) in [
        ('NAMEB SHOPA · Oct 26', '−101.00'),
        ('NAMEC SHOPA · Oct 25', '−102.00'),
        ('NAMED SHOPA · Oct 24', '−103.00'),
      ]) {
        expect(find.text(who), findsOneWidget);
        expect(find.text(amount), findsOneWidget);
      }
      expect(find.text('−104.00'), findsNothing);

      await press(tester, 'See all 60');
      expect(find.text('NAMEA SHOPA'), findsOneWidget);
      expect(find.text('Oct 27 · Balance 9,000.15'), findsOneWidget);
      expect(find.textContaining('−'), findsNWidgets(25));
      await press(tester, 'Show more');
      expect(find.textContaining('−'), findsNWidgets(50));
      await press(tester, 'Show more');
      expect(find.textContaining('−'), findsNWidgets(60));
      expect(find.text('Show more'), findsNothing);
    });

    testWidgets('fees are in the list too', (tester) async {
      await openQuestions(
        tester,
        [
          for (final (amount, name) in [
            ('1,250.00', 'ABEBE KEBEDE'),
            ('300.00', 'SELAM CAFE'),
            ('75.50', 'HANA GIRMA'),
            ('640.00', 'TOMOCA COFFEE'),
            ('90.00', 'DAWIT ALEMU'),
          ])
            feesMessage(
                amount, name, '10.00', '1.50', '0.50', '0.00', '8,408.15'),
        ],
        size: const Size(415, 2600),
      );
      await answer(tester, 'Money out');
      await answer(tester, '1,250.00');
      await answerName(tester, 'ABEBE', 'KEBEDE');
      await answer(tester, '8,408.15');
      await press(tester, '10.00');
      await press(tester, '1.50');
      await press(tester, 'Next');
      await press(tester, 'See all 5');
      expect(
        find.text('Oct 27 · Fees 11.50 · Balance 8,408.15'),
        findsOneWidget,
      );
    });

    testWidgets('some are worded differently', (tester) async {
      const reversed = 'Dear Customer, a transfer from your account '
          '1000****5678 with ETB 40.00 could not be done, sorry for that.';
      await openQuestions(tester, [...transfers(6), reversed]);
      await answerTransfer(tester);
      expect(
        find.text(
          'Totals can read 6 of 7 messages like this one. The other one is '
          'worded differently. You can teach it later.',
        ),
        findsOneWidget,
      );
      expect(find.text('See all 6'), findsOneWidget);

      await openQuestions(tester, [...transfers(6), reversed, '$reversed.']);
      await answerTransfer(tester);
      expect(
        find.text(
          'Totals can read 6 of 8 messages like this one. The other 2 are '
          'worded differently. You can teach them later.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the only one so far', (tester) async {
      await openQuestions(tester, [example]);
      await answerAll(tester);
      expect(
        find.text('This is the only message like this so far.'),
        findsOneWidget,
      );
      expect(find.textContaining('See all'), findsNothing);
      expect(find.textContaining('Totals will also'), findsNothing);
    });

    testWidgets('and exactly how many of the other types it would take along',
        (tester) async {
      // The same words in another type, one that says something else, and one
      // that differs in the one word that matters.
      final elsewhere = [
        transfers(8)[6],
        transfers(8)[7],
        'Your code is 482913. Do not share it.',
        transfers(9)[8].replaceFirst('debited', 'credited'),
      ];
      await openQuestions(tester, transfers(5), elsewhere: elsewhere);
      await answerTransfer(tester);
      expect(
        find.text(
          'Totals will also read 2 other messages from Siinqee as money out.',
        ),
        findsOneWidget,
      );
      await press(tester, 'Money went out.');
      await answer(tester, 'Money in');
      expect(
        find.text(
          'Totals will also read 2 other messages from Siinqee as money in.',
        ),
        findsOneWidget,
      );

      await openQuestions(
        tester,
        transfers(5),
        elsewhere: elsewhere.skip(1).toList(),
      );
      await answerTransfer(tester);
      expect(
        find.text(
          'Totals will also read 1 other message from Siinqee as money out.',
        ),
        findsOneWidget,
      );

      await openQuestions(
        tester,
        transfers(5),
        elsewhere: elsewhere.skip(2).toList(),
      );
      await answerTransfer(tester);
      expect(find.textContaining('Totals will also read'), findsNothing);
    });
  });

  testWidgets("answers that can't be followed: which one, and what to do",
      (tester) async {
    // The name can't have the word in it that comes right after it.
    String paid(String amount, String name, String date) =>
        'Paid ETB $amount to $name on $date. Thank you.';
    await openQuestions(tester, [
      paid('20.00', 'HANA on SHIP', '27/10/2026'),
      paid('35.00', 'SELAM on BOAT', '26/10/2026'),
    ]);
    ElevatedButton save() => tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Save'),
        );
    await answer(tester, 'Money out');
    await answer(tester, '20.00');
    await answerName(tester, 'HANA', 'SHIP');

    expect(find.text("Totals couldn't follow this one"), findsOneWidget);
    expect(
      find.text('It mixes up the name with something else.'),
      findsOneWidget,
    );
    expect(find.textContaining('pattern'), findsNothing);
    expect(save().onPressed, isNull);

    // It clears the old answer first: a tap on a marked word takes it away.
    await press(tester, 'Pick it again');
    expect(find.text('Who got the money?'), findsOneWidget);
    expect(find.text('TO'), findsNothing);
    await answerName(tester, 'SHIP', 'SHIP');
    expect(find.text("Totals couldn't follow this one"), findsNothing);
    expect(find.text('It went to SHIP.'), findsOneWidget);
    expect(save().onPressed, isNotNull);

    // Back without a new answer leaves it as it was.
    await press(tester, 'It went to SHIP.');
    await press(tester, 'HANA');
    await press(tester, 'Next');
    expect(find.text("Totals couldn't follow this one"), findsOneWidget);
    await press(tester, 'Pick it again');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text("Totals couldn't follow this one"), findsOneWidget);
    expect(find.text('It went to HANA on SHIP.'), findsOneWidget);

    // The card goes, and a second tap isn't one on the line that moves up.
    final leaveOut = tester.getCenter(find.text('Leave it out'));
    await tester.tapAt(leaveOut);
    await pass(tester, 200);
    await tester.tapAt(leaveOut);
    await tester.pumpAndSettle();
    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.text("Totals couldn't follow this one"), findsNothing);
    expect(find.text('There is no name.'), findsOneWidget);
    expect(save().onPressed, isNotNull);
    await pass(tester, 500);
  });

  testWidgets(
      "a transaction number that repeats can't be saved, but picked again or "
      'left out', (tester) async {
    String message(String amount, String name, String reference) =>
        'Your account 1000****5678 has been debited with ETB $amount to $name '
        'at agent 771204. Ref: $reference';
    // With one other message there's no telling at the tap.
    await openQuestions(tester, [
      message('1,250.00', 'ABEBE KEBEDE', 'FT25301XK9'),
      message('300.00', 'SELAM CAFE', 'FT25300AB12'),
    ]);
    ElevatedButton save() => tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Save'),
        );
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await answerName(tester, 'ABEBE', 'KEBEDE');
    await press(tester, "There's no balance");
    await press(tester, 'There are no fees');
    await answer(tester, '771204');

    expect(find.text('Check the transaction number'), findsOneWidget);
    expect(
      find.text(
        '“771204” is in 2 of these messages. A transaction number is '
        'different for every payment, so Totals would keep only one of them.',
      ),
      findsOneWidget,
    );
    expect(save().onPressed, isNull);

    await press(tester, 'Pick another');
    expect(find.text('Is there a transaction number?'), findsOneWidget);
    expect(find.text('REF'), findsNothing);
    await answer(tester, 'FT25301XK9');
    expect(find.text('Check the transaction number'), findsNothing);
    expect(
      find.text('Totals can read both messages like this one.'),
      findsOneWidget,
    );
    expect(save().onPressed, isNotNull);

    // Or without one.
    await press(tester, 'The transaction number is FT25301XK9.');
    await answer(tester, '771204');
    expect(find.text('Check the transaction number'), findsOneWidget);
    await press(tester, 'Leave it out');
    expect(find.text('There is no transaction number.'), findsOneWidget);
    expect(save().onPressed, isNotNull);
  });

  testWidgets('dates are in the calendar the app is set to', (tester) async {
    await openQuestions(tester, [example, sibling]);
    expect(find.text('Oct 27'), findsOneWidget);
    final theme = Provider.of<ThemeProvider>(
      tester.element(find.text('Oct 27')),
      listen: false,
    );
    await theme.setAppCalendar(AppCalendarOption.ethiopian);
    await tester.pumpAndSettle();
    expect(find.text('Tik 17'), findsOneWidget);
    await answerAll(tester);
    expect(find.text('Tik 17'), findsOneWidget);
    expect(find.text('SELAM CAFE PLC · Tik 16'), findsOneWidget);
  });
}
