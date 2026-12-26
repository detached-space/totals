import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/custom_pattern_service.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _withNumber = r'account (?<account>[\d*]+) .*?ETB (?<amount>[\d.]*\d)';
const _withoutNumber = r'ETB (?<amount>[\d.]*\d)';

/// Something the user taught, [day] days into the month.
Future<void> _taught(int day, String regex, String example) =>
    CustomSmsPatternRepository().insertPattern(
      CustomSmsPattern(
        bankId: listedBankId,
        senderId: 'COOPayEBIRR',
        regex: regex,
        type: 'DEBIT',
        skeleton: '',
        hasAccount: regex.contains('account>'),
        exampleBody: example,
        createdAt: DateTime(2026, 12, day),
      ),
    );

Future<(String, String)> _prefill() async {
  final prefill =
      await CustomPatternService.instance.accountPrefill(listedBankId);
  return (prefill.accountNumber, prefill.holderName);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_account_prefill_test'));
  setUp(freshPhone);

  test('the number and the name come from the same SMS, the newest with both',
      () async {
    await _taught(
      3,
      _withNumber,
      'Dear Hana, your account 1000****5678 was debited with ETB 10.00.',
    );
    await _taught(
      5,
      _withNumber,
      'Dear Abebe, your account 5107******011 was debited with ETB 20.00.',
    );
    // Taught last, but shows no number.
    await _taught(9, _withoutNumber, 'Dear Selam, you sent ETB 30.00.');
    expect(await _prefill(), ('5107******011', 'Abebe'));
  });

  test('"Dear Customer": the name on the other accounts, or nothing',
      () async {
    await _taught(
      3,
      _withNumber,
      'Dear Customer, your account 1000****5678 was debited with ETB 10.00.',
    );
    expect(await _prefill(), ('1000****5678', ''));

    await addAccount(1, '1000123455678', holder: 'Abebe Kebede');
    await addAccount(4, '5107123456011', holder: 'Hana Girma');
    await addAccount(2, '0132012345678', holder: 'ABEBE  KEBEDE');
    expect(await _prefill(), ('1000****5678', 'Abebe Kebede'));
  });

  test("a greeting with the bank's own name is nobody's either", () async {
    await addAccount(1, '1000123455678', holder: 'Abebe Kebede');
    for (final (day, greeting) in [
      (3, 'Dear Coop user'),
      (4, 'Dear COOP'),
      (5, 'Dear Cooperative Bank of Oromia Customer'),
    ]) {
      await _taught(
        day,
        _withNumber,
        '$greeting, your account 1000****5678 was debited with ETB 10.00.',
      );
      expect(
        await _prefill(),
        ('1000****5678', 'Abebe Kebede'),
        reason: greeting,
      );
    }
  });

  test('no message shows a number, and nothing was taught at all', () async {
    expect(await _prefill(), ('', ''));
    final service = CustomPatternService.instance;
    expect((await service.accountPrefill(listedBankId)).isTaught, isFalse);
    await _taught(9, _withoutNumber, 'Dear Selam, you sent ETB 30.00.');
    expect(await _prefill(), ('', 'Selam'));
    final prefill = await service.accountPrefill(listedBankId);
    expect(prefill.isTaught, isTrue);
    expect(prefill.showsNumber, isFalse);
    expect(prefill.greetedName, 'Selam');
  });

  test('never the number of an account that is there already', () async {
    await _taught(
      3,
      _withNumber,
      'Dear Hana, your account 1000****9911 was debited with ETB 10.00.',
    );
    await _taught(
      5,
      _withNumber,
      'Dear Abebe, your account 1000****5678 was debited with ETB 20.00.',
    );
    // However it was typed.
    await addAccount(listedBankId, '1000123455678');
    expect(await _prefill(), ('1000****9911', 'Hana'));
    await addAccount(listedBankId, '1000****9911', holder: 'Hana Girma');
    final prefill =
        await CustomPatternService.instance.accountPrefill(listedBankId);
    expect(prefill.accountNumber, '');
    expect(prefill.showsNumber, isTrue);
    expect(prefill.hasAccount, isTrue);
  });

  test("the user's second account shows in the payments that are in Totals",
      () async {
    final type = [
      for (final (day, account) in const [
        (6, '1000****5678'),
        (5, '1000****9911'),
        (4, '1000****5678'),
        (3, '1000****9911'),
      ])
        sms(
          'COOPayEBIRR',
          'Dear Abebe, your account $account was debited with ETB $day.50.',
          DateTime(2026, 11, day),
        ),
    ];
    await freshPhone(type);
    await _taught(9, _withNumber, type.first.body);
    final done = Completer<void>();
    await AccountRegistrationService().registerAccount(
      accountNumber: '1000****5678',
      accountHolderName: 'Abebe Kebede',
      bankId: listedBankId,
      onSyncComplete: done.complete,
    );
    await done.future;
    expect(await payments(), hasLength(4));
    expect(await _prefill(), ('1000****9911', 'Abebe'));

    await addAccount(listedBankId, '1000987659911');
    expect(await _prefill(), ('', 'Abebe'));
  });

  test('payments go by a greeting in English only, so only that name is worth '
      'a word', () async {
    Future<String?> greeted(int day, String greeting) async {
      await _taught(
        day,
        _withNumber,
        '$greeting account 1000****5678 was debited with ETB 10.00.',
      );
      return (await CustomPatternService.instance
              .accountPrefill(listedBankId))
          .greetedName;
    }

    expect(await greeted(3, 'Dear Abebe, your'), 'Abebe');
    expect(await greeted(4, 'ውድ አበበ፣'), isNull);
    expect(await greeted(5, 'Dear Customer, your'), isNull);
  });

  test('the hint in the form is the name greeted most often', () {
    final source = sourceOf([
      for (final body in [
        'Dear Hana, ETB 5.00 was debited.',
        // No comma: just the name, not the whole line.
        'Dear Abebe your Account 1*****1234 has been credited.',
        'Dear Customer, ETB 5.00 was debited.',
        'Dear ABEBE, ETB 5.00 was debited.',
      ])
        InboxSms(address: 'COOPayEBIRR', body: body),
    ]);
    expect(CustomPatternService.suggestHolderName(source), 'Abebe');
  });

  test('the name a message greets', () {
    const greeted = {
      'Dear Abebe, you have transferred ETB 5.00.': 'Abebe',
      'Dear ABEBE KEBEDE ALEMU , you have transferred ETB 5.': 'ABEBE KEBEDE ALEMU',
      'Dear KIDIST\nYou have transferred ETB 50.00.': 'KIDIST',
      'dear abebe kebede, you sent 5.00.': 'abebe kebede',
      // No comma: the capitals show how far the name goes.
      'Dear Abebe your Account 1*****1234 has been Credited': 'Abebe',
      'Dear ABEBE KEBEDE YOUR ACCOUNT WAS DEBITED': 'ABEBE KEBEDE',
      'dear abebe account 1000****5678 debited': 'abebe',
      'ውድ አበበ፣ ከሂሳብዎ 1000****4421 ብር 1,250.00 ተልኳል።': 'አበበ',
      'ውድ አበበ ከበደ፣ ከሂሳብዎ ብር 5.00 ተልኳል።': 'አበበ ከበደ',
      'ውድ አበበ ከሂሳብዎ 1000****4421 ብር 1,250.00 ተልኳል።': 'አበበ',
      'Dear Mr. Abebe Kebede, you sent ETB 5.00.': 'Abebe Kebede',
      'Dear Abebe ETB 500.00 has been credited by a customer.': 'Abebe',
      'Dear Customer, your account was debited.': null,
      'Dear Valued Customer your account was debited.': null,
      'Dear Esteemed Customer, your account was debited.': null,
      'Dear Sir/Madam, your account was debited.': null,
      'Dear Telebirr user, you have received ETB 5.00.': null,
      'Dear Dashen Bank customer your account was debited.': null,
      'Dear Awash Bank Customer, your account was debited.': null,
      'Dear Account Holder, your account was debited.': null,
      'ውድ ደንበኛ ከሂሳብዎ ብር 5.00 ተልኳል።': null,
      'ውድ ደንበኛችን፣ ከሂሳብዎ ብር 5.00 ተልኳል።': null,
      'ውድ አበበ፣ ደንበኛችን ስለሆኑ እናመሰግናለን።': 'አበበ',
      'Ref: EC1. Dear Abebe, you sent ETB 5.': null,
      'Your account was debited by Abebe.': null,
    };
    for (final MapEntry(key: body, value: name) in greeted.entries) {
      expect(CustomPatternService.greetedName(body), name, reason: body);
    }
  });
}
