import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/utils/account_identity.dart';

/// [saved] put right by new answers about its SMS, or null when they say
/// what is already there.
///
/// [now] is what the new answers read in the message, and [before] what
/// older ones read in it. The payment stays the same payment: its
/// transaction number, date, note and category aren't touched, and a name the
/// person typed stays. A value the new answers don't have only goes when it
/// came from older answers; anything else was filled in from elsewhere.
///
/// With [ownerIsGuess], the message doesn't tell whose account it is about.
Transaction? correctedPayment({
  required Transaction saved,
  required Transaction now,
  bool ownerIsGuess = false,
  required Iterable<Transaction> before,
  required Bank bank,
  required Iterable<Account> accounts,
}) {
  T? corrected<T extends Object>(
    T? savedValue,
    T? Function(Transaction) valueOf,
    bool Function(T, T) same,
  ) {
    final nowValue = valueOf(now);
    if (nowValue != null) {
      return savedValue != null && same(savedValue, nowValue)
          ? savedValue
          : nowValue;
    }
    if (savedValue == null) return null;
    final fromOlderAnswers = before.any((older) {
      final value = valueOf(older);
      return value != null && same(savedValue, value);
    });
    return fromOlderAnswers ? null : savedValue;
  }

  final turned = _isCredit(now) != _isCredit(saved);
  final amount =
      _sameMoney(saved.amount, now.amount) ? saved.amount : now.amount;
  final balance = corrected<String>(
    _text(saved.currentBalance),
    (transaction) => _text(transaction.currentBalance),
    (a, b) => a == b || _sameParsed(a, b),
  );
  // No fee and a fee of nothing are the same.
  final fee = corrected<double>(
    _fee(saved.serviceCharge),
    (transaction) => _fee(transaction.serviceCharge),
    _sameMoney,
  );
  final vat = corrected<double>(
    _fee(saved.vat),
    (transaction) => _fee(transaction.vat),
    _sameMoney,
  );
  final account = corrected<String>(
    _text(saved.accountNumber),
    (transaction) => _text(transaction.accountNumber),
    (a, b) => a == b || accountNumbersMatch(bank, a, b),
  );

  final savedName = paymentName(saved);
  final nowName = paymentName(now);
  // A name that no answers read, new or old, was typed by the person.
  final keepsName = savedName != null &&
      (_sameName(savedName, nowName) ||
          !before.any((older) => _isNameAsRead(savedName, paymentName(older))));
  final newName = keepsName ? savedName : nowName;

  final owner = _newOwner(saved, now, ownerIsGuess, bank, accounts);

  final changed = turned ||
      amount != saved.amount ||
      balance != _text(saved.currentBalance) ||
      fee != _fee(saved.serviceCharge) ||
      vat != _fee(saved.vat) ||
      account != _text(saved.accountNumber) ||
      newName != savedName ||
      owner != null;
  if (!changed) return null;

  // Money in names who sent it, money out who got it. When the payment
  // turns around, its name moves along and nothing stays behind.
  final credit = _isCredit(now);
  final nameChanged = turned || newName != savedName;
  return Transaction(
    amount: amount,
    reference: saved.reference,
    creditor: !nameChanged
        ? saved.creditor
        : credit
            ? newName
            : (turned ? null : saved.creditor),
    receiver: !nameChanged
        ? saved.receiver
        : credit
            ? (turned ? null : saved.receiver)
            : newName,
    note: saved.note,
    time: saved.time,
    status: saved.status,
    currentBalance: balance,
    bankId: saved.bankId,
    type: turned ? now.type : saved.type,
    transactionLink: saved.transactionLink,
    accountNumber: account,
    ownerAccountNumber: owner ?? saved.ownerAccountNumber,
    ownerAssignmentSource: owner == null
        ? saved.ownerAssignmentSource
        : Transaction.automaticOwnerAssignment,
    // A category is for money in or for money out, never for both.
    categoryId: turned ? null : saved.categoryId,
    categoryIds: turned ? null : saved.categoryIds,
    categorySplits: turned ? null : saved.categorySplits,
    profileId: saved.profileId,
    serviceCharge: fee ?? 0,
    vat: vat ?? 0,
    sourceType: saved.sourceType,
    sourceMessageId: saved.sourceMessageId,
    sourceFingerprint: saved.sourceFingerprint,
    sourceSubscriptionId: saved.sourceSubscriptionId,
  );
}

/// Who a payment went to or came from.
String? paymentName(Transaction transaction) {
  final sender = _text(transaction.creditor);
  final receiver = _text(transaction.receiver);
  return _isCredit(transaction) ? sender ?? receiver : receiver ?? sender;
}

/// The account the new answers put the payment on, when it's another one
/// than it shows under now. An account the person picked stays, and answers
/// that can't tell, or only guess, don't take the payment off its account.
String? _newOwner(
  Transaction saved,
  Transaction now,
  bool isGuess,
  Bank bank,
  Iterable<Account> accounts,
) {
  final owner = _text(now.ownerAccountNumber);
  if (owner == null || saved.hasManualOwnerAssignment) return null;
  final shownUnder = resolveTransactionOwnership(
    transaction: saved,
    bank: bank,
    accounts: accounts,
  );
  if (shownUnder != null && isGuess) return null;
  return registeredAccountNumbersMatch(bank, shownUnder?.accountNumber, owner)
      ? null
      : owner;
}

bool _isCredit(Transaction transaction) =>
    transaction.type?.trim().toUpperCase() == 'CREDIT';

String? _text(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

double? _fee(double? value) =>
    value == null || value.abs() < 0.005 ? null : value;

bool _sameMoney(double a, double b) => (a - b).abs() < 0.005;

bool _sameParsed(String a, String b) {
  final left = double.tryParse(a.replaceAll(',', ''));
  final right = double.tryParse(b.replaceAll(',', ''));
  return left != null && right != null && _sameMoney(left, right);
}

bool _sameName(String a, String? b) {
  String key(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  return b != null && key(a) == key(b);
}

/// Whether [name] is what was [read] in the message. Reading keeps every
/// letter as it is, only a space can have got lost on arrival. So "Selam"
/// for "SELAM" is what the person made of it.
bool _isNameAsRead(String name, String? read) {
  String letters(String name) => name.replaceAll(RegExp(r'\s+'), '');
  return read != null && letters(name) == letters(read);
}
