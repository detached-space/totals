import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_history_choice.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _sender = 'COOPayEBIRR';
const _names = ['SELAM TESFAYE', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _at(int day, [int seconds = 0]) =>
    DateTime(2026, 11, day, 9).add(Duration(seconds: seconds));
String _amount(int day) => '${100 + day}.50';
String _balance(int day) => '${9000 - day * 200}.15';

InboxSms _alert(int day, {int at = 77, String? balance}) => sms(
      _sender,
      'Dear Customer, Your A/C 1000***5678 has been Debited with ETB '
      '${_amount(day)} ON $day-NOV-26. Available Balance ETB '
      '${balance ?? _balance(day)}. Thanks, Coop Bank!',
      _at(day, at),
    );
InboxSms _notice(int day, {int at = 0, String? name, String? number}) => sms(
      _sender,
      'Ref: ${number ?? 'EC1000$day'}. Dear ABEBE KEBEDE, you have transfered '
      'ETB ${_amount(day)} to ${name ?? _names[day % 3]} in Riverside Bank on '
      '$day/11/2026. Thank You!',
      _at(day, at),
    );

late Bank _coop;
late List<InboxSms> _alerts;
late List<InboxSms> _notices;

Future<void> _begin({bool account = true}) async {
  // Day 7 is a card payment, with an alert only. On day 5 the same amount
  // goes out twice within two minutes.
  _alerts = [
    _alert(7),
    _alert(6),
    _alert(5, at: 180, balance: '7850.15'),
    for (var day = 5; day >= 1; day--) _alert(day),
  ];
  _notices = [
    _notice(6),
    _notice(5, at: 100, name: 'SARA ALI', number: 'EC90005'),
    for (var day = 5; day >= 1; day--) _notice(day),
  ];
  await freshPhone([..._alerts, ..._notices]);
  _coop = (await BankConfigService().getBanks(allowRemoteFetch: false))
      .singleWhere((bank) => bank.id == listedBankId);
  if (account) await addAccount(listedBankId, '1000123455678');
}

Future<PaymentsImportResult> _teach(
  List<InboxSms> type,
  InboxSms example,
  Map<SmsTemplateField, String> taps,
) async {
  final saved = await teach(_coop, example, taps, isCredit: false, type: type);
  return TaughtHistoryService.instance.bringIn(
    bankId: _coop.id,
    saved: [saved.pattern],
    replaced: saved.replaced,
  );
}

final _alertTaps = {
  SmsTemplateField.account: '1000***5678',
  SmsTemplateField.amount: _amount(6),
  SmsTemplateField.balance: _balance(6),
};
final _noticeTaps = {
  SmsTemplateField.amount: _amount(6),
  SmsTemplateField.counterparty: _names[0],
  SmsTemplateField.reference: 'EC10006',
};

/// About another account, and only the alerts say so.
final List<InboxSms> _otherAlerts = [
  for (var day = 6; day >= 1; day--)
    sms(
      _sender,
      'Dear Customer, Your A/C 1000***9911 has been Debited with ETB '
      '${_amount(day)} ON $day-NOV-26. Available Balance ETB '
      '${_balance(day)}. Thanks, Coop Bank!',
      _at(day, 77),
    ),
];
final List<InboxSms> _otherNotices = _noticesTo('Customer');
List<InboxSms> _noticesTo(String greeted) => [
      for (var day = 6; day >= 1; day--)
        sms(
          _sender,
          'Dear $greeted, you have moved ETB ${_amount(day)} to '
          '${_names[day % 3]} in Riverside Bank on $day/11/2026. Thank You!',
          _at(day),
        ),
    ];
final _otherAlertTaps = {
  SmsTemplateField.account: '1000***9911',
  SmsTemplateField.amount: _amount(6),
  SmsTemplateField.balance: _balance(6),
};
final _otherNoticeTaps = {
  SmsTemplateField.amount: _amount(6),
  SmsTemplateField.counterparty: _names[0],
};

List<String> _shownWithTyped(List<Transaction> all) => [
      for (final payment in all)
        if (isManuallyAddedTransaction(payment))
          '${payment.amount}'
        else
          ..._shown([payment]),
    ];

List<String> _shown(List<Transaction> all) => [
      for (final payment in all)
        '${payment.amount} ${payment.receiver} ${payment.currentBalance}',
    ];

const _complete = [
  '101.5 HANA GIRMA 8800.15',
  '102.5 DAWIT ALEMU 8600.15',
  '103.5 SELAM TESFAYE 8400.15',
  '104.5 HANA GIRMA 8200.15',
  '105.5 DAWIT ALEMU 8000.15',
  '105.5 SARA ALI 7850.15',
  '106.5 SELAM TESFAYE 7800.15',
  '107.5 null 7600.15',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_two_sms_import_test'));

  Future<double> stored() async => (await AccountRepository().getAccounts())
      .singleWhere((account) => account.bank == listedBankId)
      .balance;

  test('the alerts first, then the notices', () async {
    await _begin();
    final alerts = await _teach(_alerts, _alerts[1], _alertTaps);
    expect((alerts.added, alerts.fixed), (8, 0));
    final notices = await _teach(_notices, _notices.first, _noticeTaps);
    expect(_shown(await payments()), _complete);
    expect((notices.added, notices.completed, notices.fixed), (0, 7, 0));
    expect(await stored(), 7600.15);
  });

  test('the notices first, then the alerts', () async {
    await _begin();
    final notices = await _teach(_notices, _notices.first, _noticeTaps);
    expect((notices.added, notices.fixed), (7, 0));
    final alerts = await _teach(_alerts, _alerts[1], _alertTaps);
    expect(_shown(await payments()), _complete);
    expect((alerts.added, alerts.completed, alerts.fixed), (1, 7, 0));
    expect(await stored(), 7600.15);
  });

  test('a name tapped wrong is put right, whichever SMS it came from',
      () async {
    await _begin();
    await _teach(_alerts, _alerts[1], _alertTaps);
    // Only the first word.
    await _teach(_notices, _notices.first, {
      ..._noticeTaps,
      SmsTemplateField.counterparty: 'SELAM',
    });
    var all = await payments();
    expect(all, hasLength(8));
    expect(all[2].receiver, 'SELAM');
    await TransactionRepository().saveTransaction(
      all.first.copyWith(receiver: 'My landlord'),
      skipAutoCategorization: true,
    );
    final fixed = await _teach(_notices, _notices.first, _noticeTaps);
    all = await payments();
    expect(_shown(all), ['101.5 My landlord 8800.15', ..._complete.skip(1)]);
    expect((fixed.added, fixed.completed, fixed.fixed), (0, 0, 6));
  });

  test('payments from before Totals wrote down their SMS', () async {
    for (final secondsEarlier in [0, 3]) {
      await _begin();
      await _teach(_alerts, _alerts[1], _alertTaps);
      // As older versions saved them, as they arrived.
      final db = await DatabaseHelper.instance.database;
      for (final payment in await payments()) {
        final time = DateTime.parse(payment.time!)
            .subtract(Duration(seconds: secondsEarlier))
            .toIso8601String();
        await db.update(
          'transactions',
          <String, Object?>{
            'reference': '${listedBankId}_$time',
            'time': time,
            'sourceType': null,
            'sourceMessageId': null,
            'sourceFingerprint': null,
          },
          where: 'reference = ?',
          whereArgs: [payment.reference],
        );
      }
      await db.delete('transaction_source_sms');
      // One typed in by hand is no old one.
      await TransactionRepository().saveTransaction(
        Transaction(
          amount: 75,
          reference: buildManualTransactionReference(listedBankId, 1000),
          time: _at(1).toIso8601String(),
          bankId: listedBankId,
          type: 'DEBIT',
        ),
        skipAutoCategorization: true,
      );

      final notices = await _teach(_notices, _notices.first, _noticeTaps);
      expect((notices.added, notices.completed), (0, 7));
      expect(
        _shownWithTyped(await payments()).where((line) => line != '75.0'),
        _complete,
      );
    }
  });

  test('SMS of a whole day that reach the phone together', () async {
    // One SMS for each payment: a transfer in the morning, the same amount by
    // card in the afternoon. Neither shows a balance.
    InboxSms transfer(int day, int at) => sms(
          _sender,
          'Dear Abebe, ETB ${100 * day}.00 was transferred to HANA GIRMA. '
          'Thank you!',
          _at(day, at),
        );
    InboxSms card(int day, int at) => sms(
          _sender,
          'You paid ETB ${100 * day}.00 with your card today. Have a nice day!',
          _at(day, at),
        );
    final transfers = [for (var day = 4; day >= 1; day--) transfer(day, 0)];
    final cards = [for (var day = 4; day >= 1; day--) card(day, 7)];
    await freshPhone([...transfers, ...cards]);
    _coop = await seedListedBank();
    await addAccount(listedBankId, '1000123455678');
    await _teach(transfers, transfers.first, const {
      SmsTemplateField.amount: '400.00',
      SmsTemplateField.counterparty: 'HANA GIRMA',
    });
    await _teach(
      cards,
      cards.first,
      const {SmsTemplateField.amount: '400.00'},
    );
    expect(await payments(), hasLength(8));
  });

  test('deleted payments stay deleted, also by their second message', () async {
    await _begin();
    await _teach(_alerts, _alerts[1], _alertTaps);
    await _teach(_notices, _notices.first, _noticeTaps);
    await deleteLikeTheUser([(await payments())[2]]);
    await _teach(_notices, _notices.first, {
      ..._noticeTaps,
      SmsTemplateField.counterparty: 'SELAM',
    });
    await _teach(_alerts, _alerts[1], _alertTaps);
    expect(await payments(), hasLength(7));
  });

  test('nor does its other message bring it back, taught only later', () async {
    await _begin();
    await _teach(_notices, _notices.first, _noticeTaps);
    await deleteLikeTheUser([(await payments())[2]]);
    final alerts = await _teach(_alerts, _alerts[1], _alertTaps);
    expect((alerts.added, alerts.completed, alerts.fixed), (1, 6, 0));
    expect(_shown(await payments()), [
      for (final payment in _complete)
        if (!payment.startsWith('103.5')) payment,
    ]);
    // Once the notice is gone from the phone, too.
    await freshInbox(_alerts);
    await _teach(_alerts, _alerts[1], _alertTaps);
    expect(await payments(), hasLength(7));
  });

  test('a payment typed in by hand stands for both messages, until it is gone',
      () async {
    for (final alertsFirst in [true, false]) {
      await _begin();
      await TransactionRepository().saveTransaction(
        Transaction(
          amount: 102.5,
          reference: 'manual_1',
          type: 'DEBIT',
          bankId: _coop.id,
          time: _at(2, 4000).toIso8601String(),
          ownerAccountNumber: '1000123455678',
          receiver: 'Dawit from work',
        ),
        skipAutoCategorization: true,
      );
      Future<void> alerts() => _teach(_alerts, _alerts[1], _alertTaps);
      Future<void> notices() => _teach(_notices, _notices.first, _noticeTaps);
      if (alertsFirst) await alerts();
      await notices();
      if (!alertsFirst) await alerts();
      expect(
        _shown(await payments()),
        unorderedEquals([
          for (final payment in _complete)
            payment.startsWith('102.5')
                ? '102.5 Dawit from work null'
                : payment,
        ]),
        reason: 'alerts first: $alertsFirst',
      );
      await deleteLikeTheUser(
        (await payments()).where((payment) => payment.reference == 'manual_1'),
      );
      await alerts();
      await notices();
      expect(_shown(await payments()), _complete);
    }
  });

  test('a second account, added with its old messages, doubles nothing',
      () async {
    await _begin();
    await _teach(_alerts, _alerts[1], _alertTaps);
    await _teach(_notices, _notices.first, _noticeTaps);
    final done = Completer<void>();
    await AccountRegistrationService().registerAccount(
      accountNumber: '1000777779911',
      accountHolderName: 'Abebe Kebede',
      bankId: listedBankId,
      onSyncComplete: done.complete,
    );
    await done.future;
    expect(_shown(await payments()), _complete);
    expect(notifications.last, contains('No payments found.'));
  });

  test('a bank with a guard of its own keeps what the second message says',
      () async {
    InboxSms alert(int day) => sms(
          'Dashen',
          "Dear Customer, your account '5107******011' is debited with ETB "
              '${100 + day}.00 on 0$day/11/2026. Your current balance is ETB '
              '${9000 - day}.40.',
          _at(day),
        );
    InboxSms superApp(int day) => sms(
          'DB SuperApp',
          'Dear Abebe, you have successfully transferred ETB ${100 + day}.00 '
              'from your account 5107******011 to ${_names[day % 3]} on '
              '$day/11/2026. Your current balance is ETB ${9000 - day}.40.',
          _at(day, 60),
        );
    final alerts = [for (var day = 3; day >= 1; day--) alert(day)];
    final others = [for (var day = 3; day >= 1; day--) superApp(day)];
    await freshPhone([...others, ...alerts]);
    final done = Completer<void>();
    await AccountRegistrationService().registerAccount(
      accountNumber: '5107123456011',
      accountHolderName: 'Abebe Kebede',
      bankId: 4,
      onSyncComplete: done.complete,
    );
    await done.future;
    expect(_shown(await payments()), [
      for (var day = 1; day <= 3; day++) '${100.0 + day} null ${9000 - day}.40',
    ]);

    final dashen = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == 4);
    Future<PaymentsImportResult> teachOthers() async {
      final saved = await teach(
        dashen,
        others.first,
        {
          SmsTemplateField.amount: '103.00',
          SmsTemplateField.account: '5107******011',
          SmsTemplateField.counterparty: _names[0],
          SmsTemplateField.balance: '8997.40',
        },
        isCredit: false,
        type: others,
        source: sourceOf(others),
      );
      return TaughtHistoryService.instance.bringIn(
        bankId: 4,
        saved: [saved.pattern],
        replaced: saved.replaced,
      );
    }

    final result = await teachOthers();
    expect((result.added, result.completed, result.fixed), (0, 3, 0));
    expect(_shown(await payments()), [
      for (var day = 1; day <= 3; day++)
        '${100.0 + day} ${_names[day % 3]} ${9000 - day}.40',
    ]);
    await deleteLikeTheUser([(await payments())[1]]);
    expect((await teachOthers()).isEmpty, isTrue);
    expect(await payments(), hasLength(2));
  });

  test('the first import has the rent of every month', () async {
    final rent = [
      for (final month in [8, 9, 10])
        sms(_sender, 'Dear Customer, you have moved 4000 Birr to HANA GIRMA.',
            DateTime(2026, month, 1, 9)),
      sms(_sender, 'Dear Customer, you have moved 75 Birr to SARA ALI.',
          DateTime(2026, 9, 5, 9)),
    ];
    await freshPhone(rent);
    _coop = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);
    const taps = {
      SmsTemplateField.amount: '4000',
      SmsTemplateField.counterparty: 'HANA GIRMA',
    };
    await teach(_coop, rent.first, taps, isCredit: false, type: rent);
    final done = Completer<void>();
    await AccountRegistrationService().registerAccount(
      accountNumber: '1000123455678',
      accountHolderName: 'Abebe Kebede',
      bankId: listedBankId,
      onSyncComplete: done.complete,
    );
    await done.future;
    expect(_shown(await payments()), [
      '4000.0 HANA GIRMA null',
      '4000.0 HANA GIRMA null',
      '75.0 SARA ALI null',
      '4000.0 HANA GIRMA null',
    ]);

    // One more month, that Totals missed when it came in.
    await freshInbox([
      ...rent,
      sms(_sender, rent.first.body, DateTime(2026, 11, 1, 9)),
    ]);
    for (final added in [1, 0]) {
      final result = await _teach(rent, rent.first, taps);
      expect(result.added, added);
      expect(await payments(), hasLength(5));
    }
  });

  test('a payment stays with the account its alert named', () async {
    // The notice names no account, or by its greeting another one of the same
    // person. The number knows better.
    for (final greeted in ['Customer', 'Abebe Kebede']) {
      final notices = _noticesTo(greeted);
      await _begin();
      SmsInbox.instance = MadeUpInbox([..._otherAlerts, ...notices]);
      await addAccount(listedBankId, '1000777779911', holder: 'Abebe K');
      await AccountRepository().setDefaultAccount(
        accountNumber: '1000123455678',
        bank: listedBankId,
      );
      Future<Set<String?>> owners() async => {
            for (final payment in await payments()) payment.ownerAccountNumber,
          };
      await _teach(notices, notices.first, {
        ..._otherNoticeTaps,
        SmsTemplateField.counterparty: 'SELAM',
      });
      expect(await owners(), {'1000123455678'});
      final alerts =
          await _teach(_otherAlerts, _otherAlerts.first, _otherAlertTaps);
      expect((alerts.added, alerts.fixed), (0, 6));
      expect(await owners(), {'1000777779911'});
      expect(
        {
          for (final account in await AccountRepository().getAccounts())
            if (account.bank == listedBankId)
              account.accountNumber: account.balance,
        },
        {'1000123455678': 0, '1000777779911': 7800.15},
      );
      // The name is put right, and the account stays.
      await _teach(notices, notices.first, _otherNoticeTaps);
      expect((await payments()).last.receiver, _names[0]);
      expect(await owners(), {'1000777779911'}, reason: greeted);
    }
  });

  group('of two accounts', () {
    Future<void> register(String number, {required bool withOld}) async {
      final done = Completer<void>();
      await AccountRegistrationService().registerAccount(
        accountNumber: number,
        accountHolderName: 'Abebe Kebede',
        bankId: listedBankId,
        syncPreviousSms: withOld,
        onSyncComplete: done.complete,
      );
      if (withOld) await done.future;
    }

    setUp(() async {
      await _begin(account: false);
      SmsInbox.instance = MadeUpInbox(const []);
      await register('1000123455678', withOld: true);
      await teach(_coop, _otherAlerts.first, _otherAlertTaps,
          isCredit: false, type: _otherAlerts);
      await teach(_coop, _otherNotices.first, _otherNoticeTaps,
          isCredit: false, type: _otherNotices);
    });

    Future<void> withoutOld(String number) => AccountHistoryChoice.remember(
          bankId: listedBankId,
          accountNumber: number,
          wantsOldPayments: false,
        );

    test(
        'the second one gets its old payments, also when the first one has '
        'none', () async {
      await withoutOld('1000123455678');
      SmsInbox.instance = MadeUpInbox([..._otherAlerts, ..._otherNotices]);
      await register('1000777779911', withOld: true);
      final all = await payments();
      expect(_shown(all), [
        for (final payment in _complete)
          if (!payment.contains('SARA') && !payment.contains('null')) payment,
      ]);
      expect(
        {for (final payment in all) payment.ownerAccountNumber},
        {'1000777779911'},
      );
    });

    test('the right one gets what was deleted from the wrong one', () async {
      SmsInbox.instance = MadeUpInbox([..._otherAlerts, ..._otherNotices]);
      Future<void> alerts() =>
          _teach(_otherAlerts, _otherAlerts.first, _otherAlertTaps);
      Future<void> notices() =>
          _teach(_otherNotices, _otherNotices.first, _otherNoticeTaps);
      await notices();
      await alerts();
      final all = await payments();
      expect(all, hasLength(6));
      await deleteLikeTheUser(all.take(4));
      // Nothing brings them back to the first account.
      await alerts();
      await notices();
      expect(await payments(), hasLength(2));
      await register('1000777779911', withOld: true);
      expect(
        [
          for (final payment in await payments())
            '${payment.ownerAccountNumber} ${payment.receiver} '
                '${payment.currentBalance}',
        ],
        [
          for (var day = 1; day <= 6; day++)
            '1000777779911 ${_names[day % 3]} ${_balance(day)}',
        ],
      );
    });

    test(
        'one that wants no old payments gets none, also when just one of the '
        'two SMS says whose they are', () async {
      await register('1000777779911', withOld: false);
      SmsInbox.instance = MadeUpInbox([..._otherAlerts, ..._otherNotices]);
      await register('1000999991234', withOld: true);
      expect(await payments(), isEmpty);
    });
  });

  test('a round brings in what was taught, and nothing else', () async {
    await _begin();
    // Totals can read the alerts, but their payments were deleted long ago,
    // when it didn't remember that yet.
    await teach(_coop, _alerts[1], _alertTaps, isCredit: false, type: _alerts);
    await UnfinishedImports.done(await UnfinishedImports.left());
    final card = _alerts.first;
    await FailedParseRepository().add(
      FailedParse(
        address: card.address,
        body: card.body,
        reason: FailedParse.noMatchingPatternReason,
        timestamp: card.date!.toIso8601String(),
      ),
    );
    final notices = await _teach(_notices, _notices.first, _noticeTaps);
    // Whole, with what the alerts say. The card payment has only an alert.
    expect((notices.added, notices.fixed), (7, 0));
    expect(_shown(await payments()), _complete.take(7));
    expect(await FailedParseRepository().getAll(), hasLength(1));

    final alerts = await _teach(_alerts, _alerts[1], _alertTaps);
    expect((alerts.added, alerts.fixed), (1, 0));
    expect(_shown(await payments()), _complete);
    expect(await FailedParseRepository().getAll(), isEmpty);
  });

  test('a round knows what the other messages say', () async {
    Future<void> alerts() =>
        _teach(_otherAlerts, _otherAlerts.first, _otherAlertTaps);
    Future<void> notices() =>
        _teach(_otherNotices, _otherNotices.first, _otherNoticeTaps);
    Future<void> begin({required String withoutOld}) async {
      await _begin();
      SmsInbox.instance = MadeUpInbox([..._otherAlerts, ..._otherNotices]);
      await addAccount(listedBankId, '1000777779911');
      await AccountRepository().setDefaultAccount(
        accountNumber: '1000123455678',
        bank: listedBankId,
      );
      await AccountHistoryChoice.remember(
        bankId: listedBankId,
        accountNumber: withoutOld,
        wantsOldPayments: false,
      );
    }

    // The payments are the second account's, and only the alerts say so. It
    // wants none of them, so the first one doesn't get them either.
    await begin(withoutOld: '1000777779911');
    await alerts();
    await notices();
    expect(await payments(), isEmpty);

    // Here it's the first one that wants none. The notices had nowhere to go
    // when they were taught, and now they have the names.
    await begin(withoutOld: '1000123455678');
    await notices();
    expect(await payments(), isEmpty);
    await alerts();
    expect(
      [
        for (final payment in await payments())
          '${payment.ownerAccountNumber} ${payment.receiver} '
              '${payment.currentBalance}',
      ],
      [
        for (var day = 1; day <= 6; day++)
          '1000777779911 ${_names[day % 3]} ${_balance(day)}',
      ],
    );
  });

  test('the first import, after both were taught', () async {
    await _begin(account: false);
    await teach(_coop, _alerts[1], _alertTaps, isCredit: false, type: _alerts);
    await teach(
      _coop,
      _notices.first,
      _noticeTaps,
      isCredit: false,
      type: _notices,
    );
    final done = Completer<void>();
    await AccountRegistrationService().registerAccount(
      accountNumber: '1000123455678',
      accountHolderName: 'Abebe Kebede',
      bankId: listedBankId,
      onSyncComplete: done.complete,
    );
    await done.future;
    expect(_shown(await payments()), _complete);
    expect(notifications.last, contains('8 payments added.'));
  });
}
