import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/joined_sms.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/utils/sms_transaction_source.dart';
import 'package:totals/utils/transaction_link_utils.dart';

// Some banks send two SMS about one payment: an alert with the balance and a
// notice with the name. This file says when two messages are one payment, and
// what the payment gets from the second one. It knows no database and no
// phone, so a message that arrives and the old ones in the inbox go by the
// same rule.
//
// Joining two real payments loses one of them without a word, while a payment
// that counts twice can be seen and deleted. So wherever two messages say
// something different, they stay two payments. And so do two that both leave
// out the balance: those are two notices, about a transfer and the airtime
// bought right after it.

/// Messages this far apart are never one payment.
const Duration pairedSmsWindow = Duration(minutes: 10);

/// Messages that agree on nothing but the amount have to be this close.
const Duration pairedSmsCloseWindow = Duration(minutes: 3);

/// How far apart two times of one SMS can be: when it arrived, and when the
/// phone wrote it down after it had been off.
const Duration _sameSmsWindow = Duration(days: 2);

/// Whether two times can be of the very same SMS.
bool isSameSmsTime(DateTime? left, DateTime? right) =>
    left == null ||
    right == null ||
    left.difference(right).abs() <= _sameSmsWindow;

/// The key of a message's letters, see [SmsTransactionSource.textKey]. Made
/// without the bank: one that the user added can get another number when a
/// backup is restored, and what was joined before has to be known then too.
String? smsTextKey(String? body) =>
    SmsTransactionSource.textKey(bankId: 0, body: body);

/// Whether a bank can send the words of a message again, about another payment:
/// they show neither its number nor the balance after it. Then they are only
/// the same SMS when the time fits too. [details] is what PatternParser found.
///
/// Only when it's surely about a payment, because somebody taught this type or
/// because it says who got the money. A reminder about a loan comes again and
/// again as well, and an old pattern can take it for a payment.
bool canSmsRepeat(Map<String, dynamic> details) {
  bool says(String detail) => _hasText(details[detail]?.toString());
  if (details[PatternParser.hasNumberDetail] == true ||
      says('currentBalance')) {
    return false;
  }
  final description = details['patternDescription']?.toString() ?? '';
  return description.startsWith(CustomSmsPattern.descriptionPrefix) ||
      (details[PatternParser.nameIsGuessDetail] != true &&
          (says('creditor') || says('receiver')));
}

/// What one SMS says by itself.
class SmsReading {
  SmsReading({
    required this.payment,
    required this.pattern,
    this.textKey,
    this.hasNumber = false,
    this.canRepeat = false,
    this.nameIsGuess = false,
    this.shownAccount,
    this.holderName,
    this.holderIsRegistered = true,
    this.greetsByName = true,
    this.namesAccount = false,
    this.olderReadings = const <Transaction>[],
  });

  /// From the [details] PatternParser found in [body], once the caller added
  /// the owner, the source and the date to them: everything
  /// [Transaction.fromJson] takes.
  factory SmsReading.fromDetails(
    Map<String, dynamic> details, {
    required String body,
    required Bank bank,
    required Iterable<Account> accounts,
  }) {
    final payment = Transaction.fromJson(details);
    final holder = accountHolderInSms(
      bank: bank,
      accounts: accounts,
      messageBody: body,
      parsedAccountNumber: payment.accountNumber,
    );
    return SmsReading(
      payment: payment,
      pattern: details[PatternParser.patternDetail]?.toString() ?? '',
      textKey: smsTextKey(body),
      hasNumber: details[PatternParser.hasNumberDetail] == true,
      canRepeat: canSmsRepeat(details),
      nameIsGuess: details[PatternParser.nameIsGuessDetail] == true,
      shownAccount: details[PatternParser.shownAccountDetail]?.toString(),
      holderName: holder?.name,
      holderIsRegistered: holder?.isRegistered ?? true,
      greetsByName: accountHolderInSms(
            bank: bank,
            accounts: const <Account>[],
            messageBody: body,
          ) !=
          null,
      namesAccount: resolveSmsOwnership(
            bank: bank,
            accounts: accounts,
            messageBody: body,
            parsedAccountNumber: payment.accountNumber,
            sourceSubscriptionId: payment.sourceSubscriptionId,
            allowDefault: false,
          ) !=
          null,
    );
  }

  /// The payment this SMS would be if it were the only one about it.
  final Transaction payment;

  /// Which pattern read it: the type of message.
  final String pattern;

  /// See [smsTextKey].
  final String? textKey;

  /// Whether [payment]'s reference stands in the message, or was made up from
  /// the date.
  final bool hasNumber;

  /// See [canSmsRepeat].
  final bool canRepeat;

  /// Whether the name is a guess, see [PatternParser.nameIsGuessDetail].
  final bool nameIsGuess;

  /// The account number as it stands in the message. [payment] only has the
  /// end of it, at a bank that hides the rest.
  final String? shownAccount;

  /// Whose account the message is about, by its greeting or account number.
  final String? holderName;

  /// Whether that person has an account here. If not, the name is spelled the
  /// way the bank does it.
  final bool holderIsRegistered;

  /// Whether the message itself has that name. If not, it's the one typed for
  /// the account whose number it shows, and people type "My salary" there.
  final bool greetsByName;

  /// Whether the message itself tells which account it is about. If not, the
  /// account of [payment] is just the bank's default one: a guess, that never
  /// takes a payment away from an account that has it.
  final bool namesAccount;

  /// What older answers on Teach a bank read in this message, when new ones
  /// took their place. A payment it was joined to can still show that.
  final List<Transaction> olderReadings;

  SmsReading withOlderReadings(List<Transaction> readings) => SmsReading(
        payment: payment,
        pattern: pattern,
        textKey: textKey,
        hasNumber: hasNumber,
        canRepeat: canRepeat,
        nameIsGuess: nameIsGuess,
        shownAccount: shownAccount,
        holderName: holderName,
        holderIsRegistered: holderIsRegistered,
        greetsByName: greetsByName,
        namesAccount: namesAccount,
        olderReadings: readings,
      );

  late final DateTime? time = DateTime.tryParse(payment.time ?? '');

  /// The transaction number the message shows.
  late final String? number = hasNumber ? _numberIn(payment) : null;

  double? get balance => _toNumber(payment.currentBalance);

  String? get account => shownAccount ?? payment.accountNumber;

  /// The name to compare with another message's. A guess can be any words of
  /// the message ("ETB 500.00"), so it only counts when it looks like a name.
  String? get name {
    final value = _counterparty(payment);
    if (value == null || !nameIsGuess) return value;
    return RegExp(r'^[^a-z\d][^\d]*$').hasMatch(value) ? value : null;
  }
}

/// A payment in Totals, with what its own SMS says.
class SavedSmsPayment {
  const SavedSmsPayment({
    required this.payment,
    required this.own,
    this.isJoined = false,
  });

  final Transaction payment;
  final SmsReading own;

  /// Whether a second SMS was joined to it already. A third one isn't.
  final bool isJoined;
}

/// What two messages about one payment have in common, from the weakest to the
/// strongest.
enum PairedSmsEvidence {
  /// Bank, direction and amount, within minutes.
  time,

  /// The account number too.
  account,

  /// The balance or the transaction number.
  exact,
}

/// Whether two messages are about one payment, and what says so. Null when
/// they are two payments.
PairedSmsEvidence? pairedSmsEvidence(
  SmsReading first,
  SmsReading second, {
  required Bank bank,
}) {
  final left = first.payment;
  final right = second.payment;
  if (left.bankId != right.bankId || !_sameMoney(left, right)) return null;

  // The same type of message twice is two payments.
  if (first.pattern.isEmpty ||
      second.pattern.isEmpty ||
      first.pattern == second.pattern) {
    return null;
  }

  if (first.time == null || second.time == null) return null;
  final apart = _apart(first, second);
  if (apart >= pairedSmsWindow) return null;

  final sameNumber = _agree(first.number, second.number, _sameNumber);
  final sameBalance = _agree(first.balance, second.balance, _sameBalance);
  if (sameNumber == false || sameBalance == false) return null;
  if (accountNumbersDiffer(bank, first.account, second.account)) return null;
  if (namesClearlyDiffer(first.name, second.name)) return null;
  // Two people can share the phone. The same number is one payment all the
  // same, and so is the same balance, unless nothing was left on either.
  final isProven =
      sameNumber == true || (sameBalance == true && first.balance != 0);
  if (!isProven && _areTwoPeople(first, second)) return null;

  if (sameNumber == true || sameBalance == true) return PairedSmsEvidence.exact;
  // One of them has to be the alert. The time alone says little: what comes in
  // while the phone is off reaches it all at once.
  if (first.balance == null && second.balance == null) return null;
  if (accountNumbersMatch(bank, first.account, second.account)) {
    return PairedSmsEvidence.account;
  }
  return apart < pairedSmsCloseWindow ? PairedSmsEvidence.time : null;
}

/// Whether two messages are about the accounts of two people. A bank spells a
/// name its own way ("Mohammed", "Mohamed"), so someone who isn't registered is
/// only someone else when no word of the two names agrees. And only when both
/// messages have a name: the one typed for an account can be any word.
bool _areTwoPeople(SmsReading first, SmsReading second) {
  if (first.holderIsRegistered && second.holderIsRegistered) {
    return namesClearlyDiffer(first.holderName, second.holderName);
  }
  if (!first.greetsByName || !second.greetsByName) return false;
  return _commonWords(first.holderName, second.holderName)?.shared == 0;
}

/// [pairedSmsEvidence] for a [payment] in Totals, whose [own] SMS is at hand.
PairedSmsEvidence? _evidenceForSaved(
  Transaction payment,
  SmsReading own,
  SmsReading second, {
  required Bank bank,
}) {
  // What was saved and what its SMS says now have to be one payment: it may
  // have been read with other answers.
  if (!_sameMoney(payment, own.payment)) return null;
  // The payment can show more than its own SMS does, from one that Totals no
  // longer knows about, say after a backup was restored.
  if (accountNumbersDiffer(bank, payment.accountNumber, second.account) ||
      _agree(_toNumber(payment.currentBalance), second.balance, _sameBalance) ==
          false ||
      _agree(_numberIn(payment), second.number, _sameNumber) == false) {
    return null;
  }
  return pairedSmsEvidence(own, second, bank: bank);
}

/// The [payments] that may get one of [readings] as their second SMS: same
/// bank, direction and amount, minutes apart. Their own messages tell the rest.
/// Left out are payments whose own message is surely among [readings].
List<Transaction> possiblePartners(
  Iterable<Transaction> payments,
  Iterable<SmsReading> readings,
) {
  String key(Transaction payment) => '${payment.bankId}|${_moneyKey(payment)}';
  final times = <String, List<DateTime>>{};
  final atHand = <String>{};
  for (final reading in readings) {
    final fingerprint = reading.payment.sourceFingerprint;
    if (fingerprint != null && !reading.canRepeat) atHand.add(fingerprint);
    final time = reading.time;
    if (time != null) {
      times.putIfAbsent(key(reading.payment), () => []).add(time);
    }
  }
  return payments.where((payment) {
    if (payment.sourceType != SmsTransactionSource.smsType ||
        atHand.contains(payment.sourceFingerprint)) {
      return false;
    }
    final nearby = times[key(payment)];
    if (nearby == null) return false;
    final time = DateTime.tryParse(payment.time ?? '');
    return time != null &&
        nearby.any(
          (other) => other.difference(time).abs() < pairedSmsWindow,
        );
  }).toList(growable: false);
}

/// The payment that [second] is another SMS about, or null when it is a
/// payment of its own.
///
/// Messages have to be read oldest first. When several payments fit equally
/// well, it's the oldest one that is near, because its time is up first: with
/// two payments of the same amount a minute apart, each still gets its second
/// SMS, and nothing counts twice. The closest one would be wrong more often,
/// since a bank can take a minute to send the second SMS. What it costs: a
/// payment that never gets one takes the name of the next. Only a whole batch
/// can tell, see [planPairedSms].
SavedSmsPayment? findPairedPayment(
  SmsReading second,
  Iterable<SavedSmsPayment> payments, {
  required Bank bank,
}) {
  // One with the same transaction number is the same payment. If the two
  // don't go together, no other payment is the right one either.
  final candidates = payments.toList();
  final sameNumber = candidates
      .where((saved) =>
          second.number != null &&
          saved.payment.reference == second.payment.reference)
      .toList(growable: false);

  SavedSmsPayment? best;
  var bestEvidence = PairedSmsEvidence.time;
  DateTime? bestTurn;
  for (final saved in sameNumber.isEmpty ? candidates : sameNumber) {
    if (saved.isJoined) continue;
    final evidence =
        _evidenceForSaved(saved.payment, saved.own, second, bank: bank);
    if (evidence == null) continue;
    // The near ones in the order they came, then the others, closest first.
    final apart = _apart(saved.own, second);
    final turn = apart < pairedSmsCloseWindow
        ? saved.own.time!
        : second.time!.add(apart);
    if (bestTurn == null ||
        evidence.index > bestEvidence.index ||
        (evidence == bestEvidence && turn.isBefore(bestTurn))) {
      best = saved;
      bestEvidence = evidence;
      bestTurn = turn;
    }
  }
  return best;
}

/// [payment] with what only its [second] SMS says: the name from the one, the
/// balance from the other. Nothing that was there changes, with two
/// exceptions. A balance comes with the time of the SMS that shows it, so that
/// the balances of an account stay in the order the bank sent them. And what
/// older answers had read in the second SMS makes room for what it says now.
///
/// [own] is what the payment's own SMS says, when it's at hand.
Transaction withSecondSms(
  Transaction payment,
  SmsReading second, {
  required Bank bank,
  SmsReading? own,
}) {
  // Joined before, but by new answers it's about other money.
  if (!_sameMoney(payment, second.payment)) return payment;
  payment = _withoutOlderAnswers(payment, second, own);

  final other = second.payment;
  final lacksName = _counterparty(payment) == null;
  final lacksBalance = _toNumber(payment.currentBalance) == null;
  final takesBalance = lacksBalance && second.balance != null;

  var owner = payment.ownerAccountNumber;
  var ownerSource = payment.ownerAssignmentSource;
  if (!payment.hasManualOwnerAssignment && _hasText(other.ownerAccountNumber)) {
    // "Dear Abebe" can be about either of his accounts. When only the second
    // SMS shows an account number, that one knows.
    final onlySecondShowsAccount = bank.simBased != true &&
        _hasText(other.accountNumber) &&
        !_hasText(own?.payment.accountNumber ?? payment.accountNumber);
    final ownIsGuess = own != null && !own.namesAccount;
    if (!_hasText(owner) ||
        (second.namesAccount && (ownIsGuess || onlySecondShowsAccount))) {
      owner = other.ownerAccountNumber;
      ownerSource = Transaction.automaticOwnerAssignment;
    }
  }

  return payment.copyWith(
    creditor: lacksName ? other.creditor : null,
    receiver: lacksName ? other.receiver : null,
    currentBalance: takesBalance ? other.currentBalance : null,
    time: takesBalance ? other.time : null,
    serviceCharge:
        _hasValue(payment.serviceCharge) ? null : other.serviceCharge,
    vat: _hasValue(payment.vat) ? null : other.vat,
    accountNumber: _hasText(payment.accountNumber) ? null : other.accountNumber,
    ownerAccountNumber: owner,
    ownerAssignmentSource: ownerSource,
    transactionLink:
        _hasText(payment.transactionLink) ? null : other.transactionLink,
    sourceSubscriptionId:
        payment.sourceSubscriptionId ?? other.sourceSubscriptionId,
  );
}

/// [payment] without what older answers had read in its [second] SMS. What its
/// [own] SMS says too stays, and so does what the person changed.
Transaction _withoutOlderAnswers(
  Transaction payment,
  SmsReading second,
  SmsReading? own,
) {
  if (second.olderReadings.isEmpty) return payment;
  final older = [for (final reading in second.olderReadings) reading.toJson()];
  final ownValues = own?.payment.toJson() ?? const <String, dynamic>{};
  final values = payment.toJson();
  for (final field in const [
    'creditor',
    'receiver',
    'currentBalance',
    'serviceCharge',
    'vat',
    'accountNumber',
    'transactionLink',
  ]) {
    final value = values[field];
    if (value != ownValues[field] &&
        older.any((reading) => reading[field] == value)) {
      values[field] = null;
    }
  }
  return Transaction.fromJson(<String, dynamic>{
    ...values,
    'sourceSubscriptionId': payment.sourceSubscriptionId,
  });
}

/// The payment that [reading] is by itself, under a reference of its own.
///
/// Without a transaction number the reference is made from the date, and a bank
/// can send two messages in one second: one about a transfer and one about its
/// fee. The second isn't in Totals already just because of that. [savedAs]
/// gives the payment that has a reference.
Transaction paymentOfItsOwn(
  SmsReading reading,
  Transaction? Function(String reference) savedAs,
) {
  final payment = reading.payment;
  final prefix = '${payment.bankId}_';
  if (reading.hasNumber || !payment.reference.startsWith(prefix)) {
    return payment;
  }
  var reference = payment.reference;
  var at = DateTime.tryParse(reference.substring(prefix.length));
  while (at != null) {
    final other = savedAs(reference);
    if (other == null || _isSamePayment(other, payment)) break;
    at = at.add(const Duration(milliseconds: 1));
    reference = '$prefix${at.toIso8601String()}';
  }
  return payment.copyWith(reference: reference);
}

/// Whether two payments of the same moment are one. When both know their SMS,
/// that tells: three people can get the same amount in one second. An old
/// payment may not know it, and then the money has to do.
bool _isSamePayment(Transaction left, Transaction right) {
  final leftFingerprint = _text(left.sourceFingerprint);
  final rightFingerprint = _text(right.sourceFingerprint);
  if (leftFingerprint != null &&
      rightFingerprint != null &&
      leftFingerprint != rightFingerprint) {
    return false;
  }
  return _sameMoney(left, right) &&
      _agree(
            _toNumber(left.currentBalance),
            _toNumber(right.currentBalance),
            _sameBalance,
          ) !=
          false;
}

/// Whether a second SMS added nothing: [left] and [right] are one payment
/// before and after [withSecondSms].
bool sameSmsPayment(Transaction left, Transaction right) {
  return left.creditor == right.creditor &&
      left.receiver == right.receiver &&
      left.currentBalance == right.currentBalance &&
      left.time == right.time &&
      (left.serviceCharge ?? 0) == (right.serviceCharge ?? 0) &&
      (left.vat ?? 0) == (right.vat ?? 0) &&
      left.accountNumber == right.accountNumber &&
      left.ownerAccountNumber == right.ownerAccountNumber &&
      left.transactionLink == right.transactionLink &&
      left.sourceSubscriptionId == right.sourceSubscriptionId;
}

/// What to keep about [second] once it was joined to [payment].
JoinedSms joinedSmsFor(SmsReading second, Transaction payment) {
  return JoinedSms(
    bankId: payment.bankId ?? second.payment.bankId!,
    fingerprint: second.payment.sourceFingerprint ?? '',
    textKey: second.textKey ?? '',
    messageId: second.payment.sourceMessageId,
    receivedAt: second.time,
    transactionReference: payment.reference,
    paymentFingerprint: payment.sourceFingerprint,
    number: second.number == null ? null : second.payment.reference,
  );
}

/// Whether [payment] is the one that [joined] belongs to, also when it was
/// deleted and came back from the inbox.
bool belongsToJoinedSms(Transaction payment, JoinedSms joined) {
  final own = _text(payment.sourceFingerprint);
  if (payment.reference == joined.transactionReference) {
    // One made from the date can be another payment's, once the first is gone.
    return !SmsTransactionSource.isMadeFromDate(payment.reference) ||
        own == null ||
        joined.paymentFingerprint == null ||
        own == joined.paymentFingerprint ||
        // "Reparse accounts" can take the second SMS for the payment's own.
        own == joined.fingerprint;
  }
  // It can come back under another reference. The bank can also send the same
  // words every month, so the time has to fit.
  return own != null &&
      own == joined.paymentFingerprint &&
      isSameSmsTime(DateTime.tryParse(payment.time ?? ''), joined.receivedAt);
}

/// What of [remembered] is about the message [reading]. The same words are the
/// same message, unless they can be sent again and the time doesn't fit. The
/// same letters with other spaces only are when the time fits too.
List<JoinedSms> rememberedAbout(
  SmsReading reading,
  Iterable<JoinedSms> remembered,
) {
  return remembered.where((joined) {
    final isNear = isSameSmsTime(reading.time, joined.receivedAt);
    return joined.fingerprint == reading.payment.sourceFingerprint
        ? isNear || !reading.canRepeat
        : isNear && joined.textKey == reading.textKey;
  }).toList(growable: false);
}

/// What bringing a batch of messages in comes down to, see [planPairedSms].
class PairedSmsPlan {
  PairedSmsPlan({
    this.toSave = const <Transaction>[],
    this.messages = const <String, List<SmsReading>>{},
    this.toUpdate = const <Transaction>[],
    this.toRemember = const <JoinedSms>[],
  });

  /// New payments, oldest first. A pair in the batch is one payment here.
  final List<Transaction> toSave;

  /// All SMS about each of [toSave], by the payment's reference, its own one
  /// first. Whether a payment is wanted at all is a question for all of them
  /// together: of the two, only one may say whose it is.
  final Map<String, List<SmsReading>> messages;

  /// The SMS that each of [toSave] came from, by the payment's reference: the
  /// one whose text is kept with it.
  late final Map<String, SmsReading> ownMessages = <String, SmsReading>{
    for (final MapEntry(key: reference, value: about) in messages.entries)
      reference: about.first,
  };

  /// Saved payments that got something from a message in the batch.
  final List<Transaction> toUpdate;

  /// Messages that were joined. Remember them before the payments are saved:
  /// if the app is closed in between, the next run puts it right.
  final List<JoinedSms> toRemember;
}

/// Decides what a batch of old messages brings: which are payments of their
/// own, which are the second SMS about a payment, and which are in Totals
/// already.
///
/// A batch knows more than a message that arrives: of all the ways to pair the
/// messages up, it takes the one that leaves the fewest alone, and then the one
/// where the two of each pair are closest together. So it doesn't matter in
/// which order they come, nor whether the payments of one type are saved
/// already.
///
/// [readings] are the messages to bring in. [onlyToJoin] are messages that must
/// not come in as a payment, but that can be the second SMS about one, also
/// about one of [readings]. A payment whose own SMS isn't at hand never gets a
/// second one, so the messages of [savedPayments] belong here too: in one of
/// the two lists, or in [savedReadings] by the payment's reference.
///
/// [savedTexts] are the messages Totals kept, by the same reference: they
/// recognize one that lost a space on arrival. [takenElsewhere] are references
/// that a payment of another bank or profile has: nothing can be saved under
/// those. [remembered] is what was joined before.
PairedSmsPlan planPairedSms({
  required Bank bank,
  required Iterable<SmsReading> readings,
  Iterable<SmsReading> onlyToJoin = const <SmsReading>[],
  required Iterable<Transaction> savedPayments,
  Map<String, SmsReading> savedReadings = const <String, SmsReading>{},
  Map<String, String> savedTexts = const <String, String>{},
  Set<String> takenElsewhere = const <String>{},
  Iterable<JoinedSms> remembered = const <JoinedSms>[],
}) {
  return _PairedSmsPlanner(bank, remembered, takenElsewhere).plan(
    readings: readings,
    onlyToJoin: onlyToJoin,
    savedPayments: savedPayments,
    savedReadings: savedReadings,
    savedTexts: savedTexts,
  );
}

class _PairedSmsPlanner {
  _PairedSmsPlanner(
    this.bank,
    Iterable<JoinedSms> remembered,
    this._takenElsewhere,
  ) {
    void index(String? key, JoinedSms joined) {
      if (_hasText(key)) _remembered.putIfAbsent(key!, () => []).add(joined);
    }

    for (final joined in remembered) {
      index(joined.fingerprint, joined);
      index(joined.textKey, joined);
      index(joined.transactionReference, joined);
      index(joined.paymentFingerprint, joined);
    }
  }

  final Bank bank;
  final Set<String> _takenElsewhere;

  /// What was joined before: by the message, and by the payment it went to.
  final Map<String, List<JoinedSms>> _remembered = {};

  final List<_BatchPayment> _payments = [];
  final Map<String, _BatchPayment> _byReference = {};
  final Map<String, List<_BatchPayment>> _bySms = {};

  /// By the transaction number, also when only the second SMS shows it.
  final Map<String, _BatchPayment> _byNumber = {};
  final List<JoinedSms> _toRemember = [];

  PairedSmsPlan plan({
    required Iterable<SmsReading> readings,
    required Iterable<SmsReading> onlyToJoin,
    required Iterable<Transaction> savedPayments,
    required Map<String, SmsReading> savedReadings,
    required Map<String, String> savedTexts,
  }) {
    final mayComeIn = Set<SmsReading>.identity()..addAll(readings);
    final others = _withoutDoubles(
      _addSaved(
        <SmsReading>[...mayComeIn, ...onlyToJoin],
        savedPayments,
        savedReadings,
        savedTexts,
      ),
    );

    final messages = <_BatchMessage>[
      for (final entry in _payments)
        if (entry.own != null && !entry.isJoined)
          _BatchMessage(entry.own!, saved: entry),
    ];
    final joinedBefore = <SmsReading>[];
    // With a number that a payment has already, a message is about that one.
    // Another SMS can still be the one that completes it, so these come after.
    final sameNumber = <SmsReading>[];
    final numbers = _byNumber.keys.toSet();
    for (final reading in others) {
      if (_rowsFor(reading).isNotEmpty) {
        joinedBefore.add(reading);
      } else if (reading.number != null &&
          !numbers.add(reading.payment.reference)) {
        sameNumber.add(reading);
      } else {
        messages.add(_BatchMessage(
          reading,
          mayComeIn: mayComeIn.contains(reading),
          hadSecond: _hadSecondSms(reading.payment),
        ));
      }
    }

    if (CustomPatternConstants.enabled) _pairUp(messages);
    for (final message in messages) {
      final partner = message.partner;
      if (message.saved != null || message.isDone) continue;
      if (partner == null) {
        if (message.mayComeIn) {
          _addNew(message.reading, isJoined: message.hadSecond);
        }
      } else if (partner.saved != null) {
        _join(partner.saved!, message.reading);
      } else {
        partner.isDone = true;
        _addPair(message, partner);
      }
    }
    for (final reading in sameNumber) {
      final entry = _byNumber[reading.payment.reference];
      if (entry == null) {
        if (mayComeIn.contains(reading)) _addNew(reading);
      } else if (CustomPatternConstants.enabled &&
          _evidenceFor(entry, reading) != null) {
        _join(entry, reading);
      } else {
        entry.messages.add(reading);
      }
    }

    // Last the messages that were joined before. They never become payments,
    // but theirs can have come back without what they said.
    if (CustomPatternConstants.enabled) joinedBefore.forEach(_joinAgain);

    return PairedSmsPlan(
      toSave: <Transaction>[
        for (final entry in _payments)
          if (entry.isNew) entry.payment,
      ]..sort(_oldestFirst),
      messages: <String, List<SmsReading>>{
        for (final entry in _payments)
          if (entry.isNew) entry.payment.reference: entry.messages,
      },
      toUpdate: <Transaction>[
        for (final entry in _payments)
          if (!entry.isNew && !sameSmsPayment(entry.before, entry.payment))
            entry.payment,
      ],
      toRemember: _toRemember,
    );
  }

  /// The same SMS counts once, and the oldest come first. Words that can be
  /// sent again are another message when the time doesn't fit.
  List<SmsReading> _withoutDoubles(Iterable<SmsReading> readings) {
    final seen = <String, List<SmsReading>>{};
    return readings.where((reading) {
      final key = reading.payment.sourceFingerprint ?? reading.textKey;
      if (key == null) return true;
      final same = seen.putIfAbsent(key, () => []);
      if (same.any((other) =>
          !reading.canRepeat || isSameSmsTime(reading.time, other.time))) {
        return false;
      }
      same.add(reading);
      return true;
    }).toList()
      ..sort((a, b) => _oldestFirst(a.payment, b.payment));
  }

  /// Takes the payments that are there, with what their own messages say, and
  /// returns the messages that belong to none of them.
  List<SmsReading> _addSaved(
    Iterable<SmsReading> readings,
    Iterable<Transaction> savedPayments,
    Map<String, SmsReading> savedReadings,
    Map<String, String> savedTexts,
  ) {
    final saved = savedPayments
        .where((payment) => payment.bankId == bank.id)
        .toList(growable: false);
    final byFingerprint = <String, List<Transaction>>{};
    final byTextOrId = <String, List<Transaction>>{};
    for (final payment in saved) {
      if (payment.sourceType != SmsTransactionSource.smsType) continue;
      final textKey = smsTextKey(savedTexts[payment.reference]);
      if (textKey != null) {
        byTextOrId.putIfAbsent(textKey, () => []).add(payment);
      }
      if (_hasText(payment.sourceFingerprint)) {
        byFingerprint
            .putIfAbsent(payment.sourceFingerprint!, () => [])
            .add(payment);
      } else if (_hasText(payment.sourceMessageId)) {
        // Another phone gives the same id to another SMS, so it only counts
        // when nothing better is known.
        byTextOrId
            .putIfAbsent('id ${payment.sourceMessageId}', () => [])
            .add(payment);
      }
    }

    // Totals didn't always write down which SMS a payment is from.
    final withoutSms = <String, List<Transaction>>{};
    for (final payment in saved) {
      if (_hasText(payment.sourceType) || isManuallyAddedTransaction(payment)) {
        continue;
      }
      withoutSms.putIfAbsent(_moneyKey(payment), () => []).add(payment);
    }

    final others = <SmsReading>[];
    final own = <String, SmsReading>{};
    for (final reading in readings) {
      final sameWords = byFingerprint[reading.payment.sourceFingerprint];
      final payment = closestInTime(reading, sameWords) ??
          // Less sure: the same letters weeks later are another payment.
          closestInTime(reading, <Transaction>[
            ...?byTextOrId[reading.textKey],
            ...?byTextOrId['id ${reading.payment.sourceMessageId}'],
          ]) ??
          withoutSms[_moneyKey(reading.payment)]
              ?.where((payment) =>
                  !own.containsKey(payment.reference) &&
                  _isFrom(reading, payment))
              .firstOrNull;
      if (payment != null) {
        own[payment.reference] = reading;
      } else if (sameWords == null || reading.canRepeat) {
        others.add(reading);
      }
    }
    for (final payment in saved) {
      final reference = payment.reference;
      _add(
        payment,
        own: own[reference] ?? savedReadings[reference],
        isNew: false,
        isJoined: _hadSecondSms(payment),
      );
    }
    return others;
  }

  _BatchPayment _add(
    Transaction payment, {
    required SmsReading? own,
    required bool isNew,
    required bool isJoined,
  }) {
    final entry = _BatchPayment(
      payment: payment,
      own: own,
      isJoined: isJoined,
      isNew: isNew,
    );
    _payments.add(entry);
    _byReference[payment.reference] = entry;
    if (_text(payment.sourceFingerprint) case final fingerprint?) {
      _bySms.putIfAbsent(fingerprint, () => []).add(entry);
    }
    _byNumber[payment.reference] = entry;
    for (final joined in _secondsOf(payment)) {
      if (joined.number != null) {
        _byNumber.putIfAbsent(joined.number!, () => entry);
      }
    }
    return entry;
  }

  /// The payment that [reading] is by itself, or null when it can't be saved.
  _BatchPayment? _addNew(SmsReading reading, {bool isJoined = false}) {
    final payment = paymentOfItsOwn(
      reading,
      (reference) => _byReference[reference]?.payment,
    );
    final reference = payment.reference;
    if (reference.trim().isEmpty ||
        _byNumber.containsKey(reference) ||
        _takenElsewhere.contains(reference)) {
      return null;
    }
    return _add(payment, own: reading, isNew: true, isJoined: isJoined);
  }

  /// Two new messages about one payment. The one with the transaction number
  /// becomes the payment, when it can have that number, and the other one is
  /// joined to it.
  void _addPair(_BatchMessage first, _BatchMessage second) {
    final onlySecondHasNumber =
        first.reading.number == null && second.reading.number != null;
    for (final own in onlySecondHasNumber ? [second, first] : [first, second]) {
      final entry = own.mayComeIn ? _addNew(own.reading) : null;
      if (entry == null) continue;
      _join(entry, own == first ? second.reading : first.reading);
      return;
    }
  }

  /// The messages that were joined to [payment] before.
  Iterable<JoinedSms> _secondsOf(Transaction payment) => <JoinedSms>{
        ...?_remembered[payment.reference],
        ...?_remembered[payment.sourceFingerprint],
      }.where((joined) => belongsToJoinedSms(payment, joined));

  /// Whether a payment has its second SMS already, also when it was deleted and
  /// comes back.
  bool _hadSecondSms(Transaction payment) => _secondsOf(payment).isNotEmpty;

  List<JoinedSms> _rowsFor(SmsReading reading) => rememberedAbout(
        reading,
        <JoinedSms>{
          ...?_remembered[reading.payment.sourceFingerprint],
          ...?_remembered[reading.textKey],
        },
      );

  PairedSmsEvidence? _evidenceFor(_BatchPayment entry, SmsReading second) =>
      entry.own == null || entry.isJoined
          ? null
          : _evidenceForSaved(entry.payment, entry.own!, second, bank: bank);

  /// Finds a partner for each of [messages], see [_bestPairs].
  void _pairUp(List<_BatchMessage> messages) {
    messages.sort((a, b) => _oldestFirst(a.reading.payment, b.reading.payment));
    final alike = <String, List<int>>{};
    for (final (index, message) in messages.indexed) {
      if (message.hadSecond || message.reading.time == null) continue;
      alike
          .putIfAbsent(_moneyKey(message.reading.payment), () => [])
          .add(index);
    }
    final worth = [for (final _ in messages) <int, double>{}];
    for (final group in alike.values) {
      for (var first = 0; first < group.length; first++) {
        for (final second in group.skip(first + 1)) {
          final left = messages[group[first]];
          final right = messages[second];
          final apart = _apart(left.reading, right.reading);
          if (apart >= pairedSmsWindow) break;
          final evidence = _evidenceBetween(left, right);
          if (evidence == null) continue;
          worth[group[first]][second] =
              worth[second][group[first]] = _worthOf(evidence, apart);
        }
      }
    }
    for (final (index, partner) in _bestPairs(worth).indexed) {
      messages[index].partner = partner == null ? null : messages[partner];
    }
  }

  PairedSmsEvidence? _evidenceBetween(_BatchMessage left, _BatchMessage right) {
    final (saved, other) = left.saved != null ? (left, right) : (right, left);
    if (saved.saved != null) {
      return other.saved != null
          ? null
          : _evidenceFor(saved.saved!, other.reading);
    }
    // One of the two has to become the payment.
    if (!left.mayComeIn && !right.mayComeIn) return null;
    return pairedSmsEvidence(left.reading, right.reading, bank: bank);
  }

  void _join(_BatchPayment entry, SmsReading second) {
    entry
      ..payment =
          withSecondSms(entry.payment, second, bank: bank, own: entry.own)
      ..isJoined = true
      ..messages.add(second);
    if (second.number != null) {
      _byNumber.putIfAbsent(second.payment.reference, () => entry);
    }
    _toRemember.add(joinedSmsFor(second, entry.payment));
  }

  void _joinAgain(SmsReading second) {
    final rows = _rowsFor(second);
    for (final joined in rows) {
      final entry = <_BatchPayment>[
        ...?_bySms[joined.paymentFingerprint],
        if (_byReference[joined.transactionReference] case final entry?) entry,
      ].where((entry) => belongsToJoinedSms(entry.payment, joined)).firstOrNull;
      if (entry == null) continue;
      entry
        ..payment =
            withSecondSms(entry.payment, second, bank: bank, own: entry.own)
        ..isJoined = true
        ..messages.add(second);
      final reference = entry.payment.reference;
      if (!rows.any((joined) => joined.transactionReference == reference)) {
        _toRemember.add(joinedSmsFor(second, entry.payment));
      }
      return;
    }
  }
}

class _BatchPayment {
  _BatchPayment({
    required this.payment,
    required this.own,
    required this.isJoined,
    required this.isNew,
  })  : before = payment,
        messages = <SmsReading>[if (own != null) own];

  final Transaction before;
  final bool isNew;
  Transaction payment;

  /// What the payment's own SMS says, when it's in the batch.
  final SmsReading? own;
  bool isJoined;

  /// See [PairedSmsPlan.messages].
  final List<SmsReading> messages;
}

/// A message that looks for the other one about its payment.
class _BatchMessage {
  _BatchMessage(
    this.reading, {
    this.saved,
    this.mayComeIn = false,
    this.hadSecond = false,
  });

  final SmsReading reading;

  /// The payment in Totals that this is the own message of.
  final _BatchPayment? saved;
  final bool mayComeIn;

  /// Whether it had its partner before the payment was deleted.
  final bool hadSecond;
  _BatchMessage? partner;
  bool isDone = false;
}

/// How good a pair is. What is proven comes first, then having a partner at
/// all, then the account number, and then being close together. The distance
/// counts squared: of two alerts and two notices, the first two belong together
/// and the last two, however close the ones in the middle are.
double _worthOf(PairedSmsEvidence evidence, Duration apart) {
  final seconds = apart.inMilliseconds / 1000;
  return switch (evidence) {
        PairedSmsEvidence.exact => 1e11,
        PairedSmsEvidence.account => 1e9 + 1e6,
        PairedSmsEvidence.time => 1e9,
      } -
      seconds * seconds;
}

/// The pairs that together are worth the most. [worth] tells for each message
/// which others it can be paired with, and how good that is. Returns the
/// partner of each, or null for one that stays alone.
///
/// The messages are added one at a time. A new one can take the partner of
/// another, which then looks for a new one itself, and so on, as long as all of
/// them together get better.
List<int?> _bestPairs(List<Map<int, double>> worth) {
  final partners = List<int?>.filled(worth.length, null);
  for (var added = 0; added < worth.length; added++) {
    final start = _Seeker(added, 0);
    final seekers = <int, _Seeker>{added: start};
    var best = start;
    int? bestPartner;
    var latest = <_Seeker>[start];
    for (var step = 0; step < _maxRearranged && latest.isNotEmpty; step++) {
      final next = <int, _Seeker>{};
      for (final seeker in latest) {
        for (final MapEntry(key: other, value: gain)
            in worth[seeker.message].entries) {
          if (other >= added || seeker.involves(other)) continue;
          final left = partners[other];
          final total =
              seeker.gain + gain - (left == null ? 0 : worth[other][left]!);
          if (left == null) {
            if (total <= best.gain + _aLittle) continue;
            best = _Seeker(seeker.message, total, seeker.lost, seeker.before);
            bestPartner = other;
            continue;
          }
          final known = seekers[left];
          if (known != null && total <= known.gain + _aLittle) continue;
          final lonely = _Seeker(left, total, other, seeker);
          seekers[left] = next[left] = lonely;
          if (total > best.gain + _aLittle) {
            best = lonely;
            bestPartner = null;
          }
        }
      }
      latest = next.values.toList();
    }

    partners[best.message] = bestPartner;
    if (bestPartner != null) partners[bestPartner] = best.message;
    for (_Seeker? seeker = best; seeker?.before != null;) {
      final before = seeker!.before!;
      partners[before.message] = seeker.lost;
      partners[seeker.lost!] = before.message;
      seeker = before;
    }
  }
  return partners;
}

/// Rearranging more messages than this for one new one never pays off.
const int _maxRearranged = 24;
const double _aLittle = 1e-3;

/// A message without a partner while others are rearranged for it.
class _Seeker {
  const _Seeker(this.message, this.gain, [this.lost, this.before]);

  final int message;

  /// How much better all of them are together by now.
  final double gain;

  /// The partner that [message] lost to the message of [before].
  final int? lost;
  final _Seeker? before;

  bool involves(int other) {
    for (_Seeker? seeker = this; seeker != null; seeker = seeker.before) {
      if (seeker.message == other || seeker.lost == other) return true;
    }
    return false;
  }
}

/// The one of [payments] that came from the SMS [reading], when they have the
/// same words: the closest in time, or null when none can be of the same time.
Transaction? closestInTime(
  SmsReading reading,
  Iterable<Transaction>? payments,
) {
  Transaction? closest;
  Duration? shortest;
  for (final payment in payments ?? const <Transaction>[]) {
    final time = DateTime.tryParse(payment.time ?? '');
    if (!isSameSmsTime(reading.time, time)) continue;
    final apart = time == null || reading.time == null
        ? _sameSmsWindow
        : reading.time!.difference(time).abs();
    if (shortest != null && apart >= shortest) continue;
    closest = payment;
    shortest = apart;
  }
  return closest;
}

/// Whether [payment], of which nobody wrote down the SMS, came from [reading]:
/// it has the same transaction number, or the same balance at the same time.
/// Saved as it arrived, it's a few seconds older than the copy in the inbox.
bool _isFrom(SmsReading reading, Transaction payment) {
  if (payment.reference == reading.payment.reference) return true;
  final sameNumber = _agree(_numberIn(payment), reading.number, _sameNumber);
  if (sameNumber != null) return sameNumber;
  final time = DateTime.tryParse(payment.time ?? '');
  return time != null &&
      reading.time != null &&
      reading.time!.difference(time).abs() < pairedSmsWindow &&
      _agree(
            _toNumber(payment.currentBalance),
            reading.balance,
            _sameBalance,
          ) ==
          true;
}

/// Of the same moment, in the order the phone got them.
int _oldestFirst(Transaction left, Transaction right) {
  final byTime = (left.time ?? '').compareTo(right.time ?? '');
  if (byTime != 0) return byTime;
  int number(Transaction payment) =>
      int.tryParse(payment.sourceMessageId ?? '') ?? 0;
  return number(left).compareTo(number(right));
}

/// Whether two names can't be one person or shop. Banks cut names short and
/// leave parts out, and the two messages can be in two alphabets, so only
/// names that share too little count.
bool namesClearlyDiffer(String? left, String? right) {
  final leftPhone = _phoneNumber(left);
  final rightPhone = _phoneNumber(right);
  if (leftPhone != null && rightPhone != null) return leftPhone != rightPhone;

  final common = _commonWords(left, right);
  return common != null && common.shared * 2 <= common.of;
}

/// How many words of the shorter name are in the longer one too, or null when
/// the two can't be compared.
({int shared, int of})? _commonWords(String? left, String? right) {
  final leftWords = _nameWords(left);
  final rightWords = _nameWords(right);
  if (leftWords.isEmpty || rightWords.isEmpty) return null;
  final latin = RegExp('[a-z]');
  if (leftWords.any(latin.hasMatch) != rightWords.any(latin.hasMatch)) {
    return null;
  }
  final (few, many) = leftWords.length <= rightWords.length
      ? (leftWords, rightWords)
      : (rightWords, leftWords);
  final shared = few
      .where((word) => many.any((other) => _sameNameWord(word, other)))
      .length;
  return (shared: shared, of: few.length);
}

Set<String> _nameWords(String? name) {
  if (name == null) return const <String>{};
  return name
      .toLowerCase()
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      // Initials, and the number of an account or a phone.
      .where((word) => word.length > 1 && !word.contains(RegExp(r'\d')))
      .toSet();
}

bool _sameNameWord(String left, String right) {
  if (left == right) return true;
  final (short, long) =
      left.length <= right.length ? (left, right) : (right, left);
  // Amharic writes "to" and "from" as the first letter of the name.
  if (!short.contains(RegExp('[a-z]'))) {
    return long.startsWith(short) || long.endsWith(short);
  }
  return short.length > 2 && long.startsWith(short);
}

String? _phoneNumber(String? name) {
  final digits = RegExp(r'\d{9,}').firstMatch(name ?? '')?.group(0);
  return digits?.substring(digits.length - 9);
}

/// Two numbers are one when they're equal, or when one goes on: a receipt link
/// can hold the transaction number with the end of the account behind it.
bool _sameNumber(String left, String right) {
  if (left == right) return true;
  final (short, long) =
      left.length <= right.length ? (left, right) : (right, left);
  return short.length >= 8 && long.startsWith(short);
}

/// The transaction number that [payment] is saved under, or null when its
/// reference isn't one.
String? _numberIn(Transaction payment) {
  final reference = payment.reference;
  if (SmsTransactionSource.isMadeFromDate(reference) ||
      TransactionLinkUtils.isAppId(reference)) {
    return null;
  }
  return _text(SmsTransactionSource.canonicalReference(
    bankId: payment.bankId,
    storedReference: reference,
  ));
}

bool _sameBalance(double left, double right) => (left - right).abs() < 0.005;

Duration _apart(SmsReading left, SmsReading right) =>
    left.time!.difference(right.time!).abs();

/// True or false when both messages say it, null when one of them doesn't.
bool? _agree<T>(T? left, T? right, bool Function(T, T) same) =>
    left == null || right == null ? null : same(left, right);

bool _sameMoney(Transaction left, Transaction right) =>
    left.amountMinor > 0 && _moneyKey(left) == _moneyKey(right);

String _moneyKey(Transaction payment) =>
    '${(payment.type ?? '').trim().toUpperCase()}|${payment.amountMinor}';

String? _counterparty(Transaction payment) {
  final isCredit = (payment.type ?? '').trim().toUpperCase() == 'CREDIT';
  final first = isCredit ? payment.creditor : payment.receiver;
  final second = isCredit ? payment.receiver : payment.creditor;
  if (_hasText(first)) return first!.trim();
  return _hasText(second) ? second!.trim() : null;
}

double? _toNumber(String? raw) {
  final value = raw?.trim().replaceAll(',', '');
  return value == null || value.isEmpty ? null : double.tryParse(value);
}

bool _hasText(String? value) => value != null && value.trim().isNotEmpty;

String? _text(String? value) => _hasText(value) ? value!.trim() : null;

bool _hasValue(double? value) => value != null && value.abs() > 0.0001;
