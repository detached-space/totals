import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_questions.dart' hide example;

const _sender = 'COOPayEBIRR';

InboxSms _debit(int day, String amount, String name, String balance,
        {String account = '1000****5678', String more = ''}) =>
    sms(
      _sender,
      'Dear Customer, your account $account has been debited with ETB $amount '
      'to $name$more. Balance: ETB $balance.',
      DateTime(2026, 11, day, 9),
    );

InboxSms _credit(int day, String amount, String name, String balance,
        {String account = '1000****5678', String more = ''}) =>
    sms(
      _sender,
      'Dear Customer, your account $account has been credited with ETB $amount '
      'by $name$more. Balance: ETB $balance.',
      DateTime(2026, 11, day, 9),
    );

/// Taps Save and waits for the page to close. Saves wait for each other, so
/// one that begins on the test's fake clock would hold up the next test.
Future<void> _save(WidgetTester tester, Closed closed) async {
  final save = find.text('Save');
  await tester.runAsync(() => tester.tap(save));
  final watch = Stopwatch()..start();
  while (!closed.done && watch.elapsed < const Duration(seconds: 15)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

/// What Save puts in the database, and what the next round knows from it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_teach_save_test'));

  final debits = [
    _debit(3, '1,250.00', 'ABEBE KEBEDE', '8,420.15'),
    _debit(2, '300.00', 'SELAM CAFE', '9,670.15'),
    _debit(1, '75.50', 'TOMOCA COFFEE', '9,970.15'),
  ];
  final credits = [
    _credit(5, '5,000.00', 'MERON TADESSE', '13,420.15'),
    _credit(4, '800.00', 'HANA GIRMA', '9,220.15'),
  ];

  late Bank bank;

  Future<List<CustomSmsPattern>> begin(WidgetTester tester,
      {Future<void> Function()? taught}) async {
    await tester.runAsync(() async {
      await freshPhone([...debits, ...credits]);
      bank = (await CustomPatternService.instance.catalogBanks())
          .singleWhere((bank) => bank.id == listedBankId);
      await taught?.call();
    });
    return (await tester
        .runAsync(CustomPatternService.instance.customPatterns))!;
  }

  Future<Closed> open(WidgetTester tester, List<InboxSms> type) async {
    final closed = await showStart(
      tester,
      TeachMessagePage(
        source: sourceOf(type, bank: bank),
        bank: bank,
        example: type.first,
        siblings: type.skip(1).toList(),
      ),
    );
    await tester.tap(find.text('Start'));
    // What was taught before is read while the first question is open.
    for (var round = 0; round < 12; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpAndSettle();
    return closed;
  }

  Future<SavedPattern> teachDebits() => teach(
        bank,
        debits.first,
        {
          SmsTemplateField.amount: '1,250.00',
          SmsTemplateField.account: '1000****5678',
          SmsTemplateField.balance: '8,420.15',
        },
        isCredit: false,
        type: debits,
      );

  testWidgets('Save closes the page with what was saved', (tester) async {
    expect(await begin(tester), isEmpty);
    final closed = await open(tester, debits);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await answerName(tester, 'ABEBE', 'KEBEDE');
    await answer(tester, '8,420.15');
    expect(
      find.text('Totals can read all 3 messages like this one.'),
      findsOneWidget,
    );
    await _save(tester, closed);

    final saved = (closed.result! as TeachSaved).saved;
    expect(saved.replaced, isEmpty);
    expect(saved.pattern.type, 'DEBIT');
    expect(saved.pattern.hasAccount, isTrue);
    final patterns =
        (await tester.runAsync(CustomPatternService.instance.customPatterns))!;
    expect(patterns.single.id, saved.pattern.id);
    expect(patterns.single.exampleBody, debits.first.body);
  });

  testWidgets('new answers to the same message take the place of the old ones',
      (tester) async {
    // Taught with the balance as the amount.
    final old = await begin(
      tester,
      taught: () => teach(
        bank,
        debits[1],
        {SmsTemplateField.amount: '9,670.15'},
        isCredit: false,
        type: debits,
      ),
    );
    expect(old, hasLength(1));
    final closed = await open(tester, debits);
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    await press(tester, "There's no name");
    await answer(tester, '8,420.15');
    await _save(tester, closed);

    final saved = (closed.result! as TeachSaved).saved;
    expect(saved.replaced.single.id, old.single.id);
  });

  testWidgets('a number that is none of their accounts at the bank is pointed '
      'out: it may be the wrong bank', (tester) async {
    Future<void> upToTheLastPage(List<String> accounts) async {
      await begin(
        tester,
        taught: () async {
          for (final number in accounts) {
            await addAccount(listedBankId, number);
          }
        },
      );
      await open(tester, debits);
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      await answer(tester, '1,250.00');
      await press(tester, "There's no name");
      await answer(tester, '8,420.15');
      expect(find.text('Is this right?'), findsOneWidget);
    }

    final note = find.textContaining('in Totals');
    await upToTheLastPage(['1000987659911']);
    expect(
      find.text('Your CBO account in Totals is 1000987659911.'),
      findsOneWidget,
    );
    // It says so, and stands in nobody's way.
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );

    await upToTheLastPage(['1000987659911', '2000111122223']);
    expect(
      find.text(
        'Your CBO accounts in Totals are 1000987659911, 2000111122223.',
      ),
      findsOneWidget,
    );

    // One of them fits, or could: nothing to say.
    await upToTheLastPage(['1000987659911', '1000123455678']);
    expect(note, findsNothing);
    await upToTheLastPage(['5678']);
    expect(note, findsNothing);
    await upToTheLastPage([]);
    expect(note, findsNothing);
  });

  group('the account number from an earlier round', () {
    testWidgets('is labelled, shown at the end, and changed with a tap',
        (tester) async {
      await begin(tester, taught: teachDebits);
      await open(tester, credits);
      // Not while the first question is open.
      expect(find.text('ACCOUNT'), findsNothing);
      await answer(tester, 'Money in');
      expect(find.text('How much was the payment?'), findsOneWidget);
      expect(find.text('ACCOUNT'), findsOneWidget);

      // Nor does the way back lead to a question that never came.
      await tester.tap(find.byTooltip('Back'));
      await pass(tester, 420);
      await tester.pumpAndSettle();
      expect(find.text('Did money come in or go out?'), findsOneWidget);
      // Nothing was tapped yet, so there's nothing to lose.
      await press(tester, 'Next');

      await answer(tester, '5,000.00');
      await answerName(tester, 'MERON', 'TADESSE');
      await answer(tester, '13,420.15');
      expect(
        find.text('Your account number is 1000****5678.'),
        findsOneWidget,
      );
      await press(tester, 'Your account number is 1000****5678.');
      expect(find.text('Which account number is yours?'), findsOneWidget);
      await press(tester, '1000****5678');
      await press(tester, "Mine isn't here");
      expect(
        find.text("Your account number isn't in the message."),
        findsOneWidget,
      );
    });

    testWidgets('only when it is there to the letter', (tester) async {
      await begin(tester, taught: teachDebits);
      await open(tester, [
        _credit(5, '5,000.00', 'MERON TADESSE', '13,420.15',
            account: '1000****9911'),
        _credit(4, '800.00', 'HANA GIRMA', '9,220.15', account: '1000****9911'),
      ]);
      await answer(tester, 'Money in');
      expect(find.text('Which account number is yours?'), findsOneWidget);
      expect(find.text('ACCOUNT'), findsNothing);
    });

    testWidgets('two of their own in one message are asked about',
        (tester) async {
      await begin(
        tester,
        taught: () async {
          await teachDebits();
          final other = [
            _credit(8, '90.00', 'HANA GIRMA', '900.00',
                account: '2000****1122'),
            _credit(7, '45.00', 'SELAM CAFE', '810.00',
                account: '2000****1122'),
          ];
          await teach(
            bank,
            other.first,
            {
              SmsTemplateField.amount: '90.00',
              SmsTemplateField.account: '2000****1122',
            },
            isCredit: true,
            type: other,
          );
        },
      );
      await open(tester, [
        _debit(9, '500.00', 'your account 2000****1122', '7,920.15'),
        _debit(8, '100.00', 'your account 2000****1122', '8,420.15'),
      ]);
      await answer(tester, 'Money out');
      expect(find.text('Which account number is yours?'), findsOneWidget);
    });

    testWidgets('not an amount that was once tapped as the account',
        (tester) async {
      const wrong = 'You have transferred ETB 5000 to HANA GIRMA.';
      final type = [
        sms(_sender, wrong, DateTime(2026, 11, 9)),
        sms(_sender, 'You have transferred ETB 700 to SELAM CAFE.',
            DateTime(2026, 11, 8)),
      ];
      await begin(
        tester,
        taught: () => teach(
          bank,
          sms(_sender, 'Paid 5000 with card 5000 today, thank you.',
              DateTime(2026, 11, 7)),
          {SmsTemplateField.amount: '5000', SmsTemplateField.account: '5000'},
          isCredit: false,
          type: const [],
          source: sourceOf(type, bank: bank),
        ),
      );
      await open(tester, type);
      await answer(tester, 'Money out');
      expect(find.text('ACCOUNT'), findsNothing);
      expect(find.text('How much was the payment?'), findsOneWidget);
    });
  });
}
