import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_bank_flow.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_bank_sheet.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'made_up_inbox.dart';
import 'teach_screens.dart';

InboxSms _out(String sender, int day) => sms(
      sender,
      'Dear Customer, your account 1000****5678 has been debited with ETB '
      '${100 + day}.50 to HANA GIRMA on $day/11/2026. Balance: ETB '
      '${9000 - day * 10}.15. Ref: FT26${300 + day}X9',
      DateTime(2026, 11, day, 9),
    );

Map<SmsTemplateField, String> _taps(int day) => {
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.amount: '${100 + day}.50',
      SmsTemplateField.counterparty: 'HANA GIRMA',
      SmsTemplateField.balance: '${9000 - day * 10}.15',
      SmsTemplateField.reference: 'FT26${300 + day}X9',
    };

/// A page with one button that does [onTap].
Widget _button(Future<void> Function(BuildContext context) onTap) => Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => onTap(context),
            child: const Text('Go'),
          ),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_teach_doors_test'));

  screenTest(
      'the server can pause and restore teaching on an open account form',
      (tester) async {
    await tester.runAsync(() => freshPhone());
    await openPage(
      tester,
      _button((context) => showRedesignAddAccountSheet(context)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go'));
    final link = find.text('Bank not supported? Teach Totals to read its SMS');
    await settle(tester, shown: link);
    await tester.runAsync(() => CustomPatternConstants.remember(false));
    await tester.pump();
    expect(link, findsNothing);
    await tester.runAsync(() => CustomPatternConstants.remember(true));
    await tester.pump();
    expect(link, findsOneWidget);
  });

  screenTest(
      'from the Add Account form through the questions, and back to it with '
      'the bank picked', (tester) async {
    await tester.runAsync(
      () => freshPhone([
        for (var day = 3; day >= 1; day--) _out('SIINQEE', day),
      ]),
    );
    await openPage(
      tester,
      _button((context) => showRedesignAddAccountSheet(context)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go'));
    final link = find.text('Bank not supported? Teach Totals to read its SMS');
    await settle(tester, shown: link);
    expect(find.text('Siinqee Bank'), findsNothing);
    await tester.tap(link);
    await settle(tester, shown: find.text('Siinqee Bank'));
    await tester.tap(find.text('Siinqee Bank'));
    // Its name says which bank it is.
    await settle(tester, shown: question);
    expect(find.byType(WhichBankSheet, skipOffstage: false), findsNothing);
    await answerAndSave(tester, _taps(3));
    await settle(tester, shown: find.text('One step left'));
    expect(
      find.text('Add your Siinqee account to see your payments.'),
      findsOneWidget,
    );

    await tester.tap(bigButton('Add Account'));
    await settle(
      tester,
      shown: find.text('Account Number'),
      gone: find.byType(TeachKindsPage),
    );
    expect(find.text('Siinqee Bank'), findsOneWidget);
    expect(link, findsNothing, reason: 'Totals can read this bank now');
  });

  screenTest('a message from elsewhere opens on itself', (tester) async {
    late final TeachSource source;
    final messages = [
      for (var day = 5; day >= 1; day--) _out('SIINQEE', day),
    ];
    await tester.runAsync(() async {
      await freshPhone(messages);
      source = await CustomPatternService.instance.sourceForMessage(
        address: 'SIINQEE',
        body: messages[2].body,
      );
    });
    Object? result = 'still open';
    await openPage(
      tester,
      _button(
        (context) async => result = await openTeachBank(
          context,
          source,
          exampleBody: messages[2].body,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go'));
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, messages[2].body);
    expect(questionPage(tester).siblings, hasLength(4));

    // Who saves something and leaves says which bank it was.
    await answerAndSave(tester, _taps(3));
    await settle(tester, shown: find.text('One step left'));
    await tester.tap(find.byTooltip('Back').last);
    await settle(tester, shown: find.text('Go'));
    expect(result, 28);
  });

  testWidgets('the note about the payments that came in', (tester) async {
    late BuildContext context;
    await openPage(
      tester,
      Builder(
        builder: (inner) {
          context = inner;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpAndSettle();
    String? note(
      int added,
      int fixed,
      int leftAlone, {
      int completed = 0,
      bool save = true,
    }) =>
        paymentsNote(
          context,
          PaymentsImportResult(
            added: added,
            completed: completed,
            fixed: fixed,
            leftAlone: leftAlone,
          ),
          afterSave: save,
        );
    expect(note(19, 0, 0, save: false), '19 payments added.');
    expect(note(1, 0, 0, save: false), '1 payment added.');
    expect(note(0, 0, 0, save: false), isNull);
    expect(note(0, 0, 0), 'Saved.');
    expect(note(5, 0, 0), 'Saved. 5 payments added.');
    expect(note(1, 0, 0), 'Saved. 1 payment added.');
    expect(note(0, 3, 0), 'Saved. 3 payments fixed.');
    expect(note(0, 1, 0), 'Saved. 1 payment fixed.');
    expect(note(2, 3, 0), 'Saved. 2 payments added. 3 payments fixed.');
    // From a second SMS about them: there was nothing wrong.
    expect(
      note(7, 0, 0, completed: 103),
      'Saved. 7 payments added. 103 payments have more details now.',
    );
    expect(
      note(0, 0, 0, completed: 1, save: false),
      '1 payment has more details now.',
    );
    expect(
      note(0, 3, 1),
      'Saved. 3 payments fixed. 1 payment is split, shared or part of a loan, '
      "so Totals didn't change it. Please check it.",
    );
    expect(
      note(0, 0, 2),
      'Saved. 2 payments are split, shared or part of a loan, so Totals '
      "didn't change them. Please check them.",
    );
  });
}
