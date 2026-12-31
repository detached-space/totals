import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_sms_sheet.dart';
import 'package:totals/_redesign/widgets/transaction_details_sheet.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// The page of a payment the bank sent two SMS about: "Fix it", and what the
/// user does there while something else changes the payment.

const _dashenId = 4;
const _names = ['SELAM TESFAYE', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _at(int day, [int second = 0]) =>
    DateTime(2026, 12, day, 9, 15, second);

InboxSms _alert(int amount, int day, String balance) => sms(
      'DashenBank',
      "Dear Customer, your account '5107******011' is debited with ETB "
          '$amount.00 on $day/12/2026 at 09:15:08 AM. Your current balance is '
          'ETB $balance. Dashen Bank - Always one step ahead!',
      _at(day, 8),
    );
InboxSms _receipt(int amount, String name, int day, String balance) => sms(
      'DB SuperApp',
      'Dear Abebe, you have successfully transferred ETB $amount.00 from your '
          'account 5107******011 to $name. Your current balance is ETB '
          '$balance.',
      _at(day),
    );

final _alerts = [
  _alert(120, 20, '1,200.10'),
  _alert(257, 18, '1,320.10'),
  _alert(394, 15, '1,577.10'),
];
final _receipts = [
  _receipt(120, _names[0], 20, '1,200.10'),
  _receipt(257, _names[1], 18, '1,320.10'),
  _receipt(394, _names[2], 15, '1,577.10'),
];

Map<SmsTemplateField, String> _receiptTaps({bool isSwapped = false}) => {
      SmsTemplateField.account: '5107******011',
      SmsTemplateField.amount: isSwapped ? '1,200.10' : '120.00',
      SmsTemplateField.counterparty: 'SELAM TESFAYE',
      SmsTemplateField.balance: isSwapped ? '120.00' : '1,200.10',
    };

/// Dashen with its payments, and then its app taught.
Future<void> _beginDashen({bool isSwapped = false}) async {
  await freshPhone([..._alerts, ..._receipts]);
  await registerWithOldPayments(_dashenId, '5107000000011');
  await teachAndBringIn(
    await bankWithId(_dashenId),
    _receipts,
    _receiptTaps(isSwapped: isSwapped),
    isCredit: false,
    source: sourceOf(_receipts),
  );
}

/// The page of [payment], over "Home".
Future<TransactionProvider> _openPayment(
  WidgetTester tester,
  Transaction payment, {
  Size size = const Size(1080, 3400),
}) async {
  await openPage(tester, const Scaffold(body: Text('Home')), size: size);
  await tester.pumpAndSettle();
  final provider = TransactionProvider();
  addTearDown(provider.dispose);
  await tester.runAsync(provider.loadData);
  unawaited(
    showTransactionDetailsSheet(
      context: tester.element(find.byType(Scaffold).last),
      transaction: payment,
      provider: provider,
      initiallyExpandCategory: true,
    ),
  );
  await settle(tester, shown: find.text('Transaction Details'));
  return provider;
}

Future<List<String>> _shown(WidgetTester tester) async => [
      for (final payment in (await tester.runAsync(payments))!)
        '${payment.amount} ${payment.receiver ?? payment.creditor} '
            '${payment.currentBalance} ${payment.note}',
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_payment_page_test'));

  screenTest('put right, it was one of the payments that were there already',
      (tester) async {
    late Transaction wrong;
    await tester.runAsync(() async {
      await _beginDashen(isSwapped: true);
      wrong = (await payments())
          .singleWhere((payment) => payment.amount == 1200.10);
    });
    await _openPayment(tester, wrong);
    await settle(tester, shown: find.text('Fix it'));
    await tester.tap(find.text('Fix it'));
    await settle(tester, shown: question);
    await answerAndSave(tester, _receiptTaps());
    await settle(tester, shown: find.text('Saved. 3 payments fixed.'));
    expect(find.textContaining('120.00'), findsWidgets);
    // With the SMS of its own.
    await settle(tester, shown: find.text('DashenBank'));

    // What is done on the page now is done to the right payment.
    await tester.enterText(
      find.widgetWithText(TextField, 'Add a note..'),
      'for the rent',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
    expect(await _shown(tester), [
      '394.0 DAWIT ALEMU 1577.10 null',
      '257.0 HANA GIRMA 1320.10 null',
      '120.0 SELAM TESFAYE 1200.10 for the rent',
    ]);
  });

  screenTest('put right, it was one the user had typed in', (tester) async {
    InboxSms debit(int amount, int day) => sms(
          'COOPayEBIRR',
          'Dear Abebe, your account 1000****5157 has been debited with ETB '
              '$amount.00 to HANA GIRMA. Your balance is ETB '
              '${2000 - amount}.10.',
          _at(day),
        );
    final type = [debit(120, 20), debit(257, 18)];
    Map<SmsTemplateField, String> taps(String amount, String balance) => {
          SmsTemplateField.account: '1000****5157',
          SmsTemplateField.amount: amount,
          SmsTemplateField.counterparty: 'HANA GIRMA',
          SmsTemplateField.balance: balance,
        };
    late Transaction wrong;
    await tester.runAsync(() async {
      await freshPhone(type);
      final bank = await seedListedBank();
      await addAccount(bank.id, '1000123455157');
      await TransactionRepository().saveTransaction(
        Transaction(
          amount: 120,
          reference: buildManualTransactionReference(bank.id, 1000),
          receiver: 'Hana, for lunch',
          time: _at(20).toIso8601String(),
          bankId: bank.id,
          type: 'DEBIT',
        ),
        skipAutoCategorization: true,
      );
      await teachAndBringIn(bank, type, taps('1880.10', '120.00'),
          isCredit: false);
      wrong = (await payments())
          .singleWhere((payment) => payment.amount == 1880.10);
    });
    await _openPayment(tester, wrong);
    await settle(tester, shown: find.text('Fix it'));
    await tester.tap(find.text('Fix it'));
    await settle(tester, shown: question);
    await answerAndSave(tester, taps('120.00', '1880.10'));
    // Nothing is left to show on this page.
    await settle(tester, gone: find.text('Transaction Details'));
    expect(find.text('Saved. 2 payments fixed.'), findsOneWidget);
    expect(await _shown(tester), [
      '257.0 HANA GIRMA 1743.10 null',
      '120.0 Hana, for lunch null null',
    ]);
  });

  screenTest('put right, it has more to show, and the page goes on',
      (tester) async {
    // The balance and the fee come as rows of their own, above "Fix it".
    InboxSms got(int day) => sms(
          'COOPayEBIRR',
          'Dear Abebe, ETB ${100 + day}.00 for you from ${_names[day % 3]}. '
              'The fee was ETB 2.50. Now you have ETB ${5000 + day}.10.',
          _at(day),
        );
    late Transaction wrong;
    await tester.runAsync(() async {
      final type = [got(20), got(18)];
      await freshPhone(type);
      final bank = await seedListedBank();
      await addAccount(bank.id, '1000123455157');
      await teachAndBringIn(
        bank,
        type,
        {
          SmsTemplateField.amount: '120.00',
          SmsTemplateField.counterparty: _names[20 % 3],
        },
        isCredit: false,
      );
      wrong = (await payments()).last;
    });
    await _openPayment(tester, wrong);
    await settle(tester, shown: find.text('Fix it'));
    expect(find.text('Service Charge'), findsNothing);
    await tester.tap(find.text('Fix it'));
    await settle(tester, shown: question);
    await answerAndSave(
      tester,
      {
        SmsTemplateField.amount: '120.00',
        SmsTemplateField.counterparty: _names[20 % 3],
        SmsTemplateField.fee: '2.50',
        SmsTemplateField.balance: '5020.10',
      },
      isCredit: true,
    );
    await settle(tester, shown: find.text('Saved. 2 payments fixed.'));
    expect(find.text('Service Charge'), findsOneWidget);
    // It takes taps again.
    await tester.tap(find.text('Fix it'));
    await settle(tester, shown: question);
  });

  screenTest('the page still shows a payment that new answers took out',
      (tester) async {
    late Transaction wrong;
    await tester.runAsync(() async {
      await _beginDashen(isSwapped: true);
      wrong = (await payments())
          .singleWhere((payment) => payment.amount == 1200.10);
    });
    await _openPayment(tester, wrong);
    await settle(tester, shown: find.text('Fix it'));
    // Saved on the bank's page a moment ago.
    await tester.runAsync(
      () async => teachAndBringIn(
        await bankWithId(_dashenId),
        _receipts,
        _receiptTaps(),
        isCredit: false,
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Add a note..'),
      'for the rent',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
    // It's for the one that stays, and the other one isn't back.
    expect(await _shown(tester), [
      '394.0 DAWIT ALEMU 1577.10 null',
      '257.0 HANA GIRMA 1320.10 null',
      '120.0 SELAM TESFAYE 1200.10 for the rent',
    ]);
  });

  screenTest('the second SMS is from another bank by now', (tester) async {
    late Transaction payment;
    await tester.runAsync(() async {
      await _beginDashen();
      final service = CustomPatternService.instance;
      await service.deletePattern((await service.customPatterns()).single);
      final source = (await service.loadSources(force: true))
          .singleWhere((source) => source.address == 'DB SuperApp');
      final own =
          await service.newCustomBank(name: 'My App', address: 'DB SuperApp');
      await teach(
        own,
        _receipts.first,
        _receiptTaps(),
        isCredit: false,
        type: _receipts,
        source: source,
      );
      payment = (await payments()).last;
    });
    await _openPayment(tester, payment);
    await settle(tester, shown: find.text('Fix it'));
    await tester.tap(find.text('Fix it'));
    // Dashen's own SMS says the rest, so nothing about deleting the payment.
    await settle(
      tester,
      shown: find.text(
        'The second SMS about this payment belongs to My App now.',
      ),
    );
    expect(question, findsNothing);
  });

  screenTest('two quick taps on the lower SMS are one answer', (tester) async {
    InboxSms notice(int day) => sms(
          'COOPayEBIRR',
          'Dear Abebe, you sent ETB ${100 + day}.00 to HANA GIRMA today.',
          _at(day),
        );
    InboxSms alert(int day) => sms(
          'COOPayEBIRR',
          'Your account 1000****5157 has been debited with ETB '
              '${100 + day}.00. Your balance is ETB ${5000 - day}.10.',
          _at(day, 30),
        );
    late Transaction payment;
    await tester.runAsync(() async {
      final notices = [notice(20), notice(18)];
      final alerts = [alert(20), alert(18)];
      await freshPhone([...notices, ...alerts]);
      final bank = await seedListedBank();
      await addAccount(bank.id, '1000123455157');
      await teachAndBringIn(
          bank,
          alerts,
          const {
            SmsTemplateField.account: '1000****5157',
            SmsTemplateField.amount: '120.00',
            SmsTemplateField.balance: '4980.10',
          },
          isCredit: false);
      await teachAndBringIn(
          bank,
          notices,
          const {
            SmsTemplateField.amount: '120.00',
            SmsTemplateField.counterparty: 'HANA',
          },
          isCredit: false);
      payment = (await payments()).last;
    });
    await _openPayment(tester, payment, size: const Size(1080, 2400));
    await settle(tester, shown: find.text('Fix it'));
    await tester.ensureVisible(find.text('Fix it'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Fix it'));
    await settle(tester, shown: find.byType(WhichSmsSheet));
    final lower = find.descendant(
      of: find.byType(WhichSmsSheet),
      matching: find.textContaining('Dear Abebe, you sent'),
    );
    final place = tester.getCenter(lower);
    await tester.tapAt(place);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tapAt(place);
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, startsWith('Dear Abebe, you'));
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    // The payment's page is still there, and nothing else is.
    expect(find.text('Transaction Details'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    // It takes taps again.
    await tester.tap(find.text('Fix it'));
    await settle(tester, shown: find.byType(WhichSmsSheet));
  });

  screenTest('closed while it looks: no question comes after that',
      (tester) async {
    late MadeUpInbox inbox;
    late Transaction payment;
    await tester.runAsync(() async {
      await _beginDashen();
      inbox = SmsInbox.instance as MadeUpInbox;
      payment = (await payments()).last;
    });
    await _openPayment(tester, payment);
    await settle(tester, shown: find.text('Fix it'));
    final gate = Completer<void>();
    inbox.gate = gate.future;
    await tester.tap(find.text('Fix it'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('One moment…'), findsOneWidget);
    Navigator.of(tester.element(find.text('One moment…'))).pop();
    await tester.pump(const Duration(milliseconds: 20));
    gate.complete();
    await settle(tester, gone: find.text('Transaction Details'));
    expect(question, findsNothing);
  });

  screenTest('nor on the page of a bank', (tester) async {
    late TeachSource source;
    late MadeUpInbox inbox;
    await tester.runAsync(() async {
      inbox = await freshPhone(_receipts);
      source = (await CustomPatternService.instance.loadSources()).single;
    });
    expect(inbox.messages, hasLength(3));
    final bank = (await tester.runAsync(() => bankWithId(_dashenId)))!;
    await openPage(tester, TeachKindsPage(source: source, bank: bank));
    // Before anything was looked up.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    Navigator.of(tester.element(find.byType(TeachKindsPage))).pop();
    await tester.pump(const Duration(milliseconds: 10));
    await settle(tester, gone: find.byType(TeachKindsPage));
    expect(question, findsNothing);
    expect(find.byType(TeachMessagePage), findsNothing);
  });

  group("the bank's second SMS comes while the page is open", () {
    // The app's SMS, without a balance.
    InboxSms receipt(int amount, String name, int day) => sms(
          'DB SuperApp',
          'Dear Abebe, you have successfully transferred ETB $amount.00 to '
              '$name. Thank you for using Dashen Super App.',
          _at(day),
        );
    for (final isAlertFirst in [true, false]) {
      screenTest(
          isAlertFirst ? 'and brings the name' : 'and brings the balance',
          (tester) async {
        final both = [
          _alert(500, 22, '700.10'),
          receipt(500, 'MERON TADESSE', 22),
        ];
        final [first, second] = isAlertFirst ? both : both.reversed.toList();
        Future<void> arrives(InboxSms message) => SmsService.processMessage(
              message.body,
              message.address,
              messageDate: message.date,
              allowRemoteBankFetch: false,
            );
        late Transaction payment;
        await tester.runAsync(() async {
          final receipts = [
            receipt(120, _names[0], 20),
            receipt(257, _names[1], 18),
          ];
          await freshPhone([..._alerts, ...receipts]);
          await registerWithOldPayments(_dashenId, '5107000000011');
          await teachAndBringIn(
            await bankWithId(_dashenId),
            receipts,
            const {
              SmsTemplateField.amount: '120.00',
              SmsTemplateField.counterparty: 'SELAM TESFAYE',
            },
            isCredit: false,
            source: sourceOf(receipts),
          );
          await arrives(first);
          payment = (await payments()).last;
        });
        expect(payment.amount, 500);
        final provider = await _openPayment(tester, payment);
        await settle(tester, shown: find.text('Groceries'));
        await tester.runAsync(() async {
          await arrives(second);
          await provider.loadData();
        });
        await tester.ensureVisible(find.text('Groceries'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.text('Groceries'));
        await settle(tester);
        final now = (await tester.runAsync(payments))!.last;
        expect(now.categoryId, isNotNull);
        expect(now.receiver, 'MERON TADESSE');
        expect(now.currentBalance, '700.10');
      });
    }
  });
}
