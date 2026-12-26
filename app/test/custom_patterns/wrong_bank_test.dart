import 'package:flutter_test/flutter_test.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/loan_debt_entry.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/loan_debt_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

/// A sender put under the wrong bank first. Its payments move once it is taught
/// under the right one, and that one can have them already: from its own SMS
/// about them, or typed in by hand.

const _cbeId = 1;
const _dashenId = 4;
const _names = ['SELAM TESFAYE', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _at(int day, [int seconds = 0]) =>
    DateTime(2026, 12, day, 9, 15).add(Duration(seconds: seconds));

/// Dashen's own SMS, which Totals reads by itself.
InboxSms _own(int day) => sms(
      'DashenBank',
      "Dear Customer, your account '5107******011' is debited with ETB "
          '${100 + day}.00 on 0$day/12/2026 at 09:15:08 AM. Your current '
          'balance is ETB ${900 - day}.40. Dashen Bank - Always one step '
          'ahead!',
      _at(day, 8),
    );

/// The one of its app, seconds before.
InboxSms _app(int day) => sms(
      'DB SuperApp',
      'Dear Abebe, you have successfully transferred ETB ${100 + day}.00 to '
          '${_names[day % 3]}. Ref: DB26KL${100 + day}Q. Thank you for using '
          'Dashen Super App.',
      _at(day),
    );

const _appTaps = {
  SmsTemplateField.amount: '106.00',
  SmsTemplateField.counterparty: 'SELAM TESFAYE',
  SmsTemplateField.reference: 'DB26KL106Q',
};

/// One bank that sends an alert and, from another sender, a notice. Both show
/// the transaction number.
InboxSms _alert(int day) => sms(
      'COOPayEBIRR',
      'Your account 1000****5157 has been debited with ETB ${100 + day}.00. '
          'Your balance is ETB ${5000 - day}.10. Ref: FT2612${20 + day}AB.',
      _at(day),
    );
InboxSms _notice(int day) => sms(
      'Lake SuperApp',
      'Dear Abebe, you sent ETB ${100 + day}.00 to ${_names[day % 3]}. '
          'Ref: FT2612${20 + day}AB. Thank you!',
      _at(day, 20),
    );
const _alertTaps = {
  SmsTemplateField.account: '1000****5157',
  SmsTemplateField.amount: '106.00',
  SmsTemplateField.balance: '4994.10',
  SmsTemplateField.reference: 'FT261226AB',
};
const _noticeTaps = {
  SmsTemplateField.amount: '106.00',
  SmsTemplateField.counterparty: 'SELAM TESFAYE',
  SmsTemplateField.reference: 'FT261226AB',
};

List<InboxSms> _six(InboxSms Function(int day) message) =>
    [for (var day = 6; day >= 1; day--) message(day)];

final _service = CustomPatternService.instance;

/// Something happens while a bank's messages are asked for the nth time.
class _WatchedInbox extends MadeUpInbox {
  _WatchedInbox(super.messages);

  final Map<int, Future<void> Function()> atRead = {};

  @override
  Future<Set<String>> senders() async {
    final all = await super.senders();
    await atRead.remove(reads)?.call();
    return all;
  }
}

Future<PaymentsImportResult> _lesson(
  int bankId,
  List<InboxSms> type,
  Map<SmsTemplateField, String> taps,
) async =>
    teachAndBringIn(
      await bankWithId(bankId),
      type,
      taps,
      isCredit: false,
      source: await _sourceFrom(type.first.address),
    );

Future<TeachSource> _sourceFrom(String address) async =>
    (await _service.loadSources(force: true)).firstWhere(
      (source) => source.messages.any((sms) => sms.address == address),
    );

Future<void> _takeBack() async {
  for (final pattern in await _service.customPatterns()) {
    if (pattern.bankId == _cbeId) await _service.deletePattern(pattern);
  }
}

String _line(Transaction payment) =>
    '${payment.bankId}: ${payment.amount} ${payment.receiver} '
    '${payment.currentBalance}';

Future<List<String>> _shown() async =>
    [for (final payment in await payments()) _line(payment)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_wrong_bank_test'));

  for (final hasText in [true, false]) {
    test(
        "Dashen's app put under CBE by a slip"
        '${hasText ? '' : ', when Totals kept no texts'}', () async {
      final own = _six(_own);
      final app = _six(_app);
      await freshPhone([...own, ...app]);
      await addAccount(_cbeId, '1000123455999');
      await registerWithOldPayments(_dashenId, '5107000000011');
      expect((await _lesson(_cbeId, app, _appTaps)).added, 6);
      expect(await payments(), hasLength(12));
      if (!hasText) {
        final db = await DatabaseHelper.instance.database;
        await db.delete('transaction_source_sms');
      }
      await _takeBack();

      // Each was at Dashen already, and now has its name too.
      final result = await _lesson(_dashenId, app, _appTaps);
      expect((result.added, result.completed, result.fixed), (0, 6, 0));
      final all = [
        for (var day = 1; day <= 6; day++)
          '$_dashenId: ${100.0 + day} ${_names[day % 3]} ${900 - day}.40',
      ];
      expect(await _shown(), all);
      expect((await _lesson(_dashenId, app, _appTaps)).isEmpty, isTrue);
      expect(await _shown(), all);
      final balances = {
        for (final account in await AccountRepository().getAccounts())
          account.bank: account.balance,
      };
      expect((balances[_cbeId], balances[_dashenId]), (0, 894.4));
    });
  }

  for (final alertsFirst in [true, false]) {
    test(
        'both SMS show the number, and the '
        '${alertsFirst ? 'alerts' : 'notices'} are taught first', () async {
      final alerts = _six(_alert);
      final notices = _six(_notice);
      await freshPhone([...alerts, ...notices]);
      final right = await seedListedBank();
      await addAccount(_cbeId, '1000123455999');
      await addAccount(right.id, '1000123455157');
      await _lesson(_cbeId, notices, _noticeTaps);
      await _takeBack();

      if (alertsFirst) await _lesson(right.id, alerts, _alertTaps);
      await _lesson(right.id, notices, _noticeTaps);
      if (!alertsFirst) await _lesson(right.id, alerts, _alertTaps);
      expect(await _shown(), [
        for (var day = 1; day <= 6; day++)
          '${right.id}: ${100.0 + day} ${_names[day % 3]} ${5000 - day}.10',
      ]);
    });
  }

  test('from the right bank to a wrong one and back', () async {
    // The alerts show no number here, so the payment has the one of its notice.
    final alerts = _six(
      (day) => sms(
        'COOPayEBIRR',
        'Your account 1000****5157 has been debited with ETB ${100 + day}.00. '
            'Your balance is ETB ${5000 - day}.10.',
        _at(day),
      ),
    );
    final notices = _six(_notice);
    await freshPhone([...alerts, ...notices]);
    final right = await seedListedBank();
    await addAccount(_cbeId, '1000123455999');
    await addAccount(right.id, '1000123455157');
    await _lesson(
      right.id,
      alerts,
      {..._alertTaps}..remove(SmsTemplateField.reference),
    );
    await _lesson(right.id, notices, _noticeTaps);
    final six = await _shown();
    expect(six, hasLength(6));

    await _service.deletePattern(
      (await _service.customPatterns())
          .singleWhere((pattern) => pattern.senderId == 'Lake SuperApp'),
    );
    await _lesson(_cbeId, notices, _noticeTaps);
    await _takeBack();
    await _lesson(right.id, notices, _noticeTaps);
    expect(await _shown(), six);
  });

  test('typed in by hand at the right bank before that', () async {
    final notices = _six(_notice);
    await freshPhone(notices);
    final right = await seedListedBank();
    await addAccount(_cbeId, '1000123455999');
    await addAccount(right.id, '1000123455157');
    for (final day in [4, 5, 6]) {
      await TransactionRepository().saveTransaction(
        Transaction(
          amount: 100.0 + day,
          reference: buildManualTransactionReference(right.id, day),
          receiver: 'typed',
          time: _at(day, 7200).toIso8601String(),
          bankId: right.id,
          type: 'DEBIT',
          accountNumber: '1000123455157',
        ),
        skipAutoCategorization: true,
      );
    }
    await _lesson(_cbeId, notices, _noticeTaps);
    expect(await payments(), hasLength(9));
    await _takeBack();
    expect((await _lesson(right.id, notices, _noticeTaps)).added, 3);
    expect(await _shown(), [
      for (var day = 1; day <= 6; day++)
        '${right.id}: ${100.0 + day} '
            '${day < 4 ? _names[day % 3] : 'typed'} null',
    ]);
  });

  test('what hangs on them stays, also when the right account comes last',
      () async {
    // Two SMS about each payment, and only one of them shows a number.
    InboxSms alert(int day) => sms(
          'Lake SuperApp',
          'Your account 1000****5157 has been debited with ETB '
              '${100 + day}.00. Your balance is ETB ${5000 - day}.10.',
          _at(day),
        );
    final alerts = _six(alert);
    final notices = _six(_notice);
    await freshPhone([...alerts, ...notices]);
    final right = await seedListedBank();
    await addAccount(_cbeId, '1000123455999');
    await _lesson(_cbeId, notices, _noticeTaps);
    await _takeBack();
    final wrong = await payments();
    expect(wrong, hasLength(6));
    final lent = wrong[1];
    await LoanDebtRepository().upsertTransactionPerson(
      transactionReference: lent.reference,
      personName: 'Hana',
      direction: LoanDebtDirection.lent,
    );
    await TransactionRepository().saveTransaction(
      wrong[2].copyWith(receiver: 'Mama'),
      skipAutoCategorization: true,
    );

    for (final (type, taps) in [
      (alerts, {..._alertTaps}..remove(SmsTemplateField.reference)),
      (notices, _noticeTaps),
    ]) {
      await teach(
        await bankWithId(right.id),
        type.first,
        taps,
        isCredit: false,
        type: type,
        source: await _sourceFrom('Lake SuperApp'),
      );
    }
    await registerWithOldPayments(right.id, '1000123455157');
    expect(notifications.last, endsWith('6 payments added.'));
    final all = await payments();
    expect([
      for (final payment in all) _line(payment)
    ], [
      for (var day = 1; day <= 6; day++)
        '${right.id}: ${100.0 + day} '
            '${day == 3 ? 'Mama' : _names[day % 3]} ${5000 - day}.10',
    ]);
    expect(all[1].reference, lent.reference);
  });

  test('a bank that only Totals itself reads', () async {
    InboxSms debit(int day) => sms(
          'CBE',
          'Dear Abebe your Account 1*****4321 has been debited with ETB '
              '${100 + day}.00 . Your Current Balance is ETB '
              '${9000 - day}.00. Thank you for Banking with CBE! '
              'https://apps.cbe.com.et:100/?id=FT26${1000 + day}4321Q',
          _at(day),
        );
    await freshPhone(_six(debit));
    await registerWithOldPayments(_cbeId, '1000123454321');
    // As if the sender had been taught as a bank of its own, before Totals
    // could read it.
    final db = await DatabaseHelper.instance.database;
    await db.update('transactions', {'bankId': listedBankId});
    await db.delete('accounts');
    await registerWithOldPayments(_cbeId, '1000123454321');
    expect(notifications.last, endsWith('6 payments added.'));
    expect({for (final payment in await payments()) payment.bankId}, {_cbeId});
  });

  group('the right account comes last', () {
    InboxSms received(int day) => sms(
          'Lake SuperApp',
          'Dear Abebe, you received ETB ${500 + day}.00 from '
              '${_names[day % 3]}. Ref: FT2612${50 + day}CD.',
          _at(day, 3600),
        );
    const receivedTaps = {
      SmsTemplateField.amount: '509.00',
      SmsTemplateField.counterparty: 'SELAM TESFAYE',
      SmsTemplateField.reference: 'FT261259CD',
    };
    final came = [for (var day = 9; day >= 7; day--) received(day)];

    /// What was sent is at CBE by a slip. Now both types are taught under the
    /// right bank, which has no account yet.
    Future<Bank> begin() async {
      final notices = _six(_notice);
      await freshPhone([...came, ...notices]);
      final right = await seedListedBank();
      await addAccount(_cbeId, '1000123455999');
      await _lesson(_cbeId, notices, _noticeTaps);
      await _takeBack();
      for (final (type, taps, isCredit) in [
        (notices, _noticeTaps, false),
        (came, receivedTaps, true),
      ]) {
        await teach(
          right,
          type.first,
          taps,
          isCredit: isCredit,
          type: type,
          source: await _sourceFrom('Lake SuperApp'),
        );
      }
      return right;
    }

    test('and has a name that the bank greets nobody with', () async {
      final right = await begin();
      await registerWithOldPayments(
        right.id,
        '1000123455157',
        holder: 'My salary',
      );
      final all = await payments();
      expect({for (final payment in all) payment.bankId}, {right.id});
      expect(all, hasLength(9));
      // On no account, and in Totals all the same.
      expect(notifications.last, endsWith('9 payments added.'));
    });

    test('and one type is stopped while the payments move', () async {
      final right = await begin();
      final inbox = _WatchedInbox([...came, ..._six(_notice)]);
      SmsInbox.instance = inbox;
      // The import goes over all messages, and then the move does.
      inbox.atRead[2] = () async => _service.deletePattern(
            (await _service.customPatterns())
                .singleWhere((pattern) => pattern.isCredit),
          );
      await registerWithOldPayments(right.id, '1000123455157');
      expect(inbox.atRead, isEmpty);
      expect(await _shown(), [
        for (var day = 1; day <= 6; day++)
          '${right.id}: ${100.0 + day} ${_names[day % 3]} null',
      ]);
      expect(notifications.last, endsWith('6 payments added.'));
    });
  });

  test('as much, with the same left, a month before', () async {
    // Somebody who takes out the whole salary each month.
    InboxSms taken(int month) => sms(
          'DB SuperApp',
          'Dear Abebe, your account 5107****011 has been debited with ETB '
              '5000.00 for SELAM TESFAYE. Balance: ETB 50.00. Ref: '
              'DB26KL${month}01Q',
          DateTime(2026, month, 1, 9),
        );
    const taps = {
      SmsTemplateField.account: '5107****011',
      SmsTemplateField.amount: '5000.00',
      SmsTemplateField.counterparty: 'SELAM TESFAYE',
      SmsTemplateField.balance: '50.00',
    };
    await freshPhone([taken(11)]);
    await addAccount(_cbeId, '1000123455999');
    await _lesson(
      _cbeId,
      [taken(11)],
      {...taps, SmsTemplateField.reference: 'DB26KL1101Q'},
    );
    await _takeBack();
    final type = [taken(12), taken(11), taken(10)];
    await freshInbox(type);
    await teach(
      await bankWithId(_dashenId),
      type.first,
      {...taps, SmsTemplateField.reference: 'DB26KL1201Q'},
      isCredit: false,
      type: type,
      source: await _sourceFrom('DB SuperApp'),
    );
    await registerWithOldPayments(_dashenId, '5107000000011');
    expect(
      [for (final payment in await payments()) payment.time!.substring(0, 7)],
      ['2026-10', '2026-11', '2026-12'],
    );
    expect(notifications.last, endsWith('3 payments added.'));
  });

  test('the amount was wrong there as well, and the right account comes last',
      () async {
    InboxSms paid(int day) => sms(
          'Lake SuperApp',
          'Dear Abebe, your account 5107****678 has been debited with ETB '
              '${100 + day}.00 for ${_names[day % 3]}. Balance: ETB '
              '${900 - day}.50. Ref: FT2612${20 + day}AB',
          _at(day),
        );
    final type = _six(paid);
    await freshPhone(type);
    final right = await seedListedBank();
    await addAccount(_cbeId, '1000123455999');
    Map<SmsTemplateField, String> taps({required bool isRight}) => {
          SmsTemplateField.account: '5107****678',
          SmsTemplateField.amount: isRight ? '106.00' : '894.50',
          SmsTemplateField.counterparty: isRight ? 'SELAM TESFAYE' : 'SELAM',
          SmsTemplateField.balance: isRight ? '894.50' : '106.00',
          SmsTemplateField.reference: 'FT261226AB',
        };
    await _lesson(_cbeId, type, taps(isRight: false));
    expect((await payments()).last.amount, 894.5);
    await _takeBack();
    await teach(
      await bankWithId(right.id),
      type.first,
      taps(isRight: true),
      isCredit: false,
      type: type,
      source: await _sourceFrom('Lake SuperApp'),
    );
    await registerWithOldPayments(right.id, '5107123456678');
    expect(notifications.last, endsWith('6 payments added.'));
    expect(await _shown(), [
      for (var day = 1; day <= 6; day++)
        '${right.id}: ${100.0 + day} ${_names[day % 3]} ${900 - day}.50',
    ]);
  });
}
