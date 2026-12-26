import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_sender_picker_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_bank_sheet.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/_redesign/widgets/account_sheet_parts.dart';
import 'package:totals/_redesign/widgets/transaction_details_sheet.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/notification_intent_bus.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/widgets/inline_bank_selector.dart';

import 'made_up_inbox.dart';
import 'teach_questions.dart' show pass, word;
import 'teach_screens.dart' hide questionPage;

/// Whole ways through Teach a bank, on the screens as people get them, with
/// nothing but taps and typing. What each screen does by itself has its own
/// tests; these are about what happens between them.

const _dashenBankId = 4;

DateTime _at(int day, [int hour = 10]) => DateTime(2026, 12, day, hour);

const _names = ['Selam Tesfaye Bekele', 'Hana Girma Desta', 'Dawit Alemu Kassa'];

/// What a bank's own app sends after a transfer: long, with three charges.
InboxSms _transfer(int i) {
  final reference = '107LTWS26${4800 + i}WQ';
  return sms(
    'DB SuperApp',
    'Dear Abebe, you have successfully transferred ETB ${120 + i * 37}.00 '
    'from your account 5107******011 to ${_names[i % 3]} tele birr account '
    '+251911000111 on 2026-12-${23 - i} at 10:00:18 with transaction '
    'reference $reference. The service charge is ETB 5, VAT (15%) ETB 0.75 '
    'and DRRF (5%) ETB 0.25. Your current balance is ETB '
    '${1200 - i * 31}.${10 + i}.\n'
    'Download receipt: https://receipts.example.et/receipt/$reference\n'
    'Share us your feedback: https://forms.example.et/feedback\n'
    'Contact us on: 6333\n'
    'Thank you for using Lakeside Super app',
    _at(23 - i),
  );
}

InboxSms _received(int i) => sms(
      'DB SuperApp',
      'Dear Customer, your account 5107******011 has been credited with ETB '
      '${5000 + i * 250}.00 by ${['HANA GIRMA', 'ABDI TOLA'][i % 2]} on '
      '${22 - i}/12/2026. Your balance is ETB ${7000 + i * 11}.40.',
      _at(22 - i, 15),
    );

final List<InboxSms> _dashen = [
  for (var i = 0; i < 6; i++) _transfer(i),
  for (var i = 0; i < 3; i++) _received(i),
  for (var i = 0; i < 2; i++)
    sms(
      'DB SuperApp',
      'Your Lakeside Super app verification code is ${482913 + i * 7}. It '
          'expires in 5 minutes. Do not share it with anyone.',
      _at(12 - i, 7),
    ),
];

/// Who else writes to this phone.
final List<InboxSms> _others = [
  sms('HuluBeje', 'Payment received: ETB 460.00 for order HB101.', _at(18)),
  sms('+251911000333', 'I paid 1200.00 birr today, 300.00 remains.', _at(17)),
];

final Finder _boxes = find.descendant(
  of: find.byType(AccountField),
  matching: find.byType(TextField),
);

String _inBox(WidgetTester tester, int index) =>
    tester.widget<TextField>(_boxes.at(index)).controller!.text;

/// Scrolls to [target], as a person does before tapping it.
Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final element = tester.element(target);
  if (Scrollable.maybeOf(element) == null) return;
  await Scrollable.ensureVisible(element, alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await _scrollTo(tester, target);
  await tester.tap(target);
  await tester.pump();
}

/// Answers the question on screen with one tap, on a word of the message or on
/// a button, and waits for the next one to be there.
Future<void> _answer(WidgetTester tester, String text) async {
  final inMessage = word(text);
  await _tap(
    tester,
    inMessage.evaluate().isEmpty ? find.text(text) : inMessage.first,
  );
  await pass(tester, 900);
  await settle(tester);
}

/// The questions about [_transfer] 0, up to the last page. [amount] and
/// [balance] are what is tapped on those two.
Future<void> _answerTransfer(
  WidgetTester tester, {
  String amount = '120.00',
  String balance = '1200.10',
}) async {
  expect(find.text('Did money come in or go out?'), findsOneWidget);
  await _answer(tester, 'Money out');
  if (find.text('Which account number is yours?').evaluate().isNotEmpty) {
    await _answer(tester, '5107******011');
  }
  expect(find.text('How much was the payment?'), findsOneWidget);
  await _answer(tester, amount);
  expect(find.text('Who got the money?'), findsOneWidget);
  await _answer(tester, 'Selam');
  await _answer(tester, 'Bekele');
  await _answer(tester, 'Next');
  expect(find.text('What was your balance?'), findsOneWidget);
  await _answer(tester, balance);
  expect(find.text('Any fees?'), findsOneWidget);
  await _answer(tester, '5');
  await _answer(tester, '0.75');
  await _answer(tester, '0.25');
  await _answer(tester, 'Next');
  expect(find.text('Is there a transaction number?'), findsOneWidget);
  await _answer(tester, '107LTWS264800WQ');
  expect(find.text('Is this right?'), findsOneWidget);
}

/// Everything written on the screen, sentences in more than one ink too.
bool _says(WidgetTester tester, String text) =>
    find.text(text, findRichText: true).evaluate().isNotEmpty;

/// Saves wait for each other, so one that begins on the test's fake clock
/// would hold up the next test.
Future<void> _save(WidgetTester tester, {required Finder shown}) async {
  await tester.runAsync(() => tester.tap(bigButton('Save')));
  await settle(tester, gone: question, shown: shown);
}

/// From the list to the first question: "DB SuperApp" is Dashen.
Future<void> _pickDashen(WidgetTester tester) async {
  await _tap(tester, find.text('DB SuperApp'));
  await settle(tester, shown: find.byType(WhichBankSheet));
  await settle(tester, shown: find.text('Abay Bank'));
  await tester.enterText(find.byType(TextField), 'dash');
  await settle(tester);
  await _tap(tester, find.text('Dashen Bank'));
  await settle(tester, shown: question, gone: find.byType(WhichBankSheet));
}

/// Adds the account from the form on screen, as it was filled in.
Future<void> _addAccount(WidgetTester tester, {required Finder shown}) async {
  await _tap(tester, find.byType(AccountSheetButton));
  await settle(tester, gone: find.byType(AccountField), shown: shown);
}

Future<List<Transaction>> _payments(WidgetTester tester) async =>
    (await tester.runAsync(payments))!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_teach_journey_test'));

  const phone = Size(1080, 2340);

  screenTest(
      'from the list to the payments, then a second type, then a new SMS',
      (tester) async {
    await tester.runAsync(() => freshPhone([..._dashen, ..._others]));
    await openPage(tester, const TeachSenderPickerPage(), size: phone);
    await settle(tester, shown: find.text('DB SuperApp'));
    expect(find.text('9 payment messages'), findsOneWidget);
    expect(find.text('HuluBeje'), findsNothing);

    await _pickDashen(tester);
    expect(find.text('Dashen · 6 messages like this one'), findsOneWidget);
    await _answerTransfer(tester);
    for (final line in const [
      'Money went out.',
      'The payment was 120.00',
      'Your balance after this was 1,200.10',
      'It went to Selam Tesfaye Bekele.',
      'The fees were 6.00.',
      'Your account number is 5107******011.',
      'The transaction number is 107LTWS264800WQ.',
      'Totals can read all 6 messages like this one.',
    ]) {
      expect(_says(tester, line), isTrue, reason: line);
    }

    // One thing to do next, and the form has nothing left to type.
    await _save(tester, shown: find.text('One step left'));
    expect(find.text('3 messages not read yet'), findsOneWidget);
    expect(await _payments(tester), isEmpty);
    await _tap(tester, bigButton('Add Account'));
    await settle(tester, shown: find.byType(AccountField));
    expect(_inBox(tester, 0), '5107******011');
    expect(_inBox(tester, 1), 'Abebe');
    await _addAccount(tester, shown: find.text('6 payments added.'));
    expect(
      find.text('Totals can read 6 of 9 payment messages.'),
      findsOneWidget,
    );

    final saved = await _payments(tester);
    expect(
      [for (final payment in saved) payment.amount],
      [305, 268, 231, 194, 157, 120],
    );
    for (final payment in saved) {
      expect(payment.type, 'DEBIT');
      expect(payment.bankId, _dashenBankId);
      expect(payment.ownerAccountNumber, '5107******011');
      expect((payment.serviceCharge ?? 0) + (payment.vat ?? 0), 6);
    }
    expect(saved.last.receiver, 'Selam Tesfaye Bekele');
    expect(saved.last.reference, '107LTWS264800WQ');
    expect(double.parse(saved.last.currentBalance!), 1200.10);

    // What is left: the account is known by now, and isn't asked for again.
    await tester.pump(const Duration(seconds: 5));
    await _tap(tester, find.text('3 messages'));
    await settle(tester, shown: question);
    await _answer(tester, 'Money in');
    expect(find.text('How much was the payment?'), findsOneWidget);
    await _answer(tester, '5000.00');
    expect(find.text('Who sent you the money?'), findsOneWidget);
    await _answer(tester, 'HANA');
    await _answer(tester, 'GIRMA');
    await _answer(tester, 'Next');
    await _answer(tester, '7000.40');
    expect(find.text('Is this right?'), findsOneWidget);
    expect(_says(tester, 'Money came in.'), isTrue);
    expect(_says(tester, 'Your account number is 5107******011.'), isTrue);
    await _save(tester, shown: find.text('Saved. 3 payments added.'));
    expect(
      find.text('Totals can read all 9 payment messages.'),
      findsOneWidget,
    );
    expect(await _payments(tester), hasLength(9));

    // The next SMS comes in by itself.
    final next = sms(
      'DB SuperApp',
      _transfer(0)
          .body
          .replaceAll('ETB 120.00', 'ETB 75.50')
          .replaceAll('107LTWS264800WQ', '107LTWS264999WQ')
          .replaceAll('1200.10', '1118.60'),
      _at(24, 9),
    );
    await tester.runAsync(
      () => SmsService.processMessage(
        next.body,
        next.address,
        messageDate: next.date,
      ),
    );
    final now = await _payments(tester);
    expect(now, hasLength(10));
    final newest =
        now.singleWhere((payment) => payment.reference == '107LTWS264999WQ');
    expect(newest.amount, 75.50);
    expect(newest.ownerAccountNumber, '5107******011');
    final account = (await tester.runAsync(AccountRepository().getAccounts))!
        .singleWhere((account) => account.bank == _dashenBankId);
    expect(account.balance, 1118.60);

    // "See your payments" leads to this bank on Money.
    final asked = <NotificationIntent>[];
    final listening =
        NotificationIntentBus.instance.stream.listen(asked.add);
    await _tap(tester, bigButton('See your payments'));
    await waitUntil(tester, () => asked.isNotEmpty);
    unawaited(listening.cancel());
    expect((asked.single as OpenBankPaymentsIntent).bankId, _dashenBankId);

    // And the list knows it.
    await tester.tap(find.byTooltip('Back').first);
    await settle(tester, shown: find.text('TAUGHT BY YOU'));
    expect(find.text('Dashen Bank'), findsOneWidget);
    expect(find.text('DB SuperApp'), findsNothing);
  });

  screenTest(
      'the balance tapped as the amount: seen on the last page, and put right '
      'later from the payment', (tester) async {
    await tester.runAsync(() => freshPhone(_dashen));
    await openPage(tester, const TeachSenderPickerPage(), size: phone);
    await settle(tester, shown: find.text('DB SuperApp'));
    await _pickDashen(tester);
    await _answerTransfer(tester, amount: '1200.10', balance: '120.00');
    // Both numbers are said back, one above the other.
    expect(_says(tester, 'The payment was 1,200.10'), isTrue);
    expect(_says(tester, 'Your balance after this was 120.00'), isTrue);

    // Saved all the same.
    await _save(tester, shown: find.text('One step left'));
    await _tap(tester, bigButton('Add Account'));
    await settle(tester, shown: find.byType(AccountField));
    await _addAccount(tester, shown: find.text('6 payments added.'));
    final wrong = (await _payments(tester)).last;
    expect(wrong.amount, 1200.10);

    // Days later, on the payment itself.
    final provider = TransactionProvider();
    addTearDown(provider.dispose);
    await tester.runAsync(provider.loadData);
    final context = tester.element(find.byType(Scaffold).last);
    unawaited(
      showTransactionDetailsSheet(
        context: context,
        transaction: wrong,
        provider: provider,
      ),
    );
    await settle(tester, shown: find.text('Fix it'));
    await _tap(tester, find.text('Fix it'));
    await settle(tester, shown: question);
    await _answerTransfer(tester);
    await _save(tester, shown: find.text('Saved. 6 payments fixed.'));
    final fixed = await _payments(tester);
    expect(
      [for (final payment in fixed) payment.amount],
      [305, 268, 231, 194, 157, 120],
    );
    expect(double.parse(fixed.last.currentBalance!), 1200.10);
    // The sheet shows the payment as it is now.
    expect(find.text('- ETB 120.00'), findsOneWidget);
    expect(find.text('Selam Tesfaye Bekele'), findsOneWidget);
    expect(find.text('- ETB 1,200.10'), findsNothing);
  });

  screenTest(
      'a bank that is in no list, writes from a short number in Amharic, and '
      'never shows an account number', (tester) async {
    InboxSms out(int i) => sms(
          '8397',
          'ከሂሳብዎ ${500 + i * 25} ብር ወጪ ተደርጓል። ቀሪ ሂሳብ ${1200 + i * 3} ብር።',
          _at(21 - i),
        );
    InboxSms incoming(int i) => sms(
          '8397',
          'ወደ ሂሳብዎ ${900 + i * 100} ብር ገቢ ሆኗል። አሁን ያለዎት ${2100 + i} ብር ነው።',
          _at(17 - i),
        );
    await tester.runAsync(
      () => freshPhone([
        for (var i = 0; i < 4; i++) out(i),
        for (var i = 0; i < 2; i++) incoming(i),
        sms('8397', 'የማረጋገጫ ኮድዎ 4417 ነው። ለማንም አይስጡ።', _at(14)),
      ]),
    );
    await openPage(tester, const TeachSenderPickerPage(), size: phone);
    // Nothing looks like a bank, so everyone is there to choose from.
    await settle(tester, shown: find.text('8397'));
    expect(find.text('No new bank found in your SMS.'), findsOneWidget);
    await _tap(tester, find.text('8397'));
    await settle(tester, shown: find.text('Abay Bank'));
    await _tap(tester, find.text("My bank isn't in the list"));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Lake Bank');
    await settle(tester);
    await _tap(tester, bigButton('Continue'));

    // Totals doesn't know a payment here when it sees one.
    await settle(
      tester,
      shown: find.text('Which of these is about a payment?'),
    );
    await _tap(tester, find.textContaining('ከሂሳብዎ 500'));
    await settle(tester, shown: question);
    await _answer(tester, 'Money out');
    // No account number in the message: no question about it.
    expect(find.text('How much was the payment?'), findsOneWidget);
    await _answer(tester, '500');
    if (find.text('Who got the money?').evaluate().isNotEmpty) {
      await _answer(tester, "There's no name");
    }
    expect(find.text('What was your balance?'), findsOneWidget);
    await _answer(tester, '1200');
    expect(find.text('Is this right?'), findsOneWidget);
    expect(
      _says(tester, 'Totals can read all 4 messages like this one.'),
      isTrue,
    );
    await _save(tester, shown: find.text('One step left'));
    await _tap(tester, bigButton('Add Account'));
    await settle(tester, shown: find.byType(AccountField));
    expect(_inBox(tester, 0), '');
    expect(
      find.text(
        "Your messages don't show the number. The last 4 digits are enough.",
      ),
      findsOneWidget,
    );
    await tester.enterText(_boxes.at(0), '4412');
    await tester.enterText(_boxes.at(1), 'Abebe Kebede');
    await settle(tester);
    await _addAccount(tester, shown: find.text('4 payments added.'));
    final saved = await _payments(tester);
    expect(
      [for (final payment in saved) payment.amount],
      [575, 550, 525, 500],
    );
    expect(
      {for (final payment in saved) payment.ownerAccountNumber},
      {'4412'},
    );
    // Money in is worded another way, and stays unread until it's taught.
    expect(find.textContaining('ወደ ሂሳብዎ 900'), findsOneWidget);
  });

  screenTest(
      'from the Add Account form: teach the bank, and the form is there again, '
      'filled in', (tester) async {
    await tester.runAsync(() => freshPhone(_dashen));
    await openPage(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRedesignAddAccountSheet(context),
            child: const Text('New account'),
          ),
        ),
      ),
      size: phone,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New account'));
    await settle(tester, shown: find.byType(AccountField));
    await _tap(
      tester,
      find.text('Bank not supported? Teach Totals to read its SMS'),
    );
    await settle(tester, shown: find.text('DB SuperApp'));
    await _pickDashen(tester);
    await _answerTransfer(tester);
    await _save(tester, shown: find.text('One step left'));

    // This button goes back to the form that waits, instead of opening
    // another one over it.
    await _tap(tester, bigButton('Add Account'));
    await settle(
      tester,
      shown: find.byType(AccountField),
      gone: find.text('One step left'),
    );
    expect(find.byType(AccountField), findsNWidgets(2));
    expect(
      tester
          .widget<InlineBankSelector>(find.byType(InlineBankSelector))
          .selectedBankId,
      _dashenBankId,
    );
    expect(_inBox(tester, 0), '5107******011');
    expect(_inBox(tester, 1), 'Abebe');
    await _addAccount(tester, shown: find.text('Adding your payments…'));
    await settleImports(tester, _dashenBankId);
    expect(await _payments(tester), hasLength(6));
  });

  screenTest('two taps on everything do what one tap does', (tester) async {
    await tester.runAsync(() => freshPhone(_dashen));
    await openPage(tester, const TeachSenderPickerPage(), size: phone);
    await settle(tester, shown: find.text('DB SuperApp'));

    Future<void> twice(Finder target, {bool isSave = false}) async {
      await _scrollTo(tester, target);
      final at = tester.getCenter(target);
      if (isSave) {
        await tester.runAsync(() => tester.tapAt(at));
      } else {
        await tester.tapAt(at);
      }
      await tester.pump(const Duration(milliseconds: 140));
      await tester.tapAt(at);
      await pass(tester, 1000);
      await settle(tester);
    }

    // A row that opens in place doesn't close again.
    await twice(find.text("Don't see your bank?"));
    expect(
      find.text(
        'Totals needs at least one payment SMS from your bank on this phone.',
      ),
      findsOneWidget,
    );

    // The second tap comes when the sheet is on its way up, and lands beside
    // it. The sheet stays, and takes its time before that closes it.
    final row = tester.getCenter(find.text('DB SuperApp'));
    await tester.tapAt(row);
    for (var i = 0; i < 100; i++) {
      if (find.byType(WhichBankSheet).evaluate().isNotEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(row);
    await settle(tester, shown: find.text('Abay Bank'));
    await tester.tapAt(const Offset(200, 40));
    await settle(tester, gone: find.byType(WhichBankSheet));

    await twice(find.text('DB SuperApp'));
    await settle(tester, shown: find.text('Abay Bank'));
    await tester.enterText(find.byType(TextField), 'dash');
    await settle(tester);
    await twice(find.text('Dashen Bank'));
    await settle(tester, shown: question);
    expect(find.byType(TeachMessagePage, skipOffstage: false), findsOneWidget);
    expect(find.text('Did money come in or go out?'), findsOneWidget);
    await twice(find.text('Money out'));
    expect(find.text('Which account number is yours?'), findsOneWidget);
    await twice(word('5107******011'));
    expect(find.text('How much was the payment?'), findsOneWidget);
    await twice(word('120.00'));
    expect(find.text('Who got the money?'), findsOneWidget);
    await twice(find.text("There's no name"));
    expect(find.text('What was your balance?'), findsOneWidget);
    await twice(word('1200.10'));
    expect(find.text('Any fees?'), findsOneWidget);
    await twice(find.text('There are no fees'));
    expect(find.text('Is there a transaction number?'), findsOneWidget);
    await twice(word('107LTWS264800WQ'));
    expect(find.text('Is this right?'), findsOneWidget);
    expect(_says(tester, 'Money went out.'), isTrue);
    expect(_says(tester, 'The payment was 120.00'), isTrue);
    expect(_says(tester, 'There is no name.'), isTrue);
    await twice(bigButton('Save'), isSave: true);
    await settle(tester, gone: question, shown: find.text('One step left'));
    // The second tap on Save didn't open the form.
    expect(find.byType(AccountField), findsNothing);
    await twice(bigButton('Add Account'));
    await settle(tester, shown: find.byType(AccountField));
    expect(find.byType(AccountField), findsNWidgets(2));
    await twice(find.byType(AccountSheetButton));
    await settle(tester, shown: find.text('6 payments added.'));
    expect(
      (await tester.runAsync(AccountRepository().getAccounts))!
          .where((account) => account.bank == _dashenBankId),
      hasLength(1),
    );
    expect(await _payments(tester), hasLength(6));
  });
}
