import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_sms_sheet.dart';
import 'package:totals/_redesign/widgets/fix_payment_row.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/transaction_sms_source_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _sender = 'COOPayEBIRR';

InboxSms _debit(String amount, String name, int day, String balance) => sms(
      _sender,
      'Dear Abebe, your account 1000****5157 has been debited with ETB '
      '$amount to $name. Your balance is ETB $balance.',
      DateTime(2026, 12, day, 9, 15),
    );

final _type = [
  _debit('120.00', 'SELAM TESFAYE', 20, '1,200.10'),
  _debit('257.00', 'HANA GIRMA', 18, '1,320.10'),
  _debit('394.00', 'DAWIT ALEMU', 15, '1,577.10'),
];

const _right = {
  SmsTemplateField.account: '1000****5157',
  SmsTemplateField.amount: '120.00',
  SmsTemplateField.counterparty: 'SELAM TESFAYE',
  SmsTemplateField.balance: '1,200.10',
};

/// The slip people make: the balance tapped as the amount.
const _swapped = {
  SmsTemplateField.account: '1000****5157',
  SmsTemplateField.amount: '1,200.10',
  SmsTemplateField.counterparty: 'SELAM TESFAYE',
  SmsTemplateField.balance: '120.00',
};

/// Taught once, with [taps], and the old payments brought in.
Future<Bank> _taught(Map<SmsTemplateField, String> taps) async {
  final bank = await seedListedBank();
  await addAccount(bank.id, '1000123455157');
  final saved =
      await teach(bank, _type.first, taps, isCredit: false, type: _type);
  await TaughtHistoryService.instance.bringIn(
    bankId: bank.id,
    saved: [saved.pattern],
    replaced: saved.replaced,
  );
  return bank;
}

TransactionSourceSms _smsOf(Transaction payment, InboxSms message) =>
    TransactionSourceSms(
      transactionReference: payment.reference,
      body: message.body,
      senderAddress: message.address,
      receivedAt: message.date,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('fix_payment_test'));

  group('which payments can be put right', () {
    test('ones read with the own answers, also with answers since replaced',
        () async {
      await freshPhone(_type);
      final service = CustomPatternService.instance;
      final bank = await _taught(_swapped);
      Future<bool> own(String body) =>
          service.isReadByOwnAnswers(bankId: bank.id, body: body);
      expect(await own(_type.first.body), isTrue);
      expect(await own('Dear Abebe, happy new year.'), isFalse);

      // The answers go. The payments they read are still there to put right.
      for (final pattern in await service.customPatterns()) {
        await service.deletePattern(pattern);
      }
      expect(await own(_type.first.body), isTrue);
    });

    test('not ones that Totals reads by itself', () async {
      await freshPhone();
      expect(
        await CustomPatternService.instance.isReadByOwnAnswers(
          bankId: 1,
          body: 'Dear Abebe your Account 1*********1234 has been debited with '
              'ETB600.00. Your Current Balance is ETB 20,140.00. Thank you '
              'for Banking with CBE!',
        ),
        isFalse,
      );
    });
  });

  test('the questions come with the other messages of the type', () async {
    final credit = sms(
      _sender,
      'Dear Abebe, you got ETB 5,000.00 from MERON TADESSE into your account '
      '1000****5157 today. Your balance is ETB 6,200.10.',
      DateTime(2026, 12, 21, 11),
    );
    final code = sms(
        _sender, 'Your code is 4417. Tell nobody.', DateTime(2026, 12, 12, 11));
    await freshPhone([..._type, credit, code]);
    final bank = await _taught(_right);
    final question = await CustomPatternService.instance.questionAbout(
      bankId: bank.id,
      address: _sender,
      body: _type[1].body,
    );
    expect(question!.bank.id, bank.id);
    expect(question.example.body, _type[1].body);
    expect(
      {for (final other in question.siblings) other.body},
      {_type[0].body, _type[2].body},
    );
    // A verification code must never reach the teaching questions.
    expect(
      {for (final other in question.unreadElsewhere) other.body},
      {credit.body},
    );

    // The SMS is gone from the phone: the question can still be asked.
    await freshInbox([credit]);
    final alone = await CustomPatternService.instance.questionAbout(
      bankId: bank.id,
      address: _sender,
      body: _type[1].body,
    );
    expect(alone!.example.body, _type[1].body);
    expect(alone.siblings, isEmpty);
  });

  /// The row under one payment, on a page of its own.
  Future<TransactionProvider> showRow(
    WidgetTester tester,
    Transaction payment,
    InboxSms message,
    ValueChanged<Transaction> onFixed,
  ) async {
    final provider = TransactionProvider();
    addTearDown(provider.dispose);
    final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
    addTearDown(theme.dispose);
    await tester.runAsync(provider.loadData);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: FixPaymentRow(
              transaction: payment,
              sms: _smsOf(payment, message),
              provider: provider,
              valueWidth: 160,
              onFixed: onFixed,
              onBusy: (_) {},
            ),
          ),
        ),
      ),
    );
    return provider;
  }

  /// Lets the database answer, until [done].
  Future<void> wait(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  bool shows(Finder finder) => finder.evaluate().isNotEmpty;

  testWidgets('one new answer puts every payment of the type right',
      (tester) async {
    late Bank bank;
    late Transaction wrong;
    await tester.runAsync(() async {
      await freshPhone(_type);
      bank = await _taught(_swapped);
      wrong = (await payments()).last;
    });
    expect(wrong.amount, 1200.10);

    Transaction? fixed;
    await showRow(tester, wrong, _type.first, (now) => fixed = now);
    await wait(tester, () => shows(find.text('Fix it')));
    expect(find.text('Something wrong?'), findsOneWidget);

    await tester.tap(find.text('Fix it'));
    await wait(tester, () => shows(find.byType(TeachMessagePage)));
    final page = tester.widget<TeachMessagePage>(find.byType(TeachMessagePage));
    expect(page.example.body, _type.first.body);
    expect(page.siblings, hasLength(2));

    // The questions, answered right this time.
    late SavedPattern saved;
    await tester.runAsync(() async {
      saved =
          await teach(bank, _type.first, _right, isCredit: false, type: _type);
    });
    Navigator.of(tester.element(find.byType(TeachMessagePage)))
        .pop(TeachSaved(saved));
    await wait(tester, () => fixed != null && shows(find.text('Fix it')));

    expect(fixed!.reference, wrong.reference);
    expect(fixed!.amount, 120);
    expect(find.text('Saved. 3 payments fixed.'), findsOneWidget);
    late List<Transaction> now;
    await tester.runAsync(() async => now = await payments());
    expect([for (final payment in now) payment.amount], [394, 257, 120]);
  });

  testWidgets('stopping halfway changes nothing', (tester) async {
    late Transaction payment;
    await tester.runAsync(() async {
      await freshPhone(_type);
      await _taught(_right);
      payment = (await payments()).last;
    });
    Transaction? fixed;
    await showRow(tester, payment, _type.first, (now) => fixed = now);
    await wait(tester, () => shows(find.text('Fix it')));
    await tester.tap(find.text('Fix it'));
    await wait(tester, () => shows(find.byType(TeachMessagePage)));
    Navigator.of(tester.element(find.byType(TeachMessagePage))).pop();
    await wait(tester, () => shows(find.text('Something wrong?')));
    expect(find.text('Fix it'), findsOneWidget);
    expect(fixed, isNull);
  });

  testWidgets('"no money came in or went out" stops messages like it',
      (tester) async {
    late Transaction payment;
    await tester.runAsync(() async {
      await freshPhone(_type);
      await _taught(_right);
      payment = (await payments()).last;
    });
    await showRow(tester, payment, _type.first, (_) {});
    await wait(tester, () => shows(find.text('Fix it')));
    await tester.tap(find.text('Fix it'));
    await wait(tester, () => shows(find.byType(TeachMessagePage)));
    Navigator.of(tester.element(find.byType(TeachMessagePage)))
        .pop(const TeachNotAPayment());
    await wait(
      tester,
      () => shows(find.text('Stop adding messages like this one?')),
    );
    await tester.tap(find.text('Stop'));
    await wait(
      tester,
      () => shows(
        find.text("Totals won't add messages like this one any more."),
      ),
    );
    await tester.runAsync(() async {
      final service = CustomPatternService.instance;
      expect(await service.customPatterns(), isEmpty);
      expect((await service.ignoredKinds()).kinds, hasLength(1));
      // What is in Totals stays until the user deletes it.
      expect(await payments(), hasLength(3));
    });
  });

  group('two SMS about a payment', () {
    // Dashen's own SMS, which Totals can read, and its app's a moment before.
    InboxSms alert(String amount, int day, String balance) => sms(
          'DashenBank',
          "Dear Customer, your account '5107******011' is debited with ETB "
              '$amount on $day/12/2026 at 09:15:08 AM. Your current balance is '
              'ETB $balance. Dashen Bank - Always one step ahead!',
          DateTime(2026, 12, day, 9, 15, 8),
        );
    InboxSms receipt(String amount, String name, int day, String balance) =>
        sms(
          'DB SuperApp',
          'Dear Abebe, you have successfully transferred ETB $amount from '
              'your account 5107******011 to $name tele birr account '
              '+251911000111. Your current balance is ETB $balance.',
          DateTime(2026, 12, day, 9, 15),
        );
    final alerts = [
      alert('120.00', 20, '1,200.10'),
      alert('257.00', 18, '1,320.10'),
      alert('394.00', 15, '1,577.10'),
    ];
    final receipts = [
      receipt('120.00', 'SELAM TESFAYE', 20, '1,200.10'),
      receipt('257.00', 'HANA GIRMA', 18, '1,320.10'),
      receipt('394.00', 'DAWIT ALEMU', 15, '1,577.10'),
    ];
    Map<SmsTemplateField, String> receiptTaps(String name) => {
          SmsTemplateField.account: '5107******011',
          SmsTemplateField.amount: '120.00',
          SmsTemplateField.counterparty: name,
          SmsTemplateField.balance: '1,200.10',
        };

    Future<SavedPattern> teachReceipts(Bank dashen, String name) => teach(
          dashen,
          receipts.first,
          receiptTaps(name),
          isCredit: false,
          type: receipts,
          source: sourceOf(receipts),
        );

    /// Dashen has its payments from its own SMS. Then its app is taught, and
    /// only the first word of the name was tapped.
    Future<Bank> begin() async {
      await freshPhone([...alerts, ...receipts]);
      final dashen =
          (await BankConfigService().getBanks(allowRemoteFetch: false))
              .singleWhere((bank) => bank.id == 4);
      final done = Completer<void>();
      await AccountRegistrationService().registerAccount(
        accountNumber: '5107000000011',
        accountHolderName: 'Abebe Kebede',
        bankId: 4,
        onSyncComplete: done.complete,
      );
      await done.future;
      final saved = await teachReceipts(dashen, 'SELAM');
      await TaughtHistoryService.instance
          .bringIn(bankId: 4, saved: [saved.pattern]);
      return dashen;
    }

    testWidgets("the name is from the second one: that's the one it asks about",
        (tester) async {
      late Bank dashen;
      late Transaction payment;
      await tester.runAsync(() async {
        dashen = await begin();
        final all = await payments();
        expect(all, hasLength(3), reason: 'each payment once');
        payment = all.last;
      });
      expect(payment.receiver, 'SELAM');

      Transaction? fixed;
      await showRow(tester, payment, alerts.first, (now) => fixed = now);
      await wait(tester, () => shows(find.text('Fix it')));
      await tester.tap(find.text('Fix it'));
      await wait(tester, () => shows(find.byType(TeachMessagePage)));
      expect(find.byType(WhichSmsSheet), findsNothing);
      final page =
          tester.widget<TeachMessagePage>(find.byType(TeachMessagePage));
      expect(page.example.body, receipts.first.body);
      expect(page.bank.id, 4);

      late SavedPattern saved;
      await tester.runAsync(() async {
        saved = await teachReceipts(dashen, 'SELAM TESFAYE');
      });
      Navigator.of(tester.element(find.byType(TeachMessagePage)))
          .pop(TeachSaved(saved));
      await wait(tester, () => fixed != null && shows(find.text('Fix it')));
      expect(fixed!.receiver, 'SELAM TESFAYE');
      expect(find.text('Saved. 3 payments fixed.'), findsOneWidget);
    });

    test("it is found when its sender isn't the bank's any more", () async {
      await begin();
      final service = CustomPatternService.instance;
      final payment = (await payments()).last;
      final second = (await JoinedSmsRepository().secondSmsOf(payment))!;
      expect((await service.findOnPhone(second))?.body, receipts.first.body);
      await service.deletePattern((await service.customPatterns()).single);
      expect((await bankWithId(4)).codes, isNot(contains('DB SuperApp')));
      expect((await service.findOnPhone(second))?.body, receipts.first.body);
      await freshInbox(alerts);
      expect(await service.findOnPhone(second), isNull);
    });

    testWidgets('it is no longer on the phone', (tester) async {
      late Transaction payment;
      await tester.runAsync(() async {
        await begin();
        payment = (await payments()).last;
        await freshInbox(alerts);
      });
      await showRow(tester, payment, alerts.first, (_) {});
      await wait(tester, () => shows(find.text('Fix it')));
      await tester.tap(find.text('Fix it'));
      await wait(
        tester,
        () => shows(
          find.text("Totals can't find the second SMS about this payment."),
        ),
      );
      expect(find.byType(TeachMessagePage), findsNothing);
      expect(find.text('Fix it'), findsOneWidget);
    });

    testWidgets("without the phone's SMS it goes on with the first one",
        (tester) async {
      late Transaction payment;
      late InboxSms first;
      await tester.runAsync(() async {
        // The app's SMS came first here, and was taught.
        final both = [
          receipt('120.00', 'SELAM TESFAYE', 20, '1,200.10'),
          alert('120.00', 20, '1,200.10'),
        ];
        final inbox = await freshPhone([both.first]);
        await addAccount(4, '5107000000011');
        await teachAndBringIn(
            await bankWithId(4), [both.first], receiptTaps('SELAM'),
            isCredit: false, source: sourceOf([both.first]));
        await SmsService.processMessage(
          both.last.body,
          both.last.address,
          messageDate: both.last.date,
          allowRemoteBankFetch: false,
        );
        payment = (await payments()).single;
        first = both.first;
        inbox.isClosed = true;
        inbox.gate = Future.error(StateError('No permission'));
        inbox.gate!.ignore();
      });
      await showRow(tester, payment, first, (_) {});
      await wait(tester, () => shows(find.text('Fix it')));
      await tester.tap(find.text('Fix it'));
      await wait(tester, () => shows(find.byType(TeachMessagePage)));
      expect(
        tester
            .widget<TeachMessagePage>(find.byType(TeachMessagePage))
            .example
            .body,
        first.body,
      );
    });

    testWidgets('both were read with own answers: the user says which one',
        (tester) async {
      // A bank Totals can't read, with an alert and a notice.
      InboxSms notice(String amount, String name, int day) => sms(
            _sender,
            'Dear Abebe, you sent ETB $amount to $name today. Thank you!',
            DateTime(2026, 12, day, 9, 14, 30),
          );
      InboxSms balance(String amount, int day, String left) => sms(
            _sender,
            'Your account 1000****5157 has been debited with ETB $amount. '
            'Your balance is ETB $left.',
            DateTime(2026, 12, day, 9, 15),
          );
      final notices = [
        notice('120.00', 'SELAM TESFAYE', 20),
        notice('257.00', 'HANA GIRMA', 18),
      ];
      final balances = [
        balance('120.00', 20, '1,200.10'),
        balance('257.00', 18, '1,320.10'),
      ];
      late Transaction payment;
      await tester.runAsync(() async {
        await freshPhone([...notices, ...balances]);
        final bank = await seedListedBank();
        await addAccount(bank.id, '1000123455157');
        for (final (type, taps) in [
          (
            balances,
            {
              SmsTemplateField.account: '1000****5157',
              SmsTemplateField.amount: '120.00',
              SmsTemplateField.balance: '1,200.10',
            }
          ),
          (
            notices,
            {
              SmsTemplateField.amount: '120.00',
              SmsTemplateField.counterparty: 'SELAM',
            }
          ),
        ]) {
          final saved = await teach(
            bank,
            type.first,
            taps,
            isCredit: false,
            type: type,
          );
          await TaughtHistoryService.instance
              .bringIn(bankId: bank.id, saved: [saved.pattern]);
        }
        final all = await payments();
        expect(all, hasLength(2), reason: 'each payment once');
        payment = all.last;
      });
      expect(payment.receiver, 'SELAM');

      await showRow(tester, payment, balances.first, (_) {});
      await wait(tester, () => shows(find.text('Fix it')));
      await tester.tap(find.text('Fix it'));
      await wait(tester, () => shows(find.byType(WhichSmsSheet)));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Which SMS was read wrong?'), findsOneWidget);
      expect(find.text(balances.first.body), findsOneWidget);
      // Two quick taps are one answer.
      await tester.tap(find.text(notices.first.body));
      await tester.tap(find.text(notices.first.body), warnIfMissed: false);
      await wait(tester, () => shows(find.byType(TeachMessagePage)));
      expect(
        tester
            .widget<TeachMessagePage>(find.byType(TeachMessagePage))
            .example
            .body,
        notices.first.body,
      );
    });
  });

  testWidgets('its SMS belongs to another bank by now', (tester) async {
    // Without a number in them, the payments of a bank picked by mistake stay
    // there, next to the ones at the right bank.
    InboxSms lake(int day) => sms(
          'Lake SuperApp',
          'Dear Abebe, you sent ETB ${100 + day}.00 to HANA GIRMA today.',
          DateTime(2026, 12, day, 9, 15),
        );
    final messages = [lake(20), lake(18)];
    const taps = {
      SmsTemplateField.amount: '120.00',
      SmsTemplateField.counterparty: 'HANA GIRMA',
    };
    late Transaction wrong;
    await tester.runAsync(() async {
      await freshPhone(messages);
      final right = await seedListedBank();
      await addAccount(1, '1000123455999');
      await addAccount(right.id, '5107123456678');
      final service = CustomPatternService.instance;
      for (final bank in [await bankWithId(1), right]) {
        await teachAndBringIn(bank, messages, taps,
            isCredit: false,
            source: (await service.loadSources(force: true)).single);
        if (bank == right) break;
        await service.deletePattern((await service.customPatterns()).single);
      }
      wrong = (await payments()).lastWhere((payment) => payment.bankId == 1);
    });
    await showRow(tester, wrong, messages.first, (_) {});
    await wait(tester, () => shows(find.text('Fix it')));
    await tester.tap(find.text('Fix it'));
    await wait(
      tester,
      () => shows(
        find.text(
          'This SMS belongs to CBO now, so you can delete this payment.',
        ),
      ),
    );
    expect(find.byType(TeachMessagePage), findsNothing);
    final next = await tester.runAsync(
      () => SmsService.processMessage(
        lake(22).body,
        lake(22).address,
        messageDate: lake(22).date,
        allowRemoteBankFetch: false,
      ),
    );
    expect(next?.bankId, listedBankId, reason: 'nothing changed about that');
  });

  testWidgets('a payment Totals reads by itself has nothing to fix',
      (tester) async {
    await tester.runAsync(() => freshPhone());
    final message = sms(
      'CBE',
      'Dear Abebe your Account 1*********1234 has been debited with ETB600.00. '
          'Your Current Balance is ETB 20,140.00. Thank you for Banking with '
          'CBE!',
      DateTime(2026, 12, 20),
    );
    final payment = Transaction(
      amount: 600,
      reference: 'FT1',
      bankId: 1,
      type: 'DEBIT',
      sourceType: 'sms',
    );
    await showRow(tester, payment, message, (_) {});
    await wait(tester, () => false);
    expect(find.text('Something wrong?'), findsNothing);
  });
}
