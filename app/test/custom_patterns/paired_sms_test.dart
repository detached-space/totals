import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/joined_sms.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/utils/paired_sms.dart';

import 'paired_sms_samples.dart';

final DateTime _noon = DateTime(2026, 8, 12, 11, 47, 49);
DateTime _at(int seconds) => _noon.add(Duration(seconds: seconds));

/// How many payments come out when messages are taken one by one.
int _oneByOne(Iterable<SmsReading> readings) {
  final payments = <SavedSmsPayment>[];
  for (final reading in readings) {
    final match = findPairedPayment(reading, payments, bank: lakeside);
    if (match == null) {
      payments.add(SavedSmsPayment(payment: reading.payment, own: reading));
    } else {
      payments[payments.indexOf(match)] = SavedSmsPayment(
        payment: match.payment,
        own: match.own,
        isJoined: true,
      );
    }
  }
  return payments.length;
}

String? _nameIn(SmsReading reading) => reading.name;

/// How many pairs [readings] have at most, tried in every way there is.
int _mostPairs(List<SmsReading> readings) {
  if (readings.length < 2) return 0;
  final [first, ...others] = readings;
  var most = _mostPairs(others);
  for (final other in others) {
    if (pairedSmsEvidence(first, other, bank: lakeside) == null) continue;
    final rest = [...others]..remove(other);
    most = max(most, 1 + _mostPairs(rest));
  }
  return most;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<PairedSmsEvidence?> evidence(
    String first,
    String second, {
    required int apart,
    List<Account>? accounts,
  }) async {
    return pairedSmsEvidence(
      await readSms(first, _at(0), accounts: accounts),
      await readSms(second, _at(apart), accounts: accounts),
      bank: lakeside,
    );
  }

  group('two messages are one payment', () {
    test('an alert and a notice within three minutes', () async {
      // 400 out twice, 77 seconds apart, as a real bank sends it.
      final notice = noticeOut('400', 'HANA GIRMA DESTA', 'EC100028708889');
      expect(
        await evidence(notice, alertOut('400', '14.04'), apart: 77),
        PairedSmsEvidence.time,
      );
      // 500 in twice, 54 seconds apart, the alert last.
      expect(
        await evidence(
          noticeIn('500', 'SELAM TESFAYE', 'EC100028620604'),
          alertIn('500', '1059.24'),
          apart: 54,
        ),
        PairedSmsEvidence.time,
      );
      expect(
        await evidence(notice, alertOut('400', '14.04'), apart: 179),
        PairedSmsEvidence.time,
      );
      expect(
        await evidence(notice, alertOut('400', '14.04'), apart: 180),
        isNull,
        reason: 'nothing but the amount agrees',
      );
    });

    test('up to ten minutes when the number, balance or account agrees',
        () async {
      // Three wordings that can show a number, a balance and an account.
      SmsReading reading(
        String pattern, {
        required int at,
        String? number,
        String? balance,
        String? account,
      }) =>
          SmsReading(
            pattern: pattern,
            hasNumber: number != null,
            payment: Transaction(
              amount: 400,
              reference: number ?? '98_made up $at',
              type: 'DEBIT',
              bankId: 98,
              currentBalance: balance,
              accountNumber: account,
              time: _at(at).toIso8601String(),
            ),
          );
      PairedSmsEvidence? fit(SmsReading a, SmsReading b) =>
          pairedSmsEvidence(a, b, bank: lakeside);

      expect(
        fit(reading('a', at: 0, balance: '14.04'),
            reading('b', at: 599, balance: '14.04')),
        PairedSmsEvidence.exact,
      );
      expect(
        fit(reading('a', at: 0, number: 'FT26224XK9Q'),
            reading('b', at: 599, number: 'FT26224XK9Q')),
        PairedSmsEvidence.exact,
      );
      expect(
        fit(reading('a', at: 0, number: 'FT26224XK9Q'),
            reading('b', at: 5, number: 'FT26224XK9Q4201')),
        PairedSmsEvidence.exact,
        reason: 'a receipt link adds the end of the account to the number',
      );
      expect(
        fit(reading('a', at: 0, account: '4201', balance: '14.04'),
            reading('b', at: 599, account: '4201')),
        PairedSmsEvidence.account,
      );
      expect(
        fit(reading('a', at: 0, balance: '14.04', account: '4201'),
            reading('b', at: 600, balance: '14.04', account: '4201')),
        isNull,
        reason: 'ten minutes is the end',
      );
      expect(
        fit(reading('a', at: 0, number: 'et.lakeside.mobile'),
            reading('b', at: 200, number: 'et.lakeside.mobile')),
        isNull,
        reason: 'the link to the app is no transaction number',
      );
    });
  });

  group('two messages are two payments', () {
    test('when they are of the same type', () async {
      expect(
        await evidence(
          alertOut('400', '14.04'),
          alertOut('400', '14.04'),
          apart: 5,
        ),
        isNull,
      );
      expect(
        await evidence(
          plainNotice('400', 'HANA GIRMA'),
          plainNotice('400', 'HANA GIRMA'),
          apart: 5,
        ),
        isNull,
      );
    });

    test('when the bank, direction or amount differs', () async {
      final notice = noticeOut('400', 'HANA GIRMA DESTA', 'EC100028708889');
      expect(
        await evidence(notice, alertOut('400.50', '14.04'), apart: 5),
        isNull,
      );
      expect(
        await evidence(notice, alertIn('400', '14.04'), apart: 5),
        isNull,
      );
    });

    test('when the numbers, balances, accounts or names differ', () async {
      SmsReading reading(
        String pattern, {
        String? number,
        String? balance,
        String? account,
        String? name,
        String? holder,
      }) =>
          SmsReading(
            pattern: pattern,
            hasNumber: number != null,
            holderName: holder,
            payment: Transaction(
              amount: 400,
              reference: number ?? '98_made up',
              type: 'DEBIT',
              bankId: 98,
              currentBalance: balance,
              accountNumber: account,
              receiver: name,
              time: _noon.toIso8601String(),
            ),
          );
      PairedSmsEvidence? fit(SmsReading a, SmsReading b) =>
          pairedSmsEvidence(a, b, bank: lakeside);

      const balance = '14.04';
      expect(
        fit(reading('a', balance: balance), reading('b')),
        PairedSmsEvidence.time,
      );
      expect(
        fit(reading('a', number: 'EC100028708889', balance: balance),
            reading('b', number: 'EC100028708890')),
        isNull,
      );
      expect(
        fit(reading('a', balance: '414.04'), reading('b', balance: balance)),
        isNull,
      );
      expect(
        fit(reading('a', account: '4201', balance: balance),
            reading('b', account: '9911')),
        isNull,
      );
      expect(
        fit(reading('a', name: 'HANA GIRMA DESTA', balance: balance),
            reading('b', name: 'Selam Tesfaye')),
        isNull,
      );
      // One of them agreeing doesn't outweigh another one that differs.
      expect(
        fit(reading('a', balance: '14.04', number: 'EC100028708889'),
            reading('b', balance: '14.04', number: 'EC100028708890')),
        isNull,
      );
      expect(
        fit(reading('a', holder: 'Abebe Kebede', balance: balance),
            reading('b', holder: 'Hana Girma')),
        isNull,
        reason: 'two people with an account at this bank share the phone',
      );
      expect(
        fit(reading('a', holder: 'Abebe Kebede', balance: balance),
            reading('b', holder: 'Abebe')),
        PairedSmsEvidence.time,
      );
    });

    test('when neither shows the balance: a transfer, then airtime', () async {
      final transfer = noticeOut('100', 'HANA GIRMA DESTA', 'EC100028708889');
      final airtime = plainNotice('100', 'AIRTIME');
      expect(await evidence(transfer, airtime, apart: 5), isNull);
      // Nor with the account in both: somebody with one account has the same
      // number in every message.
      final withAccount = '$airtime A/C 00703***70214201';
      expect(await evidence(transfer, withAccount, apart: 5), isNull);
      expect(
        await evidence(alertOut('100', '14.04'), airtime, apart: 5),
        PairedSmsEvidence.time,
      );
    });
  });

  test('two accounts that show other first digits are two', () {
    SmsReading reading(String pattern, String account) => SmsReading(
          pattern: pattern,
          shownAccount: account,
          payment: Transaction(
            amount: 400,
            reference: '98_made up',
            type: 'DEBIT',
            bankId: 98,
            // Totals only keeps the end of it.
            accountNumber: account.substring(account.length - 1),
            currentBalance: pattern == 'a' ? '14.04' : null,
            time: _noon.toIso8601String(),
          ),
        );
    PairedSmsEvidence? fit(String left, String right) => pairedSmsEvidence(
          reading('a', left),
          reading('b', right),
          bank: lakeside,
        );
    expect(fit('5107********1', '5209********1'), isNull);
    expect(fit('5107********1', '5107*****4011'), PairedSmsEvidence.account);
  });

  group('two people on one phone', () {
    final hana = Account(
      accountNumber: '0070312370219911',
      bank: 98,
      balance: 0,
      accountHolderName: 'Hana Girma',
    );
    final otherAbebe = Account(
      accountNumber: '0070312370213344',
      bank: 98,
      balance: 0,
      accountHolderName: 'Abebe Alemu',
    );
    final alert = alertOut('400', '14.04');
    String dear(String name) => plainNotice('400', 'SARA ALI')
        .replaceFirst('Dear customer', 'Dear $name');
    Future<PairedSmsEvidence?> fits(
      String notice, {
      String? alertText,
      List<Account>? accounts,
    }) async {
      final evidences = {
        await evidence(notice, alertText ?? alert,
            apart: 60, accounts: accounts),
        await evidence(alertText ?? alert, notice,
            apart: 60, accounts: accounts),
      };
      return evidences.single;
    }

    test('two names in the messages that have nothing in common', () async {
      final toAbebe = alert.replaceFirst('Dear Customer', 'Dear ABEBE KEBEDE');
      expect(await fits(dear('KIDIST ALEMU'), alertText: toAbebe), isNull);
      expect(
        await fits(dear('ABEBE KEBEDE'), alertText: toAbebe),
        PairedSmsEvidence.time,
      );
    });

    test('a name typed for the account is no proof', () async {
      // The alert has no name. That the account is Abebe's was typed.
      for (final greeted in ['ABEBE KEBEDE', 'KIDIST ALEMU', 'customer']) {
        expect(
          await fits(dear(greeted)),
          PairedSmsEvidence.time,
          reason: greeted,
        );
      }
    });

    test('but a bank spells a name its own way', () async {
      final mohamed = Account(
        accountNumber: lakesideAccount.accountNumber,
        bank: 98,
        balance: 0,
        accountHolderName: 'Mohamed Ali',
      );
      expect(
        await fits(dear('MOHAMMED ALI HUSSEN'), accounts: [mohamed]),
        PairedSmsEvidence.time,
      );
      // Nor does everybody type the holder's name.
      final salary = Account(
        accountNumber: lakesideAccount.accountNumber,
        bank: 98,
        balance: 0,
        accountHolderName: 'My salary',
      );
      for (final notice in [
        noticeOut('400', 'SARA ALI', 'EC1'),
        dear('ABEBE KEBEDE'),
      ]) {
        expect(
          await fits(notice, accounts: [salary]),
          PairedSmsEvidence.time,
          reason: notice,
        );
      }
    });

    test('two who are both registered', () async {
      final accounts = [lakesideAccount, hana];
      final toHana = noticeOut('400', 'SARA ALI', 'EC1', greeted: 'HANA GIRMA');
      expect(await fits(toHana, accounts: accounts), isNull);
      expect(
        await fits(
          toHana,
          alertText: alertOut('400', '14.04', account: '00703***70219911'),
          accounts: accounts,
        ),
        PairedSmsEvidence.time,
      );
    });

    test('also when they have the same first name', () async {
      final accounts = [lakesideAccount, otherAbebe];
      expect(await fits(dear('ABEBE ALEMU'), accounts: accounts), isNull);
      // This can be either of the two.
      expect(await fits(dear('Abebe'), accounts: accounts),
          PairedSmsEvidence.time);
      expect(
        await fits(
          dear('Abebe'),
          alertText: alertOut('400', '14.04', account: '00703***70213344'),
          accounts: accounts,
        ),
        PairedSmsEvidence.time,
      );
    });

    test('are one payment when the transaction number says so', () {
      SmsReading reading(String pattern, {String? holder, double? balance}) =>
          SmsReading(
            pattern: pattern,
            hasNumber: balance == null,
            holderName: holder,
            holderIsRegistered: holder != 'kidist',
            payment: Transaction(
              amount: 400,
              reference: balance == null ? 'FT26224XK9Q' : '98_made up',
              type: 'DEBIT',
              bankId: 98,
              currentBalance: balance?.toString(),
              time: _noon.toIso8601String(),
            ),
          );
      PairedSmsEvidence? fit({double? balance}) => pairedSmsEvidence(
            reading('a', holder: 'Abebe', balance: balance),
            reading('b', holder: 'kidist', balance: balance),
            bank: lakeside,
          );
      expect(fit(), PairedSmsEvidence.exact);
      expect(fit(balance: 14.04), PairedSmsEvidence.exact);
      expect(fit(balance: 0), isNull, reason: 'both can have spent it all');
    });
  });

  group('one of several equal payments', () {
    test('the oldest one, when they are near', () async {
      // Both notices are there, and the alert comes ten seconds after the
      // first one.
      final sara = await readSms(noticeOut('5000', 'SARA ALI', 'EC1'), _at(0));
      final dawit =
          await readSms(noticeOut('5000', 'DAWIT ALEMU', 'EC2'), _at(100));
      SavedSmsPayment saved(SmsReading own) =>
          SavedSmsPayment(payment: own.payment, own: own);
      Future<String?> partner(int alertAt) async => findPairedPayment(
            await readSms(alertOut('5000', '20000.00'), _at(alertAt)),
            [saved(dawit), saved(sara)],
            bank: lakeside,
          )?.payment.receiver;
      expect(await partner(10), 'SARA ALI');
      expect(await partner(110), 'SARA ALI', reason: 'its time is up first');
      expect(await partner(185), 'DAWIT ALEMU');
    });

    test('the closest one, when only the account keeps them together', () {
      SmsReading reading(String pattern, int at) => SmsReading(
            pattern: pattern,
            shownAccount: '4201',
            payment: Transaction(
              amount: 400,
              reference: '98_made up $at',
              type: 'DEBIT',
              bankId: 98,
              currentBalance: pattern == 'b' ? '14.04' : null,
              sourceType: 'sms',
              time: _at(at).toIso8601String(),
            ),
          );
      final payments = [
        for (final at in [0, 380])
          SavedSmsPayment(
              payment: reading('a', at).payment, own: reading('a', at)),
      ];
      expect(
        findPairedPayment(reading('b', 595), payments, bank: lakeside),
        same(payments.last),
      );
    });

    test('never one that shows something else by now', () async {
      // It got its balance and account from a message that Totals no longer
      // knows about: the list of those wasn't in the backup.
      final own = await readSms(noticeOut('250', 'SARA ALI', 'EC1'), _at(0));
      Future<bool> joins(Transaction payment, String alert) async =>
          findPairedPayment(
            await readSms(alert, _at(20)),
            [SavedSmsPayment(payment: payment, own: own)],
            bank: lakeside,
          ) !=
          null;
      final complete = own.payment.copyWith(
        accountNumber: '4201',
        currentBalance: '88900.00',
      );
      expect(await joins(complete, alertOut('250', '88900.00')), isTrue);
      expect(await joins(complete, alertOut('250', '40000.00')), isFalse);
      expect(
        await joins(
          own.payment.copyWith(accountNumber: '4201'),
          alertOut('250', '40000.00', account: '00703***70219911'),
        ),
        isFalse,
      );
      // Read with other answers now, its own message shows no number.
      final numberless = SmsReading(pattern: 'own', payment: own.payment);
      final other = await readSms(
        noticeOut('250', 'SARA ALI', 'EC2'),
        _at(20),
      );
      expect(
        findPairedPayment(
          other,
          [SavedSmsPayment(payment: own.payment, own: numberless)],
          bank: lakeside,
        ),
        isNull,
      );
    });
  });

  test('names only differ when they have too little in common', () {
    const different = [
      ('HANA GIRMA DESTA', 'Selam Tesfaye'),
      ('Abebe Kebede', 'Abebe Alemu'),
      ('SELAM CAFE', 'TOMOCA CAFE'),
      ('0911223344', '251922334455'),
      ('አበበ ከበደ', 'ሰላም ግርማ'),
    ];
    const same = [
      ('HANA GIRMA DESTA', 'Hana Girma'),
      ('HANA GIRMA', 'GIRMA HANA D.'),
      ('Mohammed Ali', 'MOHAMM ALI'),
      ('0911223344', '251911223344'),
      ('HANA GIRMA', '0911223344'),
      ('አበበ ከበደ', 'ለአበበ ከበደ'),
      ('አበበ ከበደ', 'ABEBE KEBEDE'),
      ('HANA GIRMA', null),
      ('', 'HANA GIRMA'),
    ];
    for (final (left, right) in different) {
      expect(namesClearlyDiffer(left, right), isTrue, reason: '$left/$right');
      expect(namesClearlyDiffer(right, left), isTrue, reason: '$right/$left');
    }
    for (final (left, right) in same) {
      expect(namesClearlyDiffer(left, right), isFalse, reason: '$left/$right');
      expect(namesClearlyDiffer(right, left), isFalse, reason: '$right/$left');
    }
  });

  group('the payment gets what it lacks', () {
    test('and keeps everything it has', () async {
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA DESTA', 'EC100028708889'),
        _at(0),
      );
      final alert = await readSms(alertOut('400', '14.04'), _at(77));

      final joined = withSecondSms(
        notice.payment,
        alert,
        bank: lakeside,
        own: notice,
      );
      expect(joined.reference, 'EC100028708889');
      expect(joined.amount, 400);
      expect(joined.receiver, 'HANA GIRMA DESTA');
      expect(joined.currentBalance, '14.04');
      expect(joined.accountNumber, '4201');
      expect(joined.sourceFingerprint, notice.payment.sourceFingerprint);
      expect(
        joined.time,
        _at(77).toIso8601String(),
        reason: 'the balance is the one of that moment',
      );

      // Edited by hand in the meantime.
      final edited = notice.payment.copyWith(
        receiver: 'Hana from work',
        ownerAccountNumber: '1111',
        ownerAssignmentSource: Transaction.manualOwnerAssignment,
        currentBalance: '99.00',
        serviceCharge: 2,
        categoryId: 7,
        note: 'rent',
      );
      final kept = withSecondSms(edited, alert, bank: lakeside, own: notice);
      expect(kept.receiver, 'Hana from work');
      expect(kept.ownerAccountNumber, '1111');
      expect(kept.currentBalance, '99.00');
      expect(kept.serviceCharge, 2);
      expect(kept.categoryId, 7);
      expect(kept.note, 'rent');
      expect(kept.time, _at(0).toIso8601String());
      expect(kept.accountNumber, '4201');
      expect(sameSmsPayment(kept, edited), isFalse);
      expect(
        sameSmsPayment(
          kept,
          withSecondSms(kept, alert, bank: lakeside, own: notice),
        ),
        isTrue,
        reason: 'a second time adds nothing',
      );
    });

    test('and the account that only the second message names', () async {
      final savings = Account(
        accountNumber: '0070312370219911',
        bank: 98,
        balance: 0,
        accountHolderName: 'Abebe Alemu Kebede',
      );
      final accounts = [lakesideAccount, savings];
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1', greeted: 'ABEBE KEBEDE'),
        _at(0),
        accounts: accounts,
      );
      expect(notice.payment.ownerAccountNumber, lakesideAccount.accountNumber);
      final alert = await readSms(
        alertOut('400', '14.04', account: '00703***70219911'),
        _at(77),
        accounts: accounts,
      );
      expect(alert.payment.ownerAccountNumber, savings.accountNumber);
      expect(
        withSecondSms(notice.payment, alert, bank: lakeside, own: notice)
            .ownerAccountNumber,
        savings.accountNumber,
      );
    });
  });

  test('the message that names the account decides whose payment it is',
      () async {
    final hana = Account(
      accountNumber: '0070312370219911',
      bank: 98,
      balance: 0,
      accountHolderName: 'Hana Girma',
    );
    final accounts = [lakesideAccount, hana];
    Future<String?> owner(String first, String second) async {
      final own = await readSms(first, _at(0), accounts: accounts);
      return withSecondSms(
        own.payment,
        await readSms(second, _at(20), accounts: accounts),
        bank: lakeside,
        own: own,
      ).ownerAccountNumber;
    }

    final toSara = plainNotice('400', 'SARA ALI');
    final hanaSent = toSara.replaceFirst('Dear customer', 'Dear HANA GIRMA');
    // An alert whose number was mistyped in Totals.
    final unknown = alertOut('400', '14.04', account: '00703***70210000');
    final hanas = alertOut('400', '14.04', account: '00703***70219911');

    // "Dear customer": the default account was only a guess.
    expect((await readSms(toSara, _at(0), accounts: accounts)).namesAccount,
        isFalse);
    expect(await owner(toSara, hanaSent), hana.accountNumber);
    expect(await owner(toSara, hanas), hana.accountNumber);
    // And a guess doesn't take it away again.
    expect(await owner(hanaSent, toSara), hana.accountNumber);
    expect(await owner(hanas, toSara), hana.accountNumber);
    expect(await owner(hanaSent, unknown), hana.accountNumber);
    expect(await owner(toSara, unknown), lakesideAccount.accountNumber);
  });

  group('new answers about the second message', () {
    const money = r'\d[\d,]*(?:\.\d+)?';
    final body = noticeOut('400', 'HANA GIRMA DESTA', 'EC100028708889');
    Future<SmsReading> notice(String regex) => readSms(
          body,
          _at(77),
          patterns: [lakesidePattern('DEBIT', regex)],
        );
    Future<SmsReading> slip() =>
        notice('transfered ETB (?<amount>$money) to (?<receiver>\\w+) ');

    test('correct what it had added to the payment', () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final before = await slip();
      final saved =
          withSecondSms(alert.payment, before, bank: lakeside, own: alert);
      expect(saved.receiver, 'HANA', reason: 'only one word was tapped');

      final now = await notice(
        'Ref: (?<reference>[A-Z0-9]+)\\. .*?transfered ETB (?<amount>$money) '
        'to (?<receiver>.+?) in ',
      );
      final again = now.withOlderReadings([before.payment]);
      final corrected = withSecondSms(saved, again, bank: lakeside, own: alert);
      expect(corrected.receiver, 'HANA GIRMA DESTA');
      expect(corrected.currentBalance, '14.04');
      expect(corrected.reference, alert.payment.reference);
      expect(sameSmsPayment(saved, corrected), isFalse);
      expect(
        sameSmsPayment(
          corrected,
          withSecondSms(corrected, again, bank: lakeside, own: alert),
        ),
        isTrue,
      );

      // "There's no name": what was tapped wasn't one.
      final nameless = await notice('transfered ETB (?<amount>$money) to HANA');
      expect(
        withSecondSms(
          saved,
          nameless.withOlderReadings([before.payment]),
          bank: lakeside,
          own: alert,
        ).receiver,
        isNull,
      );
    });

    test('and leave everything else as it is', () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final before = await slip();
      final now = (await notice(
        'transfered ETB (?<amount>$money) to (?<receiver>.+?) in ',
      ))
          .withOlderReadings([before.payment]);

      // A name the person typed.
      final typed = alert.payment.copyWith(
        receiver: 'Hana from work',
        note: 'rent',
        categoryId: 7,
        sourceSubscriptionId: 2,
      );
      final kept = withSecondSms(typed, now, bank: lakeside, own: alert);
      expect(kept.receiver, 'Hana from work');
      expect(kept.note, 'rent');
      expect(kept.categoryId, 7);
      expect(kept.sourceSubscriptionId, 2);
      expect(sameSmsPayment(typed, kept), isTrue);

      // What the payment's own message says too.
      final own = SmsReading(
        pattern: 'own',
        payment: alert.payment.copyWith(receiver: 'HANA'),
      );
      expect(
        withSecondSms(own.payment, now, bank: lakeside, own: own).receiver,
        'HANA',
      );

      // By the new answers the message is about another amount.
      final swapped = (await notice('EC10+(?<amount>\\d+)'))
          .withOlderReadings([before.payment]);
      final saved =
          withSecondSms(alert.payment, before, bank: lakeside, own: alert);
      expect(swapped.payment.amount, 28708889);
      expect(
        withSecondSms(saved, swapped, bank: lakeside, own: alert).receiver,
        'HANA',
      );
    });
  });

  test('what a message says can be read on another isolate', () async {
    final notice = await readSms(
      noticeOut('400', 'HANA GIRMA DESTA', 'EC100028708889'),
      _at(0),
    );
    final again = notice.withOlderReadings([notice.payment]);
    expect(await compute(_nameIn, again), 'HANA GIRMA DESTA');
  });

  group('a batch of old messages', () {
    Future<PairedSmsPlan> plan(
      Iterable<SmsReading> readings, {
      List<SmsReading> onlyToJoin = const [],
      List<Transaction> saved = const [],
      List<JoinedSms> remembered = const [],
      Map<String, SmsReading> savedReadings = const {},
      Map<String, String> savedTexts = const {},
      Set<String> takenElsewhere = const {},
    }) async =>
        planPairedSms(
          bank: lakeside,
          readings: readings,
          onlyToJoin: onlyToJoin,
          savedPayments: saved,
          remembered: remembered,
          savedReadings: savedReadings,
          savedTexts: savedTexts,
          takenElsewhere: takenElsewhere,
        );
    List<String> shown(Iterable<Transaction> payments) => [
          for (final payment in payments)
            '${payment.amount} ${payment.receiver} ${payment.currentBalance}',
        ];

    test('an alert and its notice come in as one payment, in any order',
        () async {
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA DESTA', 'EC100028708889'),
        _at(0),
        id: 1,
      );
      final alert = await readSms(alertOut('400', '14.04'), _at(77), id: 2);
      for (final readings in [
        [notice, alert],
        [alert, notice],
      ]) {
        final result = await plan(readings);
        final payment = result.toSave.single;
        expect(payment.reference, 'EC100028708889');
        expect(payment.receiver, 'HANA GIRMA DESTA');
        expect(payment.currentBalance, '14.04');
        expect(result.toUpdate, isEmpty);
        final joined = result.toRemember.single;
        expect(joined.fingerprint, alert.payment.sourceFingerprint);
        expect(joined.messageId, '2');
        expect(joined.transactionReference, 'EC100028708889');
      }

      // The alert first: the payment still carries the transaction number.
      final early = await readSms(alertOut('400', '14.04'), _at(-30));
      final result = await plan([early, notice]);
      expect(result.toSave.single.reference, 'EC100028708889');
      expect(result.toSave.single.currentBalance, '14.04');
      expect(
        result.toRemember.single.fingerprint,
        early.payment.sourceFingerprint,
      );
    });

    test('four messages about two equal payments come in as two', () async {
      final orders = [
        // Alert, notice, alert, notice.
        (alert1: 0, notice1: 20, alert2: 70, notice2: 95),
        // Both alerts before both notices.
        (alert1: 0, notice1: 55, alert2: 50, notice2: 100),
        // The notices first, and the first pair further apart than it is from
        // the second one.
        (alert1: 100, notice1: 0, alert2: 185, notice2: 90),
      ];
      for (final order in orders) {
        final result = await plan([
          await readSms(alertOut('400', '600.00'), _at(order.alert1)),
          await readSms(
            noticeOut('400', 'HANA GIRMA', 'EC1001'),
            _at(order.notice1),
          ),
          await readSms(alertOut('400', '200.00'), _at(order.alert2)),
          await readSms(
            noticeOut('400', 'SELAM TESFAYE', 'EC1002'),
            _at(order.notice2),
          ),
        ]);
        expect(
          [
            for (final payment in result.toSave)
              '${payment.receiver} ${payment.currentBalance}',
          ],
          ['HANA GIRMA 600.00', 'SELAM TESFAYE 200.00'],
          reason: '$order',
        );
        expect(result.toRemember, hasLength(2));
      }
    });

    test('it makes no difference that one type is there already', () async {
      final savings = Account(
        accountNumber: '0070312370219911',
        bank: 98,
        balance: 0,
        accountHolderName: 'Abebe Kebede',
      );
      final accounts = [lakesideAccount, savings];
      final cases = [
        // Each alert ten seconds after its notice.
        (sara: 0, dawit: 100, first: 10, second: 110),
        // Almost three minutes in between.
        (sara: 0, dawit: 170, first: 5, second: 185),
        // The alerts come before the notices.
        (sara: 60, dawit: 150, first: 0, second: 100),
      ];
      for (final times in cases) {
        final notices = [
          await readSms(noticeOut('5000', 'SARA ALI', 'EC1'), _at(times.sara),
              accounts: accounts),
          await readSms(
              noticeOut('5000', 'DAWIT ALEMU', 'EC2'), _at(times.dawit),
              accounts: accounts),
        ];
        final alerts = [
          await readSms(alertOut('5000', '20000.00'), _at(times.first),
              accounts: accounts),
          await readSms(
              alertOut('5000', '15000.00', account: '00703***70219911'),
              _at(times.second),
              accounts: accounts),
        ];
        for (final (there, coming) in [(notices, alerts), (alerts, notices)]) {
          final result = await plan(
            coming,
            saved: [for (final reading in there) reading.payment],
            savedReadings: {
              for (final reading in there) reading.payment.reference: reading,
            },
          );
          expect(result.toSave, isEmpty, reason: '$times');
          expect(
            [
              for (final payment in result.toUpdate)
                '${payment.receiver} ${payment.currentBalance} '
                    '${payment.ownerAccountNumber}',
            ],
            unorderedEquals([
              'SARA ALI 20000.00 ${lakesideAccount.accountNumber}',
              'DAWIT ALEMU 15000.00 ${savings.accountNumber}',
            ]),
            reason: '$times',
          );
        }
      }
    });

    test('a payment without a notice takes no name from the next one',
        () async {
      // A shop: cash at the counter, for which the bank only sends an alert,
      // and then four customers who each pay the same.
      const names = [
        null,
        'HANA GIRMA',
        'SELAM TESFAYE',
        'DAWIT ALEMU',
        'SARA ALI'
      ];
      final readings = <SmsReading>[];
      for (final (index, name) in names.indexed) {
        readings.add(await readSms(
          alertIn('100', '${1100 + index * 100}.00'),
          _at(index * 90),
        ));
        if (name == null) continue;
        readings.add(await readSms(
          noticeIn('100', name, 'EC$index'),
          _at(index * 90 + 6),
        ));
      }
      final result = await plan(readings);
      expect(
        [
          for (final payment in result.toSave)
            '${payment.currentBalance} ${payment.creditor}',
        ],
        [
          for (final (index, name) in names.indexed)
            '${1100 + index * 100}.00 $name',
        ],
      );

      // 200 from an ATM, and a moment later 200 to somebody.
      final atm = await plan([
        await readSms(alertOut('200', '800.00'), _at(0)),
        await readSms(alertOut('200', '600.00'), _at(100)),
        await readSms(noticeOut('200', 'SELAM TESFAYE', 'EC1'), _at(103)),
      ]);
      expect(shown(atm.toSave), [
        '200.0 null 800.00',
        '200.0 SELAM TESFAYE 600.00',
      ]);
    });

    test('a message that must not come in is found in any order', () async {
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(0),
      );
      final alert = await readSms(alertOut('400', '14.04'), _at(77));
      final result = await plan([alert], onlyToJoin: [notice]);
      expect(shown(result.toSave), ['400.0 HANA GIRMA 14.04']);
      expect(result.toRemember, hasLength(1));
      // Two of them are no payment.
      final none = await plan(const [], onlyToJoin: [notice, alert]);
      expect(none.toSave, isEmpty);
      expect(none.toRemember, isEmpty);
    });

    test('everything about a payment is told, so it can stay out as a whole',
        () async {
      // The notice was a payment, and was deleted. Now the alerts are taught.
      final deleted = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(0),
      );
      final alert = await readSms(alertOut('400', '600.00'), _at(20));
      final other = await readSms(alertOut('400', '200.00'), _at(90));
      for (final readings in [
        [deleted, alert, other],
        [other, alert, deleted],
      ]) {
        final result = await plan(readings);
        expect(
          [
            for (final payment in result.toSave)
              result.messages[payment.reference],
          ],
          [
            [same(deleted), same(alert)],
            [same(other)],
          ],
        );
      }
      // Also a third message with its number, however much later it comes.
      for (final seconds in [-60, 9000]) {
        final receipt = SmsReading(
          pattern: 'receipt',
          hasNumber: true,
          payment: deleted.payment.copyWith(
            time: _at(seconds).toIso8601String(),
            sourceFingerprint: 'receipt',
          ),
        );
        final third = await plan([receipt, deleted]);
        expect(
          third.messages.values.single,
          unorderedEquals([same(deleted), same(receipt)]),
        );
      }
    });

    test('a third message with the same number is no payment', () async {
      final receipts = [
        ...lakesidePatterns,
        lakesidePattern(
          'DEBIT',
          'Receipt for ETB (?<amount>\\d+): number (?<reference>[A-Z0-9]+)',
        ),
      ];
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(20),
      );
      final receipt = await readSms(
        'Receipt for ETB 400: number EC1001.',
        _at(40),
        patterns: receipts,
      );
      for (final order in [
        [alert, notice, receipt],
        [receipt, notice, alert],
      ]) {
        final result = await plan(order);
        expect(shown(result.toSave), ['400.0 HANA GIRMA 14.04']);
      }
      // Without an alert, the two with the number are the pair.
      final two = await plan([notice, receipt]);
      expect(two.toSave.single.receiver, 'HANA GIRMA');
      expect(two.toRemember, hasLength(1));

      // Sent again hours later, with other words, it adds nothing. But it is
      // about the same payment, so it goes where that one goes.
      final late = await readSms(
        'Receipt for ETB 400: number EC1001.',
        _at(9000),
        patterns: receipts,
      );
      final all = await plan([alert, late, notice]);
      expect(shown(all.toSave), ['400.0 HANA GIRMA 14.04']);
      expect(all.messages.values.single, [
        same(notice),
        same(alert),
        same(late),
      ]);

      // The alert was the payment, and only its second SMS showed the number.
      final joined = joinedSmsFor(notice, alert.payment);
      expect(joined.number, 'EC1001');
      final known = await plan(
        [receipt],
        saved: [alert.payment],
        savedReadings: {alert.payment.reference: alert},
        remembered: [joined],
      );
      expect(known.toSave, isEmpty);
      expect(known.toUpdate, isEmpty);
    });

    test('three people get the same amount in one second', () async {
      final readings = [
        for (final name in ['HANA GIRMA', 'SARA ALI', 'DAWIT ALEMU'])
          await readSms(plainNotice('500', name), _at(0)),
      ];
      final result = await plan(readings);
      expect(
        [for (final payment in result.toSave) payment.receiver],
        unorderedEquals(['HANA GIRMA', 'SARA ALI', 'DAWIT ALEMU']),
      );
      final again = await plan(readings, saved: result.toSave);
      expect(again.toSave, isEmpty);
      // One is there already, from an old version that kept nothing about the
      // SMS. Then the same money at the same moment is the same payment.
      final old = Transaction(
        amount: 500,
        reference: readings.first.payment.reference,
        type: 'DEBIT',
        bankId: 98,
        time: _at(0).toIso8601String(),
      );
      expect((await plan([readings.first], saved: [old])).toSave, isEmpty);
    });

    test('two transfers of the same amount within minutes stay two', () async {
      final result = await plan([
        await readSms(noticeOut('400', 'HANA GIRMA', 'EC1001'), _at(0)),
        await readSms(noticeOut('400', 'SELAM TESFAYE', 'EC1002'), _at(40)),
        await readSms(alertOut('75', '900.00'), _at(60)),
        await readSms(alertOut('75', '825.00'), _at(90)),
        await readSms(alertOut('30', '795.00'), _at(100)),
        await readSms(alertIn('30', '825.00'), _at(110)),
      ]);
      expect(result.toSave, hasLength(6));
      expect(result.toRemember, isEmpty);
    });

    test(
        'a saved payment gets its second message, but only when its own is '
        'at hand', () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(77),
      );
      final both = await plan([alert, notice], saved: [alert.payment]);
      expect(both.toSave, isEmpty);
      expect(both.toUpdate.single.reference, alert.payment.reference);
      expect(both.toUpdate.single.receiver, 'HANA GIRMA');
      expect(
        both.toRemember.single.transactionReference,
        alert.payment.reference,
      );

      final alone = await plan([notice], saved: [alert.payment]);
      expect(alone.toSave.single.reference, 'EC1001');
      expect(alone.toUpdate, isEmpty);

      // It needn't be in the batch: what it says is enough.
      final known = await plan(
        [notice],
        saved: [alert.payment],
        savedReadings: {alert.payment.reference: alert},
      );
      expect(known.toSave, isEmpty);
      expect(known.toUpdate.single.receiver, 'HANA GIRMA');

      // Saved with other answers than the ones that read it now.
      final wrong = alert.payment.copyWith(amount: 14.04);
      final corrected = await plan([alert, notice], saved: [wrong]);
      expect(corrected.toSave.single.reference, 'EC1001');
      expect(corrected.toUpdate, isEmpty);
    });

    test('a message that must not come in can still belong to a payment',
        () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(77),
      );
      final other = await readSms(alertOut('75', '900.00'), _at(9000));

      final saved = await plan(
        const [],
        onlyToJoin: [notice, alert, other],
        saved: [alert.payment],
      );
      expect(saved.toSave, isEmpty);
      expect(saved.toUpdate.single.receiver, 'HANA GIRMA');

      // Also to one that comes in just now. In both lists, it may come in.
      final incoming = await plan([alert, other], onlyToJoin: [other, notice]);
      expect(
        [for (final payment in incoming.toSave) payment.receiver],
        ['HANA GIRMA', null],
      );
      expect(
        [
          for (final payment in incoming.toSave)
            incoming.messages[payment.reference],
        ],
        [
          [same(alert), same(notice)],
          [same(other)],
        ],
      );
    });

    test('new answers about joined messages correct their payments', () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(77),
      );
      final older = notice.payment.copyWith(receiver: 'HANA');
      final saved = alert.payment.copyWith(receiver: 'HANA');
      final result = await plan(
        const [],
        onlyToJoin: [
          notice.withOlderReadings([older]),
        ],
        saved: [saved],
        savedReadings: {saved.reference: alert},
        remembered: [joinedSmsFor(notice, saved)],
      );
      expect(result.toSave, isEmpty);
      expect(result.toUpdate.single.receiver, 'HANA GIRMA');
      expect(result.toUpdate.single.currentBalance, '14.04');
      expect(result.toRemember, isEmpty);
    });

    test('typed in by hand is no SMS payment', () async {
      final result = await plan(
        [
          await readSms(noticeOut('400', 'HANA GIRMA', 'EC1001'), _at(0)),
        ],
        saved: [
          Transaction(
            amount: 400,
            reference: 'manual',
            type: 'DEBIT',
            bankId: 98,
            time: _at(0).toIso8601String(),
          ),
        ],
      );
      expect(result.toSave, hasLength(1));
      expect(result.toUpdate, isEmpty);
    });

    test('a second run adds nothing, also when it was closed halfway',
        () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(77),
      );
      final other = await readSms(alertOut('75', '900.00'), _at(9000));
      final messages = [alert, notice, other];
      final first = await plan(messages);
      expect(first.toSave, hasLength(2));

      final again = await plan(
        messages,
        saved: first.toSave,
        remembered: first.toRemember,
      );
      expect(again.toSave, isEmpty);
      expect(again.toUpdate, isEmpty);
      expect(again.toRemember, isEmpty);

      // Remembered, but closed before the payments were saved.
      final resumed = await plan(messages, remembered: first.toRemember);
      expect(
        [
          for (final payment in resumed.toSave)
            '${payment.reference} ${payment.receiver} ${payment.currentBalance}',
        ],
        [
          for (final payment in first.toSave)
            '${payment.reference} ${payment.receiver} ${payment.currentBalance}',
        ],
      );
      expect(resumed.toRemember, isEmpty);
    });

    test(
        'a joined message never becomes a payment, also when its payment is '
        'gone', () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(77),
      );
      final remembered = [joinedSmsFor(notice, alert.payment)];

      // The payment's own message isn't brought in: it was deleted.
      final deleted = await plan([notice], remembered: remembered);
      expect(deleted.toSave, isEmpty);
      expect(deleted.toUpdate, isEmpty);

      // Nor does it go to another payment of the same amount.
      final otherAlert = await readSms(alertOut('400', '600.00'), _at(100));
      final beside = await plan([notice, otherAlert], remembered: remembered);
      expect(beside.toSave.single.receiver, isNull);

      // When the payment comes back, it comes back complete, and no other
      // message takes the place of its second one.
      final otherNotice = await readSms(
        noticeOut('400', 'SELAM TESFAYE', 'EC1002'),
        _at(10),
      );
      final back = await plan(
        [alert, notice, otherNotice],
        remembered: remembered,
      );
      expect(
        [for (final payment in back.toSave) payment.receiver],
        ['HANA GIRMA', 'SELAM TESFAYE'],
      );
      expect(back.toSave.first.currentBalance, '14.04');
      expect(
        back.messages[back.toSave.first.reference],
        [same(alert), same(notice)],
      );
    });

    test('a message that lost a space on arrival is the same one', () async {
      final body = alertOut('400', '14.04');
      final glued = body.replaceFirst('has been ', 'hasbeen ');
      final live = await readSms(body, _at(0));
      // The live copy was saved without the space.
      final saved = Transaction(
        amount: 400,
        reference: live.payment.reference,
        type: 'DEBIT',
        bankId: 98,
        time: _at(0).toIso8601String(),
        sourceType: 'sms',
        sourceFingerprint: 'fingerprint of the glued text',
      );
      final inbox = await readSms(body, _at(4), id: 7);
      expect(
        (await plan([inbox], saved: [saved])).toSave,
        hasLength(1),
        reason: 'without the text there is no telling',
      );
      expect(
        (await plan(
          [inbox],
          saved: [saved],
          savedTexts: {saved.reference: glued},
        ))
            .toSave,
        isEmpty,
      );
      // Weeks later the same letters are another payment.
      final later = await readSms(body, _at(30 * 24 * 3600), id: 8);
      expect(
        (await plan(
          [later],
          saved: [saved],
          savedTexts: {saved.reference: glued},
        ))
            .toSave,
        hasLength(1),
      );

      // One that only kept the phone's number for its message.
      final numbered = Transaction(
        amount: 400,
        reference: 'numbered',
        type: 'DEBIT',
        bankId: 98,
        time: _at(0).toIso8601String(),
        sourceType: 'sms',
        sourceMessageId: '7',
      );
      expect((await plan([inbox], saved: [numbered])).toSave, isEmpty);
      final reused = await readSms(body, _at(30 * 24 * 3600), id: 7);
      expect((await plan([reused], saved: [numbered])).toSave, hasLength(1));

      // And one that was joined.
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(30),
      );
      final row = joinedSmsFor(notice, live.payment);
      final remembered = JoinedSms(
        bankId: row.bankId,
        fingerprint: 'fingerprint of the glued text',
        textKey: row.textKey,
        receivedAt: row.receivedAt,
        transactionReference: row.transactionReference,
      );
      expect(
        (await plan([notice], remembered: [remembered])).toSave,
        isEmpty,
      );
      final laterNotice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(30 * 24 * 3600),
      );
      expect(
        (await plan([laterNotice], remembered: [remembered])).toSave,
        hasLength(1),
      );
    });

    test('two messages of one second are two payments', () async {
      // The transfer, what it cost, and a notice about each. Without a number
      // in the message, the reference is made from the date.
      final transfer = await readSms(alertOut('400', '600.00'), _at(0), id: 1);
      final fee = await readSms(alertOut('5.75', '594.25'), _at(0), id: 2);
      expect(fee.payment.reference, transfer.payment.reference);
      final alerts = await plan([fee, transfer]);
      expect(
        shown(alerts.toSave),
        ['400.0 null 600.00', '5.75 null 594.25'],
      );
      expect(
        {for (final payment in alerts.toSave) payment.reference},
        hasLength(2),
      );

      final messages = [
        transfer,
        fee,
        await readSms(plainNotice('5.75', 'SMS FEE'), _at(0), id: 3),
        await readSms(noticeOut('400', 'HANA GIRMA', 'EC1001'), _at(4), id: 4),
      ];
      const both = ['5.75 SMS FEE 594.25', '400.0 HANA GIRMA 600.00'];
      final result = await plan(messages);
      expect(shown(result.toSave), unorderedEquals(both));

      // The two alerts were there already.
      final saved = await plan(messages, saved: alerts.toSave);
      expect(saved.toSave, isEmpty);
      expect(shown(saved.toUpdate), unorderedEquals(both));

      // Saved by an old version, which kept nothing about the SMS.
      final old = [
        for (final payment in alerts.toSave)
          Transaction(
            amount: payment.amount,
            reference: payment.reference,
            type: payment.type,
            bankId: payment.bankId,
            time: payment.time,
            currentBalance: payment.currentBalance,
          ),
      ];
      expect((await plan([transfer, fee], saved: old)).toSave, isEmpty);
    });

    test('a number that another bank uses costs no payment', () async {
      final alert = await readSms(alertOut('400', '14.04'), _at(0));
      final notice = await readSms(
        noticeOut('400', 'HANA GIRMA', 'EC1001'),
        _at(77),
      );
      final result = await plan([alert, notice], takenElsewhere: {'EC1001'});
      expect(shown(result.toSave), ['400.0 HANA GIRMA 14.04']);
      expect(result.toSave.single.reference, alert.payment.reference);

      final alone = await plan([notice], takenElsewhere: {'EC1001'});
      expect(alone.toSave, isEmpty, reason: 'it could not be saved');
    });

    test('the same words a month later belong to another payment', () async {
      const month = 30 * 24 * 3600;
      final first = await readSms(plainNotice('400', 'HANA GIRMA'), _at(20));
      final firstAlert = await readSms(alertOut('400', '600.00'), _at(0));
      final before = await plan([first, firstAlert]);
      expect(before.toSave.single.receiver, 'HANA GIRMA');

      final again = await readSms(
        plainNotice('400', 'HANA GIRMA'),
        _at(month + 20),
      );
      final alert = await readSms(alertOut('400', '200.00'), _at(month));
      final after = await plan(
        [again, alert],
        saved: before.toSave,
        remembered: before.toRemember,
      );
      expect(after.toSave.single.currentBalance, '200.00');
      expect(after.toSave.single.receiver, 'HANA GIRMA');
      expect(after.toUpdate, isEmpty);
    });

    test('the same words count every month, with and without an alert',
        () async {
      const month = 30 * 24 * 3600;
      Future<SmsReading> rent(int at) =>
          readSms(plainNotice('4000', 'HANA GIRMA'), _at(at));
      final readings = [
        await rent(0),
        await readSms(alertOut('4000', '9000.00'), _at(40)),
        await rent(month),
        await rent(2 * month),
        await readSms(alertOut('4000', '1000.00'), _at(2 * month + 40)),
      ];
      const payments = [
        '4000.0 HANA GIRMA 9000.00',
        '4000.0 HANA GIRMA null',
        '4000.0 HANA GIRMA 1000.00',
      ];
      final result = await plan(readings);
      expect(shown(result.toSave), payments);
      // Each has a message of its own, though two have the same words.
      expect(
        [
          for (final payment in result.toSave)
            result.ownMessages[payment.reference],
        ],
        [same(readings[0]), same(readings[2]), same(readings[3])],
      );

      // Read again, or read again later than it came in: nothing is new.
      final again = await plan(
        [
          ...readings,
          await rent(month + 3600),
        ],
        saved: result.toSave,
        remembered: result.toRemember,
      );
      expect(again.toSave, isEmpty);
      expect(again.toUpdate, isEmpty);
      expect(again.toRemember, isEmpty);

      // One of Totals' own patterns has to read who got the money. It can also
      // take a reminder for a payment, and that comes every month.
      SmsPattern own(String regex) => SmsPattern(
            bankId: lakeside.id,
            senderId: 'LAKESIDE',
            regex: regex,
            type: 'DEBIT',
            description: 'Lakeside',
            refRequired: false,
          );
      for (final (pattern, times) in [
        (own(r'moved (?<amount>\d+) Birr to (?<receiver>[A-Z ]+)\.'), 3),
        (own(r'moved (?<amount>\d+) Birr'), 1),
      ]) {
        final result = await plan([
          for (final at in [0, month, 2 * month])
            await readSms(
              plainNotice('4000', 'HANA GIRMA'),
              _at(at),
              patterns: [pattern],
            ),
        ]);
        expect(result.toSave, hasLength(times), reason: pattern.regex);
      }

      // And one month at a time.
      final first = await plan(readings.take(2));
      final second = await plan(
        readings,
        saved: first.toSave,
        remembered: first.toRemember,
      );
      expect(shown(second.toSave), payments.skip(1));
      expect(second.toUpdate, isEmpty);
    });

    test('one payment for every pair, whatever the inbox', () async {
      const names = ['HANA GIRMA', 'SELAM TESFAYE', 'DAWIT ALEMU', 'SARA ALI'];
      for (var seed = 0; seed < 150; seed++) {
        final random = Random(seed);
        final count = 2 + random.nextInt(12);
        final readings = <SmsReading>[];
        final balances = <double>[];
        var clock = 0;
        var balance = 50000.0;
        for (var i = 0; i < count; i++) {
          // Few amounts, close together: many payments look alike.
          final amount = const [100, 250, 400][random.nextInt(3)];
          clock += 15 + random.nextInt(random.nextBool() ? 60 : 4000);
          balance -= amount;
          balances.add(balance);
          final alertAt = clock;
          final noticeAt = clock + random.nextInt(200) - 100;
          readings
            ..add(await readSms(
              alertOut('$amount', balance.toStringAsFixed(2)),
              _at(alertAt),
            ))
            ..add(await readSms(
              noticeOut('$amount', names[random.nextInt(4)], 'EC$seed$i'),
              _at(noticeAt),
            ));
        }
        // One by one too: in the order they arrive, and one type after the
        // other, the way "Reparse accounts" brings in what was missed.
        readings.sort((a, b) => a.time!.compareTo(b.time!));
        expect(_oneByOne(readings), count, reason: 'inbox $seed');
        final alerts = [
          for (final reading in readings)
            if (reading.number == null) reading,
        ];
        final notices = [
          for (final reading in readings)
            if (reading.number != null) reading,
        ];
        expect(_oneByOne([...alerts, ...notices]), count, reason: '$seed');
        expect(_oneByOne([...notices, ...alerts]), count, reason: '$seed');

        readings.shuffle(random);
        final result = await plan(readings);
        expect(result.toSave, hasLength(count), reason: 'inbox $seed');
        expect(result.toRemember, hasLength(count), reason: 'inbox $seed');

        // The same pairs come out when one type was there before.
        for (final (there, coming) in [(notices, alerts), (alerts, notices)]) {
          final before = await plan(there);
          final after = await plan(
            coming,
            saved: before.toSave,
            savedReadings: {
              for (final payment in before.toSave)
                payment.reference: there.singleWhere((reading) =>
                    reading.payment.sourceFingerprint ==
                    payment.sourceFingerprint),
            },
          );
          expect(after.toSave, isEmpty, reason: 'inbox $seed');
          expect(
            shown(after.toUpdate),
            unorderedEquals(shown(result.toSave)),
            reason: 'inbox $seed',
          );
        }
        // The newest payment shows the newest balance.
        expect(
          result.toSave.last.currentBalance,
          balances.last.toStringAsFixed(2),
          reason: 'inbox $seed',
        );
      }
    });

    test('no message stays alone that could have a partner', () async {
      final savings = Account(
        accountNumber: '0070312370219911',
        bank: 98,
        balance: 0,
        accountHolderName: 'Hana Girma',
      );
      final accounts = [lakesideAccount, savings];
      const names = ['SELAM TESFAYE', 'DAWIT ALEMU'];
      var pairs = 0;
      for (var seed = 0; seed < 400; seed++) {
        final random = Random(seed);
        // Alerts of two accounts, notices to two people and plain notices, all
        // of one amount and minutes apart, so that some fit and some don't.
        final readings = <SmsReading>[];
        for (var i = 0; i < 3 + random.nextInt(6); i++) {
          final name = names[random.nextInt(2)];
          readings.add(await readSms(
            switch (random.nextInt(4)) {
              0 => alertOut('100', '${9000 - i}.00'),
              1 =>
                alertOut('100', '${9000 - i}.00', account: '00703***70219911'),
              2 => noticeOut('100', name, 'EC$i',
                  greeted: random.nextBool() ? 'HANA GIRMA' : 'ABEBE KEBEDE'),
              _ => plainNotice('100', name),
            },
            _at(random.nextInt(420)),
            accounts: accounts,
          ));
        }
        final different = {
          for (final reading in readings)
            reading.payment.sourceFingerprint: reading,
        }.values.toList();
        final most = _mostPairs(different);
        final result = await plan(different);
        expect(result.toRemember, hasLength(most), reason: 'inbox $seed');
        expect(
          result.toSave,
          hasLength(different.length - most),
          reason: 'inbox $seed',
        );
        pairs += most;
      }
      expect(pairs, greaterThan(400));
    });
  });
}
