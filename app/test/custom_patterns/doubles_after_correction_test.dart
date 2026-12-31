import 'package:flutter_test/flutter_test.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/loan_debt_entry.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/loan_debt_repository.dart';
import 'package:totals/repositories/transaction_location_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/older_answers.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

/// Read wrong, a payment hides that it's in Totals already: from the bank's
/// other SMS about it, or typed in by hand. Right answers find that out.

const _sender = 'COOPayEBIRR';
const _names = ['SELAM TESFAYE', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _at(int day, [int seconds = 0]) =>
    DateTime(2026, 12, day, 9, 15).add(Duration(seconds: seconds));

/// The bank sends two SMS about each payment: an alert with the balance, and a
/// notice with the name.
InboxSms _alert(int day) => sms(
      _sender,
      'Your account 1000****5157 has been debited with ETB ${100 + day}.00. '
      'Your balance is ETB ${5000 - day}.10.',
      _at(day, 40),
    );
InboxSms _notice(int day, {int at = 0, String? name}) => sms(
      _sender,
      'Dear Abebe, you sent ETB ${100 + day}.00 to '
      '${name ?? _names[day % 3]} today. Thank you!',
      _at(day, at),
    );

const _alertTaps = {
  SmsTemplateField.account: '1000****5157',
  SmsTemplateField.amount: '106.00',
  SmsTemplateField.balance: '4994.10',
};
const _alertSwapped = {
  SmsTemplateField.account: '1000****5157',
  SmsTemplateField.amount: '4994.10',
  SmsTemplateField.balance: '106.00',
};
const _noticeTaps = {
  SmsTemplateField.amount: '106.00',
  SmsTemplateField.counterparty: 'SELAM TESFAYE',
};

const _six = [
  '101.0 HANA GIRMA 4999.10',
  '102.0 DAWIT ALEMU 4998.10',
  '103.0 SELAM TESFAYE 4997.10',
  '104.0 HANA GIRMA 4996.10',
  '105.0 DAWIT ALEMU 4995.10',
  '106.0 SELAM TESFAYE 4994.10',
];

Future<List<String>> _shown() async => [
      for (final payment in await payments())
        '${payment.amount} ${payment.receiver} ${payment.currentBalance}',
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_doubles_after_correction_test'));

  final alerts = [for (var day = 6; day >= 1; day--) _alert(day)];
  final notices = [for (var day = 6; day >= 1; day--) _notice(day)];
  late Bank bank;

  Future<void> begin() async {
    await freshPhone([...alerts, ...notices]);
    bank = await seedListedBank();
    await addAccount(bank.id, '1000123455157');
  }

  test('the alerts were wrong: the notices keep their payments', () async {
    await begin();
    await teachAndBringIn(bank, alerts, _alertSwapped, isCredit: false);
    await teachAndBringIn(bank, notices, _noticeTaps, isCredit: false);
    var all = await payments();
    expect(all, hasLength(12), reason: 'nothing shows that they are six');
    // The person found the ones that are right.
    final right = all.singleWhere((payment) => payment.amount == 103);
    await TransactionRepository().saveTransaction(
      right.copyWith(note: 'the rent'),
      skipAutoCategorization: true,
    );
    // And wrote something on one that isn't.
    final wrong = all.singleWhere((payment) => payment.amount == 4998.10);
    await TransactionRepository().saveTransaction(
      wrong.copyWith(note: 'what is this?'),
      skipAutoCategorization: true,
    );
    final places = TransactionLocationRepository();
    await places.assignLocation(
      transaction: wrong,
      latitude: 9.01,
      longitude: 38.76,
      placeName: 'Bole',
    );

    final result =
        await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
    expect((result.added, result.fixed), (0, 6));
    expect(await _shown(), _six);
    all = await payments();
    expect(all[2].reference, right.reference);
    expect(all[2].note, 'the rent');
    expect(all[1].note, 'what is this?');
    final place =
        (await places.getForTransactionReferences({all[1].reference})).single;
    expect(place.placeName, 'Bole');

    // The way from a payment that went to the one that stayed.
    expect(await JoinedSmsRepository().joinedTo(wrong), all[1].reference);
    // Once more changes nothing.
    final again =
        await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
    expect(again.isEmpty, isTrue);
    expect(await _shown(), _six);
  });

  test('both were wrong, and both are put right before the payments are',
      () async {
    await begin();
    await teachAndBringIn(bank, alerts, _alertSwapped, isCredit: false);
    await teachAndBringIn(bank, notices, _noticeTaps, isCredit: true);
    expect(await payments(), hasLength(12));
    final both = [
      await teach(bank, alerts.first, _alertTaps,
          isCredit: false, type: alerts),
      await teach(bank, notices.first, _noticeTaps,
          isCredit: false, type: notices),
    ];
    final result = await TaughtHistoryService.instance.bringIn(
      bankId: bank.id,
      saved: [for (final saved in both) saved.pattern],
      replaced: [for (final saved in both) ...saved.replaced],
    );
    expect(result.fixed, 12);
    expect(await _shown(), _six);
  });

  group('payments that Totals knows little about', () {
    for (final (what, columns) in [
      ('it kept none of their texts', null),
      (
        "nor which SMS they're from",
        {
          'sourceType': null,
          'sourceMessageId': null,
          'sourceFingerprint': null,
        },
      ),
    ]) {
      test(what, () async {
        await begin();
        await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
        final db = await DatabaseHelper.instance.database;
        await db.delete('transaction_source_sms');
        if (columns != null) await db.update('transactions', columns);
        await teachAndBringIn(bank, notices, _noticeTaps, isCredit: true);
        expect(await payments(), hasLength(12));
        await teachAndBringIn(bank, notices, _noticeTaps, isCredit: false);
        expect(await _shown(), _six);
      });
    }

    test('they came in live, and the phone was off for two hours', () async {
      InboxSms late(InboxSms sms) => InboxSms(
            address: sms.address,
            body: sms.body,
            date: sms.date!.add(const Duration(hours: 2)),
            id: sms.id,
          );
      await freshPhone();
      bank = await seedListedBank();
      await addAccount(bank.id, '1000123455157');
      await teach(bank, notices.first, _noticeTaps,
          isCredit: false, type: notices);
      for (final notice in notices.reversed) {
        await SmsService.processMessage(
          notice.body,
          notice.address,
          messageDate: notice.date,
          sourceMessageId: notice.id,
          allowRemoteBankFetch: false,
        );
      }
      await freshInbox([...alerts.map(late), ...notices.map(late)]);
      await teachAndBringIn(bank, alerts, _alertSwapped, isCredit: false);
      expect(await payments(), hasLength(12));
      await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
      expect(await _shown(), _six);
    });
  });

  /// From here on the app gets closed when it has [left] payments and wants to
  /// take one more out.
  Future<void> closeAt(int left) async {
    final db = await DatabaseHelper.instance.database;
    await db.execute(
      'CREATE TRIGGER closed BEFORE DELETE ON transactions '
      'WHEN (SELECT COUNT(*) FROM transactions) <= $left '
      "BEGIN SELECT RAISE(ABORT, 'closed'); END",
    );
  }

  Future<void> openAgain() async {
    final db = await DatabaseHelper.instance.database;
    await db.execute('DROP TRIGGER closed');
    await TaughtHistoryService.instance.finishUnfinished();
  }

  test('the app is closed right after the payments are put right', () async {
    await begin();
    await teachAndBringIn(bank, alerts, _alertSwapped, isCredit: false);
    await teachAndBringIn(bank, notices, _noticeTaps, isCredit: false);
    await closeAt(9);
    await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
    expect(await payments(), hasLength(12), reason: 'all of them or none');
    await openAgain();
    expect(await _shown(), _six);
  });

  test('the notices were money in by a slip', () async {
    await begin();
    await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
    await teachAndBringIn(bank, notices, _noticeTaps, isCredit: true);
    final all = await payments();
    expect(all, hasLength(12));
    // One got another name from the user.
    await TransactionRepository().saveTransaction(
      all
          .singleWhere(
              (payment) => payment.type == 'CREDIT' && payment.amount == 105)
          .copyWith(creditor: 'Dawit, for the car'),
      skipAutoCategorization: true,
    );
    final result =
        await teachAndBringIn(bank, notices, _noticeTaps, isCredit: false);
    expect(result.fixed, 6);
    expect(await _shown(), [
      for (final payment in _six)
        payment.replaceFirst('105.0 DAWIT ALEMU', '105.0 Dawit, for the car'),
    ]);
  });

  test("Dashen's app shows no balance, and was money in by a slip", () async {
    final own = [
      for (var day = 6; day >= 1; day--)
        sms(
          'DashenBank',
          "Dear Customer, your account '5107******011' is debited with ETB "
              '${100 + day}.00 on 0$day/12/2026 at 09:15:08 AM. Your current '
              'balance is ETB ${900 - day}.40. Dashen Bank - Always one step '
              'ahead!',
          _at(day, 8),
        ),
    ];
    final app = [
      for (var day = 6; day >= 1; day--)
        sms(
          'DB SuperApp',
          'Dear Abebe, you have successfully transferred ETB ${100 + day}.00 '
              'to ${_names[day % 3]}. Thank you for using Dashen Super App.',
          _at(day),
        ),
    ];
    await freshPhone([...own, ...app]);
    await registerWithOldPayments(4, '5107000000011');
    for (final isCredit in [true, false]) {
      await teachAndBringIn(
        await bankWithId(4),
        app,
        _noticeTaps,
        isCredit: isCredit,
        source: isCredit ? sourceOf(app) : null,
      );
    }
    expect(await _shown(), [
      for (var day = 1; day <= 6; day++)
        '${100.0 + day} ${_names[day % 3]} ${900 - day}.40',
    ]);
  });

  test('two real payments of the same amount stay two', () async {
    // Both have a notice, and only the first one an alert.
    final inbox = [
      _alert(6),
      _notice(6),
      _notice(6, at: 160, name: 'SARA ALI'),
    ];
    await freshPhone(inbox);
    bank = await seedListedBank();
    await addAccount(bank.id, '1000123455157');
    await teachAndBringIn(bank, inbox.sublist(1), _noticeTaps, isCredit: false);
    await teachAndBringIn(bank, [inbox.first], _alertSwapped, isCredit: false);
    expect(await payments(), hasLength(3));
    await teachAndBringIn(bank, [inbox.first], _alertTaps, isCredit: false);
    expect(await _shown(), [
      '106.0 SELAM TESFAYE 4994.10',
      '106.0 SARA ALI null',
    ]);
  });

  test('a payment something else counts on stays', () async {
    await begin();
    await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
    await teachAndBringIn(bank, notices, _noticeTaps, isCredit: true);
    // Lent, by the look of the wrong one.
    final wrong =
        (await payments()).firstWhere((payment) => payment.type == 'CREDIT');
    await LoanDebtRepository().upsertTransactionPerson(
      transactionReference: wrong.reference,
      personName: 'Hana',
      direction: LoanDebtDirection.borrowed,
    );
    await teachAndBringIn(bank, notices, _noticeTaps, isCredit: false);
    final all = await payments();
    expect(all, hasLength(7));
    expect(
      {for (final payment in all) payment.reference},
      contains(wrong.reference),
    );
  });

  group('one type was taught and deleted, then the other one', () {
    for (final (alertFirst, isForgotten) in [
      (true, false),
      (false, false),
      (true, true),
    ]) {
      test(
          '${alertFirst ? 'the alerts' : 'the notices'} first'
          '${isForgotten ? ', and nothing is left of the answers' : ''}',
          () async {
        await begin();
        Future<void> alert() =>
            teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
        Future<void> notice() =>
            teachAndBringIn(bank, notices, _noticeTaps, isCredit: false);
        await (alertFirst ? alert() : notice());
        final service = CustomPatternService.instance;
        await service.deletePattern((await service.customPatterns()).single);
        if (isForgotten) await OlderAnswers.forgetAll();
        await (alertFirst ? notice() : alert());
        expect(await _shown(), _six);
      });
    }
  });

  group('payments typed in by hand', () {
    Future<void> typeIn(int bankId, double amount, DateTime at, String name) =>
        TransactionRepository().saveTransaction(
          Transaction(
            amount: amount,
            reference: buildManualTransactionReference(
              bankId,
              at.microsecondsSinceEpoch,
            ),
            receiver: name,
            time: at.toIso8601String(),
            bankId: bankId,
            type: 'DEBIT',
            accountNumber: bankId == 1 ? '1000123454321' : '1000123455157',
            currentBalance: '77.00',
          ),
          skipAutoCategorization: true,
        );
    InboxSms fee(int month) => sms(
          'CBE',
          'Dear Abebe, a school fee of ETB ${2000 + month}.00 was taken from '
              'your account 1*****4321 for BOLE SCHOOL. You now have ETB '
              '${9000 + month}.25. Thank you for Banking with CBE!',
          DateTime(2026, month, 5, 9, 15),
        );
    final fees = [fee(12), fee(11), fee(10)];
    Future<void> lesson({
      bool isRight = true,
      String name = 'BOLE SCHOOL',
    }) async =>
        teachAndBringIn(
          await bankWithId(1),
          fees,
          {
            SmsTemplateField.account: '1*****4321',
            SmsTemplateField.amount: isRight ? '2012.00' : '9012.25',
            SmsTemplateField.counterparty: name,
            SmsTemplateField.balance: isRight ? '9012.25' : '2012.00',
          },
          isCredit: false,
        );

    for (final isClosed in [false, true]) {
      test(
          'are found once the answers are right'
          '${isClosed ? ', also when the app is closed then' : ''}', () async {
        await freshPhone(fees);
        await addAccount(1, '1000123454321');
        for (final month in [12, 11, 10]) {
          await typeIn(
              1, 2000.0 + month, DateTime(2026, month, 5, 20), 'School');
        }
        // The balance tapped as the amount, then right.
        await lesson(isRight: false);
        expect(await payments(), hasLength(6));
        if (isClosed) await closeAt(6);
        await lesson();
        if (isClosed) await openAgain();
        final all = await payments();
        expect(all, hasLength(3));
        expect({for (final payment in all) payment.receiver}, {'School'});
      });
    }

    test('stand for one of two SMS with the same words', () async {
      // Neither a number nor a balance tells the two apart.
      InboxSms bus(int day) => sms(
            'Lake Pay',
            'You paid ETB 10.00 to ANBESSA BUS with Lake Pay.',
            DateTime(2026, 12, day, 8, day),
          );
      final monday = bus(7);
      final inbox = await freshPhone([monday]);
      final service = CustomPatternService.instance;
      final lake =
          await service.newCustomBank(name: 'Lake', address: 'Lake Pay');
      Future<void> taught(
        Map<SmsTemplateField, String> more, {
        bool isCredit = false,
      }) async =>
          teachAndBringIn(
            lake,
            [monday],
            {SmsTemplateField.amount: '10.00', ...more},
            isCredit: isCredit,
            source: (await service.loadSources(force: true)).single,
          );
      await addAccount(lake.id, '1000123455157');
      await typeIn(lake.id, 10, DateTime(2026, 12, 7, 9), 'Bus');
      await taught(const {});
      expect(await payments(), hasLength(1));

      final tuesday = bus(8);
      await SmsService.processMessage(
        tuesday.body,
        tuesday.address,
        messageDate: tuesday.date,
        allowRemoteBankFetch: false,
      );
      inbox.messages = [tuesday, monday];
      expect(await payments(), hasLength(2));
      final reference = (await payments()).last.reference;
      const name = {SmsTemplateField.counterparty: 'ANBESSA BUS'};
      // Then only a name, and then money in by a slip and out again.
      for (final isCredit in [false, true, false]) {
        await taught(name, isCredit: isCredit);
        final all = await payments();
        expect(
          [for (final payment in all) payment.receiver ?? payment.creditor],
          ['Bus', 'ANBESSA BUS'],
          reason: isCredit ? 'in' : 'out',
        );
        expect(all.last.reference, reference);
      }
    });

    test('are payments of their own when only a name was wrong', () async {
      await freshPhone(fees);
      await addAccount(1, '1000123454321');
      await lesson(name: 'BOLE');
      // As much again on the same day, somewhere the bank sends no SMS about.
      await typeIn(1, 2011, DateTime(2026, 11, 5, 20), 'Books');
      await lesson();
      expect([
        for (final payment in await payments())
          '${payment.amount} ${payment.receiver}',
      ], [
        '2010.0 BOLE SCHOOL',
        '2011.0 BOLE SCHOOL',
        '2011.0 Books',
        '2012.0 BOLE SCHOOL',
      ]);
    });

    for (final (what, slip) in [
      ('the balance was taken for the amount', _alertSwapped),
      (
        'the balance was skipped',
        {..._alertTaps}..remove(SmsTemplateField.balance),
      ),
    ]) {
      test('stand for both SMS about a payment, also when $what', () async {
        await begin();
        await typeIn(bank.id, 103, _at(3, 7200), 'typed');
        await teachAndBringIn(bank, notices, _noticeTaps, isCredit: false);
        expect(await payments(), hasLength(6));
        await teachAndBringIn(bank, alerts, slip, isCredit: false);
        await teachAndBringIn(bank, alerts, _alertTaps, isCredit: false);
        expect(await _shown(), [
          for (final payment in _six)
            payment.startsWith('103') ? '103.0 typed 77.00' : payment,
        ]);
      });
    }
  });
}
