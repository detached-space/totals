import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/utils/payment_correction.dart';

final _bank = Bank(
  id: 14,
  name: 'Coop',
  shortName: 'Coop',
  codes: const ['Coop'],
  image: '',
  maskPattern: 4,
  uniformMasking: true,
);

final _accounts = [
  for (final number in ['1000123455678', '1000777779911'])
    Account(
      accountNumber: number,
      bank: 14,
      balance: 0,
      accountHolderName: 'Abebe Kebede',
    ),
];

/// A payment out of 120.00 to Selam, as Totals saved it.
Transaction _saved({
  double amount = 120,
  String type = 'DEBIT',
  String? receiver = 'SELAM CAFE',
  String? creditor,
  String? balance = '1200.10',
  double fee = 0,
  double vat = 0,
  String? account = '5678',
  String? owner = '1000123455678',
  String? assigned = Transaction.automaticOwnerAssignment,
}) =>
    Transaction(
      amount: amount,
      reference: 'FT1',
      receiver: receiver,
      creditor: creditor,
      note: 'Lunch',
      time: '2026-11-03T09:00:00.000',
      currentBalance: balance,
      bankId: 14,
      type: type,
      accountNumber: account,
      ownerAccountNumber: owner,
      ownerAssignmentSource: assigned,
      categoryId: 3,
      serviceCharge: fee,
      vat: vat,
      sourceType: 'sms',
      sourceFingerprint: 'f',
    );

Transaction? _corrected(
  Transaction saved,
  Transaction now, {
  List<Transaction> before = const [],
  bool ownerIsGuess = false,
}) =>
    correctedPayment(
      saved: saved,
      now: now,
      ownerIsGuess: ownerIsGuess,
      before: before,
      bank: _bank,
      accounts: _accounts,
    );

void main() {
  test('the same thing written another way is no correction', () {
    expect(_corrected(_saved(), _saved()), isNull);
    expect(
      _corrected(
        _saved(balance: '1,200.10', receiver: 'Selam  Cafe'),
        _saved(account: '1000****5678'),
      ),
      isNull,
    );
  });

  test('amount, balance, fees and account are what the new answers read', () {
    final corrected = _corrected(
      _saved(amount: 1200.10, balance: '120.00'),
      _saved(fee: 5.25, vat: 0.75, account: '9911', owner: '1000777779911'),
    )!;
    expect(corrected.amount, 120);
    expect(corrected.currentBalance, '1200.10');
    expect(corrected.serviceCharge, 5.25);
    expect(corrected.vat, 0.75);
    expect(corrected.accountNumber, '9911');
    expect(corrected.ownerAccountNumber, '1000777779911');
    // It stays the same payment.
    expect(corrected.reference, 'FT1');
    expect(corrected.note, 'Lunch');
    expect(corrected.categoryId, 3);
    expect(corrected.time, '2026-11-03T09:00:00.000');
  });

  test('what older answers read wrongly goes when there is none', () {
    // The number of a street was tapped as a fee, and a shop as the name.
    final wrong = _saved(fee: 15, vat: 2, balance: '99', receiver: 'BRANCH');
    final now = _saved(receiver: null, balance: null, account: null);
    final corrected = _corrected(wrong, now, before: [wrong])!;
    expect(corrected.serviceCharge, 0);
    expect(corrected.vat, 0);
    expect(corrected.currentBalance, isNull);
    expect(corrected.receiver, isNull);
    expect(corrected.accountNumber, isNull);
  });

  test('what came from somewhere else stays when the new answers have none',
      () {
    // E.g. from the bank's second SMS about the same payment.
    final filled = _saved(fee: 5.75, vat: 0.86);
    final now = _saved(receiver: null, balance: null, account: null);
    final before = _saved(receiver: null, balance: null, account: null);
    expect(_corrected(filled, now, before: [before]), isNull);
  });

  test('a name the person typed stays, one that was read is replaced', () {
    final now = _saved(receiver: 'SELAM TESFAYE');
    final read = _saved(receiver: 'to SELAM');
    for (final name in ['to SELAM', 'toSELAM', null]) {
      expect(
        _corrected(_saved(receiver: name), now, before: [read])!.receiver,
        'SELAM TESFAYE',
        reason: 'a space can have got lost on arrival, no more',
      );
    }
    // "SELAM" was read, and the person made "Selam" of it.
    final short = _saved(receiver: 'SELAM');
    for (final name in ['My cousin', 'Selam']) {
      expect(
        _corrected(_saved(receiver: name), now, before: [short]),
        isNull,
        reason: name,
      );
      final none = _saved(receiver: null);
      expect(
        _corrected(_saved(receiver: name), none, before: [short]),
        isNull,
        reason: '$name, and there is no name by the new answers',
      );
    }
  });

  test('turning around takes the name along and the category off', () {
    final typed = _saved(
      type: 'CREDIT',
      creditor: 'My cousin',
      receiver: null,
    );
    final now = _saved(receiver: 'SELAM CAFE');
    final corrected = _corrected(typed, now)!;
    expect(corrected.type, 'DEBIT');
    expect(corrected.receiver, 'My cousin');
    expect(corrected.creditor, isNull);
    expect(corrected.categoryId, isNull);
    expect(corrected.selectedCategoryIds, isEmpty);
    expect(corrected.note, 'Lunch');

    final back = _corrected(
      _saved(),
      _saved(type: 'CREDIT', creditor: 'SELAM TESFAYE', receiver: null),
      before: [_saved()],
    )!;
    expect(back.creditor, 'SELAM TESFAYE');
    expect(back.receiver, isNull);
  });

  test('an account the person picked stays, and none is taken away', () {
    final now = _saved(owner: '1000777779911');
    expect(
      _corrected(_saved(assigned: Transaction.manualOwnerAssignment), now),
      isNull,
    );
    expect(_corrected(_saved(), _saved(owner: null)), isNull);
    // Not on an account in so many words, but shown under it already.
    expect(_corrected(_saved(owner: null), _saved()), isNull);
    final moved = _corrected(_saved(), now)!;
    expect(moved.ownerAccountNumber, '1000777779911');
    expect(
      moved.ownerAssignmentSource,
      Transaction.automaticOwnerAssignment,
    );

    // The bank's default account is where a payment goes when nothing tells.
    // That takes it off no account, but it is better than none at all.
    expect(_corrected(_saved(), now, ownerIsGuess: true), isNull);
    final nowhere = _saved(owner: null, account: null);
    final guess = _saved(owner: '1000777779911', account: null);
    expect(
      _corrected(nowhere, guess, ownerIsGuess: true)!.ownerAccountNumber,
      '1000777779911',
    );
  });
}
