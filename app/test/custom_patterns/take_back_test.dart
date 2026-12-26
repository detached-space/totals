import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// Ways back: a bank picked by mistake, and "No money came in or went out"
/// about messages Totals already reads.

const _cbeId = 1;

InboxSms _lake(int i) => sms(
      'Lake SuperApp',
      'Dear Abebe, your account 5107****678 has been debited with ETB '
          '${120 + i}.00. Balance: ETB ${900 - i}.50. Ref: FT2611${20 + i}AB',
      DateTime(2026, 12, 20 - i, 10),
    );

const _lakeTaps = {
  SmsTemplateField.account: '5107****678',
  SmsTemplateField.amount: '120.00',
  SmsTemplateField.balance: '900.50',
  SmsTemplateField.reference: 'FT261120AB',
};

const _names = ['HANA GIRMA', 'ABDI TOLA', 'SARA ALEMU'];

InboxSms _paid(int i) => sms(
      'CBO',
      'Dear Abebe, your account 1000****5678 has been debited with ETB '
          '${120 + i}.00 for a transfer to ${_names[i % 3]}. Your balance is '
          'ETB ${900 - i}.50. Ref: FT2611${20 + i}AB',
      DateTime(2026, 12, 20, 10).subtract(Duration(days: i)),
    );

const _paidTaps = {
  SmsTemplateField.account: '1000****5678',
  SmsTemplateField.amount: '120.00',
  SmsTemplateField.counterparty: 'HANA GIRMA',
  SmsTemplateField.balance: '900.50',
  SmsTemplateField.reference: 'FT261120AB',
};

/// The same type to look at, worded differently.
InboxSms _cardFee(int i) => sms(
      'CBO',
      'Dear Abebe, your account 1000****5678 has been debited with ETB '
          '${30 + i}.00 for a card fee to ${_names[i % 3]}. Your balance is '
          'now ETB ${700 - i}.50. Ref: FT2612${20 + i}AB',
      DateTime(2026, 11, 20, 10).subtract(Duration(days: i)),
    );

Future<Bank> _bank(int id) async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == id);

Future<void> _teachAndBringIn(
  Bank bank,
  List<InboxSms> type,
  Map<SmsTemplateField, String> taps,
  TeachSource source,
) async {
  final saved = await teach(
    bank,
    type.first,
    taps,
    isCredit: false,
    type: type,
    source: source,
  );
  await TaughtHistoryService.instance.bringIn(
    bankId: bank.id,
    saved: [saved.pattern],
    replaced: saved.replaced,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_take_back_test'));

  test('a bank picked by mistake: the sender is free again, for the right one',
      () async {
    final service = CustomPatternService.instance;
    final messages = [for (var i = 0; i < 4; i++) _lake(i)];
    await freshPhone(messages);
    final right = await seedListedBank();
    await addAccount(_cbeId, '1000123455999');
    await addAccount(right.id, '5107123456678');

    // CBE, by a slip. It has an account, so the payments come in at once.
    await _teachAndBringIn(
      await _bank(_cbeId),
      messages,
      _lakeTaps,
      (await service.loadSources()).single,
    );
    final wrong = await payments();
    expect({for (final payment in wrong) payment.bankId}, {_cbeId});
    expect((await service.loadSources()).single.bank!.id, _cbeId);

    // Taken back: what was taught is deleted, and the payments with it.
    await deleteLikeTheUser(wrong);
    await service.deletePattern((await service.customPatterns()).single);
    final source = (await service.loadSources()).single;
    expect(source.bank, isNull);
    expect(source.address, 'Lake SuperApp');
    // CBE's own senders are still CBE's.
    final cbe = await _bank(_cbeId);
    expect(cbe.codes, contains('CBE'));
    expect(cbe.codes, isNot(contains('Lake SuperApp')));

    await _teachAndBringIn(right, messages, _lakeTaps, source);
    final now = await payments();
    expect(now, hasLength(4));
    expect(
      {for (final payment in now) (payment.bankId, payment.ownerAccountNumber)},
      {(right.id, '5107123456678')},
    );
  });

  group('a bank picked by mistake, and its payments are still there', () {
    /// Taught at CBE by a slip, with its 4 payments, and taken back.
    Future<List<InboxSms>> begin(InboxSms Function(int i) message,
        Map<SmsTemplateField, String> taps) async {
      final service = CustomPatternService.instance;
      final messages = [for (var i = 0; i < 4; i++) message(i)];
      await freshPhone(messages);
      await seedListedBank();
      await addAccount(_cbeId, '1000123455999');
      await _teachAndBringIn(
        await _bank(_cbeId),
        messages,
        taps,
        (await service.loadSources()).single,
      );
      final wrong = await payments();
      expect({for (final payment in wrong) payment.bankId}, {_cbeId});
      await TransactionRepository().saveTransaction(
        wrong.last.copyWith(note: 'the rent'),
        skipAutoCategorization: true,
      );
      await service.deletePattern((await service.customPatterns()).single);
      return messages;
    }

    Future<List<String>> shown() async => [
          for (final payment in await payments())
            '${payment.bankId} ${payment.ownerAccountNumber} '
                '${payment.amount} ${payment.note}',
        ];
    final atTheRightOne = [
      for (var i = 3; i >= 0; i--)
        '$listedBankId 5107123456678 ${120.0 + i} '
            '${i == 0 ? 'the rent' : null}',
    ];

    test('they move to the right one', () async {
      final messages = await begin(_lake, _lakeTaps);
      final right = await _bank(listedBankId);
      await addAccount(right.id, '5107123456678');
      final result = await teachAndBringIn(
        right,
        messages,
        _lakeTaps,
        isCredit: false,
        source: (await CustomPatternService.instance.loadSources()).single,
      );
      expect(result.added, 4);
      expect(await shown(), atTheRightOne);
      // And their balance is no longer the one of the account at CBE.
      final balances = {
        for (final account in await AccountRepository().getAccounts())
          account.bank: account.balance,
      };
      expect(balances[_cbeId], 0);
      expect(balances[right.id], 900.5);
    });

    test('also when the right account is only added after that', () async {
      final messages = await begin(_lake, _lakeTaps);
      final right = await _bank(listedBankId);
      await teach(right, messages.first, _lakeTaps,
          isCredit: false,
          type: messages,
          source: (await CustomPatternService.instance.loadSources()).single);
      await registerWithOldPayments(right.id, '5107123456678');
      expect(await shown(), atTheRightOne);
      expect(notifications.last, endsWith('4 payments added.'));
    });

    test('one number at two of the banks is two payments', () async {
      // From CBE to the other bank: each writes its own SMS about it.
      final service = CustomPatternService.instance;
      final out = sms(
        'CBE',
        'Dear Abebe, you moved ETB 300.00 to your other bank. Ref: '
            'FT26333ZZ9Q. Your balance is ETB 700.00.',
        DateTime(2026, 12, 20, 10),
      );
      final into = sms(
        'COOPayEBIRR',
        'Dear Abebe, ETB 300.00 is in your account 5107****678 now. Ref: '
            'FT26333ZZ9Q.',
        DateTime(2026, 12, 20, 10, 1),
      );
      await freshPhone([out, into]);
      final right = await seedListedBank();
      await addAccount(_cbeId, '1000123455999');
      await addAccount(right.id, '5107123456678');
      final sources = await service.loadSources();
      await teachAndBringIn(
        await _bank(_cbeId),
        [out],
        const {
          SmsTemplateField.amount: '300.00',
          SmsTemplateField.reference: 'FT26333ZZ9Q',
          SmsTemplateField.balance: '700.00',
        },
        isCredit: false,
        source: sources.singleWhere((source) => source.bank?.id == _cbeId),
      );
      await teachAndBringIn(
        right,
        [into],
        const {
          SmsTemplateField.account: '5107****678',
          SmsTemplateField.amount: '300.00',
          SmsTemplateField.reference: 'FT26333ZZ9Q',
        },
        isCredit: true,
        source: sources.singleWhere((source) => source.bank?.id == right.id),
      );
      expect(
        (await payments()).where((payment) => payment.bankId == _cbeId),
        hasLength(1),
      );
    });
  });

  test('a sender something is still taught from stays with its bank', () async {
    final service = CustomPatternService.instance;
    InboxSms other(int i) => sms(
          'Lake SuperApp',
          'Dear Abebe, you got ETB ${50 + i}.00 from HANA GIRMA today.',
          DateTime(2026, 12, 10 - i, 10),
        );
    final paid = [for (var i = 0; i < 3; i++) _lake(i)];
    final got = [for (var i = 0; i < 3; i++) other(i)];
    await freshPhone([...paid, ...got]);
    final cbe = await _bank(_cbeId);
    await addAccount(_cbeId, '1000123455999');
    await teach(cbe, paid.first, _lakeTaps,
        isCredit: false, type: paid, source: sourceOf([...paid, ...got]));
    await teach(
      await _bank(_cbeId),
      got.first,
      const {
        SmsTemplateField.amount: '50.00',
        SmsTemplateField.counterparty: 'HANA GIRMA',
      },
      isCredit: true,
      type: got,
    );
    final taught = await service.customPatterns();
    expect(taught, hasLength(2));

    await service.deletePattern(taught.first);
    expect((await _bank(_cbeId)).codes, contains('Lake SuperApp'));
    await service.deletePattern(taught.last);
    expect((await _bank(_cbeId)).codes, isNot(contains('Lake SuperApp')));
  });

  /// The bank's page, with [_paid] taught and its payments in.
  Future<void> openBankPage(
    WidgetTester tester,
    List<InboxSms> messages,
  ) async {
    late TeachSource source;
    await tester.runAsync(() async {
      await freshPhone(messages);
      final bank = await seedListedBank();
      await addAccount(bank.id, '1000123455678');
      source = (await CustomPatternService.instance.loadSources()).single;
      await _teachAndBringIn(bank, messages, _paidTaps, source);
      source =
          (await CustomPatternService.instance.loadSources(force: true)).single;
    });
    await openPage(
      tester,
      TeachKindsPage(source: source, bank: source.bank!),
      size: const Size(1080, 3600),
    );
    await settle(tester, shown: find.text('See your payments'));
  }

  screenTest('"no" about what a round left says nothing about the ones read',
      (tester) async {
    await openBankPage(tester, [
      for (var i = 0; i < 14; i++) _paid(i),
      for (var i = 0; i < 3; i++) _cardFee(i),
    ]);
    expect(
      find.text('Totals can read 14 of 17 payment messages.'),
      findsOneWidget,
    );
    await tester.tap(find.text('3 messages, worded differently'));
    await settle(tester, shown: question);
    await leaveQuestions(tester, const TeachNotAPayment());
    await settle(tester, shown: find.text('Not payments · 1 type'));

    expect(
      find.text('Totals can read all 14 payment messages.'),
      findsOneWidget,
    );
    expect(find.text('14 messages'), findsOneWidget);
    expect(find.textContaining('worded differently'), findsNothing);
  });

  screenTest('"no" about messages that are read stops them, after a question',
      (tester) async {
    await openBankPage(tester, [for (var i = 0; i < 4; i++) _paid(i)]);
    Future<void> sayNo() async {
      await tester.tap(find.text('4 messages'));
      await settle(tester, shown: question);
      await leaveQuestions(tester, const TeachNotAPayment());
      await settle(
        tester,
        shown: find.text('Stop adding messages like this one?'),
      );
    }

    await sayNo();
    await tester.tap(find.text('Cancel'));
    await settle(tester, gone: find.byType(AlertDialog));
    expect(
      find.text('Totals can read all 4 payment messages.'),
      findsOneWidget,
    );
    expect(find.textContaining('Not payments'), findsNothing);

    await sayNo();
    await tester.tap(find.text('Stop'));
    await settle(
      tester,
      gone: find.byType(AlertDialog),
      shown: find.text("Totals won't add messages like this one any more."),
    );
    expect(find.text("You said these aren't payments."), findsOneWidget);
    expect(find.text('Not payments · 1 type'), findsOneWidget);

    await tester.runAsync(() async {
      expect(await CustomPatternService.instance.customPatterns(), isEmpty);
      final next = _paid(-1);
      await SmsService.processMessage(
        next.body,
        next.address,
        messageDate: next.date,
      );
      // The old ones stay, and the next one doesn't come in.
      expect(await payments(), hasLength(4));
    });
  });
}
