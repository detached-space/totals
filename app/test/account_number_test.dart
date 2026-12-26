import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/account_number.dart';

/// A bank the user named: Totals knows nothing about how it hides digits, and
/// not that it is a wallet either.
final Bank _named = Bank(
  id: 10000,
  name: 'Lakeside Wallet',
  shortName: 'Lakeside',
  codes: const <String>['LAKESIDE'],
  image: '',
  simBased: false,
);

final Bank _dashen = Bank(
  id: 4,
  name: 'Dashen Bank',
  shortName: 'Dashen',
  codes: const <String>['DashenBank'],
  image: '',
  maskPattern: 3,
  uniformMasking: true,
);

final Bank _telebirr = Bank(
  id: 6,
  name: 'Telebirr',
  shortName: 'Telebirr',
  codes: const <String>['127'],
  image: '',
  simBased: true,
);

Account _account(Bank bank, String number, {bool isDefault = false}) => Account(
      accountNumber: number,
      bank: bank.id,
      balance: 0,
      accountHolderName: 'Abebe Kebede',
      isDefault: isDefault,
    );

void main() {
  test('a number with hidden digits, or just the end of one, is not whole', () {
    for (final number in const [
      '5107******011',
      '0130xxxx5678',
      '0130XXXX5678',
      '1*7160006',
      '####5678',
      '1000••••5678',
      '1000x5678',
    ]) {
      expect(hasHiddenDigits(number), isTrue, reason: number);
      expect(isWholeAccountNumber(number), isFalse, reason: number);
    }
    for (final number in const ['5678', '011', '56 78', '', null, 'CASH']) {
      expect(hasHiddenDigits(number), isFalse, reason: number);
      expect(isWholeAccountNumber(number), isFalse, reason: number);
    }
    for (final number in const [
      '5107123456011',
      '1000 1234 55678',
      '0911223344',
      '+251911223344',
      '12345678',
    ]) {
      expect(hasHiddenDigits(number), isFalse, reason: number);
      expect(isWholeAccountNumber(number), isTrue, reason: number);
    }
  });

  test('a phone number is one account number however it is written, at every '
      'bank', () {
    const spellings = [
      '0911223344',
      '911223344',
      '251911223344',
      '+251911223344',
      '+251 91 122 3344',
      '00251911223344',
    ];
    for (final bank in [_named, _dashen, _telebirr]) {
      for (final spelling in spellings) {
        final reason = '${bank.shortName} $spelling';
        expect(canonicalAccountNumber(bank, spelling), '0911223344',
            reason: reason);
        expect(accountNumbersMatch(bank, spelling, '0911223344'), isTrue,
            reason: reason);
        expect(accountNumbersDiffer(bank, spelling, '0911223344'), isFalse,
            reason: reason);
        expect(isSameAccount(bank, spelling, '911223344'), isTrue,
            reason: reason);
      }
      // Safaricom's start with a 7.
      expect(isSameAccount(bank, '0711223344', '251711223344'), isTrue);
      expect(isSameAccount(bank, '0911223344', '251911223345'), isFalse);
      expect(accountNumbersDiffer(bank, '0911223344', '251911223345'), isTrue);
    }
    // Also with some of its digits hidden.
    expect(accountNumbersMatch(_named, '2519****3344', '0911223344'), isTrue);
    expect(accountNumbersMatch(_named, '2519****3345', '0911223344'), isFalse);
    // A bank account keeps its digits.
    expect(canonicalAccountNumber(_named, '1000123455678'), '1000123455678');
    expect(canonicalAccountNumber(_named, '2519112233445'), '2519112233445');
  });

  test('payments of a wallet the user named land on the number typed as 09…',
      () {
    final mine = _account(_named, '0911223344');
    final other = _account(_named, '0922334455', isDefault: true);
    for (final body in const [
      'Dear Customer, your account 251911223344 has been debited with ETB '
          '300.00. Balance: ETB 50.00.',
      'Dear Customer, your account +251911223344 has been debited with ETB '
          '300.00. Balance: ETB 50.00.',
      'Dear Customer, your account 2519****3344 has been debited with ETB '
          '300.00. Balance: ETB 50.00.',
    ]) {
      expect(
        resolveSmsOwnership(
          bank: _named,
          accounts: [mine, other],
          messageBody: body,
          parsedAccountNumber: '251911223344',
        ),
        same(mine),
        reason: body,
      );
    }
  });

  test('a message that shows only the last digits goes to the whole number, '
      'and the other way round', () {
    const lastFour = 'Dear Customer, your account 5678 has been debited with '
        'ETB 300.00. Balance: ETB 50.00.';
    const masked = 'Dear Customer, your account 1000****5678 has been debited '
        'with ETB 300.00. Balance: ETB 50.00.';
    for (final (number, body) in const [
      ('1000123455678', lastFour),
      ('1000****5678', lastFour),
      ('5678', masked),
      ('5678', lastFour),
    ]) {
      final mine = _account(_named, number);
      expect(
        resolveSmsOwnership(
          bank: _named,
          accounts: [mine, _account(_named, '1000987654321')],
          messageBody: body,
        ),
        same(mine),
        reason: '$number / $body',
      );
    }
    // Too few digits to go by.
    expect(accountNumbersMatch(_named, '78', '1000123455678'), isFalse);
    expect(accountNumbersMatch(_named, '****78', '5678'), isFalse);
  });

  test('which numbers are one account, for telling accounts apart', () {
    const same = [
      ('5107******011', '5107123456011'),
      ('5107******011', '5107******011'),
      ('5107******011', '5107*****4011'),
      ('5107******011', '5107011'),
      // A bank isn't exact about the number of stars.
      ('1000****5678', '1000123455678'),
      ('1*********5678', '1000123455678'),
      ('5678', '1000123455678'),
      ('5678', '1000****5678'),
      ('123455678', '1000123455678'),
      ('1000 1234 55678', '1000123455678'),
    ];
    const different = [
      ('5107******011', '5107123456012'),
      ('5107******011', '1000123456011'),
      // Two whole numbers, though the bank shows the same end for both.
      ('1000111115678', '1000222225678'),
      ('5678', '1000123455679'),
      ('1000****9911', '1000****5678'),
      ('******1', '1000123456781'),
      ('', ''),
    ];
    for (final bank in [_named, _dashen, _telebirr]) {
      for (final (left, right) in same) {
        final reason = '${bank.shortName} $left / $right';
        expect(isSameAccount(bank, left, right), isTrue, reason: reason);
        expect(isSameAccount(bank, right, left), isTrue, reason: reason);
      }
      for (final (left, right) in different) {
        final reason = '${bank.shortName} $left / $right';
        expect(isSameAccount(bank, left, right), isFalse, reason: reason);
        expect(isSameAccount(bank, right, left), isFalse, reason: reason);
      }
    }
  });

  test('what counts as the whole number of an account', () {
    bool completes(String number, String typed) =>
        completesAccountNumber(number: number, typed: typed);

    expect(completes('5107******011', '5107123456011'), isTrue);
    expect(completes('5107******011', '5107 1234 56 011'), isTrue);
    expect(completes('1000****5678', '1000123455678'), isTrue);
    // CBE shows more stars than the number has digits.
    expect(completes('1*********5678', '1000123455678'), isTrue);
    expect(completes('5678', '1000123455678'), isTrue);
    expect(completes('2519****3344', '0911223344'), isTrue);
    // It can show too little to find the account by, and still fit.
    expect(completes('1******2', '12345672'), isTrue);
    expect(completes('1******2', '1234567892'), isTrue);
    expect(completes('10**34**78', '1012345678'), isTrue);
    expect(completes('2519****3344', '+251911223344'), isTrue);

    // Only the digits that show, or the end of the number.
    expect(completes('5107******011', '5107011'), isFalse);
    expect(completes('1000****5678', '345678'), isFalse);
    expect(completes('1000****5678', '5678'), isFalse);
    expect(completes('5107******011', '5107*****4011'), isFalse);
    // Another account.
    expect(completes('5107******011', '5107123456012'), isFalse);
    expect(completes('5107******011', '1000123456011'), isFalse);
    expect(completes('10**34**78', '1012995678'), isFalse);
    expect(completes('6011', '5107123456012'), isFalse);
    // There is nothing left to complete.
    expect(completes('5107123456011', '5107123456011'), isFalse);
    expect(completes('0911223344', '251911223344'), isFalse);
    expect(completes('1000123455678', '123455678'), isFalse);
  });

  test("a payment written down under the account's old number stays with it",
      () {
    final account = _account(_dashen, '5107123456011');
    final second = _account(_dashen, '5107222222733');
    Account? ownerOf(String owner) => resolveTransactionOwnership(
          transaction: Transaction(
            amount: 100,
            reference: 'ref',
            bankId: _dashen.id,
            ownerAccountNumber: owner,
          ),
          bank: _dashen,
          accounts: [account, second],
        );
    expect(ownerOf('5107******011'), same(account));
    expect(ownerOf('733'), same(second));
    expect(ownerOf('5107123456011'), same(account));
    // It says nothing, or it is an account that isn't here.
    expect(ownerOf('5107********'), isNull);
    expect(ownerOf('5107999999999'), isNull);
  });
}
