import 'package:totals/constants/custom_patterns.dart';
import 'package:flutter/foundation.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/left_out_sms.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_source_sms.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/ignored_sms_kind_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/left_out_sms_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/account_history_choice.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/sync_enqueuer.dart';
import 'package:totals/services/data_sync/sync_models.dart';
import 'package:totals/services/fallback_sms_parser.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/utils/sms_message_classifier.dart';
import 'package:totals/utils/sms_transaction_source.dart';

const int _telebirrBankId = 6;

/// Lets the app draw a frame now and then in a loop over many payments.
Future<void> pauseNowAndThen(int index) async {
  if (index % 50 == 49) await Future<void>.delayed(Duration.zero);
}

/// A payment read from an SMS, not saved yet.
class SmsPayment {
  SmsPayment({
    required this.sms,
    required this.reading,
    this.pattern,
    this.isWanted = true,
  })  : transaction = reading.payment,
        others = const <SmsPayment>[];

  /// The one [transaction] that all of [messages] are about.
  SmsPayment.of(List<SmsPayment> messages, this.transaction)
      : sms = messages.first.sms,
        reading = messages.first.reading,
        pattern = messages.first.pattern,
        isWanted = messages.any((message) => message.isWanted),
        others = messages.sublist(1);

  final InboxSms sms;

  /// What the message says by itself.
  final SmsReading reading;

  /// What gets saved: the payment of [reading], with what the [others] add.
  final Transaction transaction;

  /// The other SMS about the same payment.
  final List<SmsPayment> others;

  /// What read it. Null when the fallback parser did.
  final SmsPattern? pattern;

  /// Whether [SmsPaymentImporter.read] was asked for it. If not, it's there
  /// for what it says about a payment that is.
  final bool isWanted;

  /// Whether no message tells whose account it is about. The payment is on
  /// the bank's default account then, because it has to be somewhere.
  bool get ownerIsGuess =>
      transaction.ownerAccountNumber != null &&
      !reading.namesAccount &&
      !others.any((other) => other.reading.namesAccount);

  /// What older answers make of the same message, when
  /// [SmsPaymentImporter.read] was asked for them.
  List<Transaction> get olderReadings => reading.olderReadings;

  /// See [SmsTransactionSource.textKey].
  late final String? textKey = SmsTransactionSource.textKey(
    bankId: transaction.bankId ?? 0,
    body: sms.body,
  );
}

/// Turns a bank's SMS into payments and saves the ones Totals doesn't have:
/// the same way for the first import of a new account and for the old
/// payments a round on Teach a bank makes readable.
class SmsPaymentImporter {
  SmsPaymentImporter._({
    required this.bank,
    required this.profileId,
    required this.accounts,
    required this.patterns,
    required List<Bank> allBanks,
    required Map<String, DateTime> starts,
    required IgnoredSmsKinds notPayments,
    required Map<(String, String), CustomSmsPattern> taught,
  })  : _allBanks = allBanks,
        _starts = starts,
        _notPayments = notPayments,
        _taught = taught;

  final Bank bank;

  /// Whose payments these are. It stays this profile when the user switches to
  /// another one while the import is at work.
  final int? profileId;

  /// The bank's accounts.
  final List<Account> accounts;

  /// The bank's patterns, in the order they are tried.
  final List<SmsPattern> patterns;

  final List<Bank> _allBanks;

  /// From when on an account gets payments, for the accounts that were added
  /// without their old ones.
  final Map<String, DateTime> _starts;

  /// The kinds of messages the user said aren't payments.
  final IgnoredSmsKinds _notPayments;

  /// The bank's taught patterns by type and regex, for the message each one
  /// was taught from.
  final Map<(String, String), CustomSmsPattern> _taught;

  /// The messages [read] went over, by fingerprint and by text key, see
  /// [SmsTransactionSource].
  final Set<String> _seen = <String>{};

  final TransactionRepository _transactions = TransactionRepository();
  final LeftOutSmsRepository _leftOut = LeftOutSmsRepository();

  /// Below this many tries (messages times patterns) reading is quick enough
  /// to do in place.
  static const int _inlineTries = 1000;

  /// What's needed to import from [bankId], as it stands now, for the active
  /// profile or for [profileId]. Null when there's no such bank.
  static Future<SmsPaymentImporter?> forBank(
    int bankId, {
    int? profileId,
  }) async {
    final profile = profileId ?? await ProfileRepository().getActiveProfileId();
    final allBanks =
        await BankConfigService().getBanks(allowRemoteFetch: false);
    final index = allBanks.indexWhere((bank) => bank.id == bankId);
    if (index < 0) return null;

    final accounts = [
      for (final account
          in await AccountRepository().getAccounts(profileId: profile))
        if (account.bank == bankId) account,
    ];
    final starts = <String, DateTime>{};
    for (final account in accounts) {
      final start = await AccountHistoryChoice.startOf(
        bankId: bankId,
        accountNumber: account.accountNumber,
      );
      if (start != null) starts[account.accountNumber] = start;
    }
    final patterns =
        await SmsConfigService().getPatterns(allowRemoteFetch: false);
    return SmsPaymentImporter._(
      bank: allBanks[index],
      profileId: profile,
      accounts: accounts,
      patterns: [
        for (final pattern in patterns)
          if (pattern.bankId == bankId) pattern,
      ],
      allBanks: allBanks,
      starts: starts,
      notPayments: CustomPatternConstants.enabled
          ? IgnoredSmsKinds(await IgnoredSmsKindRepository().getAll())
          : IgnoredSmsKinds.none,
      taught: {
        if (CustomPatternConstants.enabled)
          for (final pattern
              in await CustomSmsPatternRepository().getPatterns(bankId: bankId))
            (pattern.type, pattern.regex): pattern,
      },
    );
  }

  /// The bank's messages on this phone, newest first.
  Future<List<InboxSms>> messages() =>
      SmsInbox.instance.ofBank(bank, allBanks: _allBanks);

  /// The SMS of saved payments that aren't on this phone any more: they were
  /// cleaned up, or it is a new phone. Totals kept their text, so the payments
  /// can still be put right. To ask for once [read] went over all [messages].
  Future<List<InboxSms>> messagesGone() async {
    final fingerprintOf = await _savedFingerprints();
    final texts =
        await TransactionSourceSmsRepository().getForTransactionReferences([
      for (final MapEntry(key: reference, value: fingerprint)
          in fingerprintOf.entries)
        if (!_seen.contains(fingerprint)) reference,
    ]);
    final gone = <InboxSms>[];
    for (final (index, text) in texts.indexed) {
      await pauseNowAndThen(index);
      final textKey =
          SmsTransactionSource.textKey(bankId: bank.id, body: text.body);
      // A long one that lost a space on arrival is here after all.
      if (_seen.contains(textKey)) continue;
      gone.add(
        InboxSms(
          address: text.senderAddress ?? bank.codes.firstOrNull ?? '',
          body: text.body,
          date: text.receivedAt,
          id: int.tryParse(text.messageId ?? ''),
        ),
      );
    }
    return gone;
  }

  /// The payments in [messages], in their order. A message that isn't one,
  /// or that nothing reads, is left out.
  ///
  /// For a payment that one of [taught] (from [patterns]) reads, it also
  /// tells what older answers make of the message: the patterns that now
  /// come after it, and the [older] ones, which aren't there any more. With
  /// [onlyTaught], only those payments are wanted, and everything from
  /// [newSenders], who Totals only knows since the last save. The others are
  /// in the list too, see [SmsPayment.isWanted].
  Future<List<SmsPayment>> read(
    List<InboxSms> messages, {
    Set<SmsPattern> taught = const <SmsPattern>{},
    List<SmsPattern> older = const <SmsPattern>[],
    bool onlyTaught = false,
    Set<String> newSenders = const <String>{},
  }) async {
    final wanted = [
      for (final sms in messages)
        if (!_isNoPayment(sms)) sms,
    ];
    final job = _ReadingJob(
      messages: wanted,
      bank: bank,
      accounts: accounts,
      profileId: profileId,
      patterns: patterns,
      taught: {
        for (var i = 0; i < patterns.length; i++)
          if (taught.contains(patterns[i])) i,
      },
      older: older,
      onlyTaught: onlyTaught,
      newSenders: newSenders,
    );
    // Off the main thread when it's a lot, so the app keeps moving.
    final (readings, seen) = wanted.length * patterns.length > _inlineTries
        ? await compute(_readMessages, job)
        : await _readMessages(job);
    _seen.addAll(seen);

    final payments = <SmsPayment>[];
    for (final reading in readings) {
      final sms = wanted[reading.message];
      final index = reading.pattern;
      final read = index == null ? await _fallback(job, sms) : reading.reading;
      if (read == null) continue;
      payments.add(
        SmsPayment(
          sms: sms,
          reading: read,
          pattern: index == null ? null : patterns[index],
          isWanted: reading.isWanted,
        ),
      );
    }
    return payments;
  }

  /// Messages that look like a payment but move no money.
  bool _isNoPayment(InboxSms sms) =>
      bank.id == _telebirrBankId &&
      (SmsMessageClassifier.isTelebirrAtmAuthorization(sms.body) ||
          SmsMessageClassifier.isTelebirrAirtimeReceipt(sms.body));

  Future<SmsReading?> _fallback(_ReadingJob job, InboxSms sms) async {
    if (!FallbackSmsParser.isEnabled) return null;
    final details = await FallbackSmsParser.extractTransactionDetails(
      messageBody: job.clean(sms),
      senderAddress: sms.address,
      messageDate: sms.date,
      bank: bank,
    );
    return details == null ? null : job.read(details, sms);
  }

  /// Whether the user stopped something since this began: answers were deleted,
  /// or messages put away. What they are about mustn't come in any more.
  Future<bool> isOutdated() async {
    if (!CustomPatternConstants.enabled) {
      return patterns.any(
          (p) => p.description.startsWith(CustomSmsPattern.descriptionPrefix));
    }
    final now = {
      for (final pattern
          in await CustomSmsPatternRepository().getPatterns(bankId: bank.id))
        (pattern.type, pattern.regex),
    };
    if (patterns.any(
      (pattern) =>
          pattern.description.startsWith(CustomSmsPattern.descriptionPrefix) &&
          !now.contains((pattern.type, pattern.regex)),
    )) {
      return true;
    }
    final putAway = {for (final kind in _notPayments.kinds) kind.id};
    return (await IgnoredSmsKindRepository().getAll())
        .any((kind) => !putAway.contains(kind.id));
  }

  /// Those of [payments] that may come in and show a transaction number, by
  /// that number. Two SMS about one payment can both show it.
  Map<String, List<SmsPayment>> _byNumber(List<SmsPayment> payments) {
    final byNumber = <String, List<SmsPayment>>{};
    for (final payment in payments) {
      if (payment.reading.hasNumber &&
          !_isPutAway(payment) &&
          _wantsPayment(payment)) {
        byNumber
            .putIfAbsent(payment.transaction.reference, () => [])
            .add(payment);
      }
    }
    return byNumber;
  }

  /// The payments of other banks with the number of one of [mine].
  List<Transaction> _elsewhere(
    Map<String, List<SmsPayment>> mine,
    SavedSmsPayments known,
  ) =>
      [
        for (final saved in known.all)
          if (saved.bankId != bank.id &&
              saved.sourceType == SmsTransactionSource.smsType &&
              mine.containsKey(saved.reference))
            saved,
      ];

  /// Whether [takeOver] may have something to do.
  bool hasOnesElsewhere(List<SmsPayment> payments, SavedSmsPayments known) =>
      _elsewhere(_byNumber(payments), known).isNotEmpty;

  /// Moves the ones of [payments] here that were saved while their sender was
  /// taught under another bank. A transaction number is there only once, so left
  /// where they are they would keep this bank's own out. Returns which came.
  ///
  /// They come as they are. What the other bank's answers got wrong in them, and
  /// whether one of them is about a payment that is here already, is for the
  /// caller to look at: [noted] gets them before they move.
  Future<Set<String>> takeOver(
    List<SmsPayment> payments,
    SavedSmsPayments known, {
    required Future<void> Function(Set<String> references) noted,
  }) async {
    final mine = _byNumber(payments);
    final elsewhere = _elsewhere(mine, known);
    if (elsewhere.isEmpty) return const <String>{};
    final texts = {
      for (final text in await TransactionSourceSmsRepository()
          .getForTransactionReferences([
        for (final saved in elsewhere) saved.reference,
      ]))
        text.transactionReference: text.body,
    };
    final moved = <Transaction, SmsPayment>{};
    for (final saved in elsewhere) {
      // A transfer between two of the user's banks can have one number at both:
      // it has to be the very same SMS.
      final text = texts[saved.reference];
      final payment = mine[saved.reference]!
          .where(
            (payment) => text == null
                ? _isFingerprintOf(payment.sms, saved)
                : SmsTransactionSource.isSameText(text, payment.sms.body),
          )
          .firstOrNull;
      if (payment != null) moved[saved] = payment;
    }
    if (moved.isEmpty) return const <String>{};
    final references = {for (final saved in moved.keys) saved.reference};
    await noted(references);

    final db = await DatabaseHelper.instance.database;
    final rows = <MapEntry<String, Map<String, dynamic>>>[];
    await db.transaction((txn) async {
      for (final MapEntry(key: saved, value: payment) in moved.entries) {
        final now = payment.transaction;
        await txn.update(
          'transactions',
          <String, Object?>{
            'bankId': bank.id,
            'sourceFingerprint': now.sourceFingerprint,
            'accountNumber': now.accountNumber,
            'ownerAccountNumber': now.ownerAccountNumber,
            'ownerAssignmentSource': now.ownerAssignmentSource,
          },
          where: 'reference = ?',
          whereArgs: <Object?>[saved.reference],
        );
        // What the other bank had joined to it is about that bank.
        await txn.delete(
          JoinedSmsRepository.table,
          where: 'transactionReference = ? AND bankId <> ?',
          whereArgs: <Object?>[saved.reference, bank.id],
        );
        for (final row in await txn.query(
          'transactions',
          where: 'reference = ?',
          whereArgs: <Object?>[saved.reference],
        )) {
          rows.add(
            MapEntry(saved.reference, {...row}..remove('sourceSubscriptionId')),
          );
        }
      }
    });
    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: rows,
    );
    for (final bankId in {for (final saved in moved.keys) saved.bankId}) {
      if (bankId == null) continue;
      await AccountOwnershipService.instance
          .refreshStoredBalances(bankId: bankId, before: moved.keys.toList());
    }
    return references;
  }

  /// Totals didn't always keep the text of an SMS. The fingerprint of a payment
  /// is made from the text too, and from the bank it was saved at.
  static bool _isFingerprintOf(InboxSms sms, Transaction saved) =>
      saved.bankId != null &&
      saved.sourceFingerprint ==
          SmsTransactionSource.fromParts(
            bankId: saved.bankId!,
            senderAddress: sms.address,
            body: sms.body,
          ).sourceFingerprint;

  /// Saves the [payments] that aren't in Totals yet, all in one step, and
  /// returns the ones that came in. Two SMS about one payment are one, also
  /// when it's in Totals already: [completed] counts the ones that got more
  /// from their second SMS, and [corrected] the ones where it now says
  /// something else than before.
  ///
  /// Left out are the payments the user deleted, one payment for each that
  /// was typed in by hand, those of an account that was added without its
  /// old ones, and messages the user said aren't payments.
  ///
  /// For [newAccounts] this is their first import. It brings in all that is
  /// theirs, also what the user deleted while it was on no account, or on the
  /// wrong one. And a payment that was typed in stands for its SMS only while
  /// the two can be the same, by the answers as they are now.
  ///
  /// [isDouble] is the bank's own guard against counting a payment twice. It's
  /// asked after the joining, which keeps what the second SMS says. What it
  /// stops stays out for good: it would come in once the user deletes the
  /// payment.
  Future<({List<SmsPayment> added, int completed, int corrected})> addMissing(
    List<SmsPayment> payments, {
    required SavedSmsPayments known,
    Set<String> newAccounts = const <String>{},
    bool Function(Transaction payment)? isDouble,
  }) async {
    final typed = {
      for (final transaction in known.all)
        if (transaction.bankId == bank.id &&
            isManuallyAddedTransaction(transaction))
          transaction.reference: transaction,
    };
    final messages = Map<SmsReading, SmsPayment>.identity();
    final ofSaved = <SmsReading>[];
    for (final (index, payment) in payments.indexed) {
      await pauseNowAndThen(index);
      if (known.from(payment).isNotEmpty) {
        ofSaved.add(payment.reading);
      } else if (!_isPutAway(payment)) {
        messages[payment.reading] = payment;
      }
    }

    // First which SMS are one payment, and only then whether it may come in.
    // Of two, one can be the one that says whose it is, and the other the one
    // that was left out.
    final joined = JoinedSmsRepository();
    final plan = await joined.plan(
      bank: bank,
      accounts: accounts,
      patterns: patterns,
      readings: messages.keys,
      onlyToJoin: ofSaved,
      savedPayments: known.all,
    );

    final outdated = <LeftOutSms>{};
    final staysOut = <SmsPayment, LeftOutSms>{};
    final missing = <SmsPayment>[];
    for (final (index, transaction) in plan.toSave.indexed) {
      await pauseNowAndThen(index);
      final payment = SmsPayment.of(
        [
          for (final reading in plan.messages[transaction.reference]!)
            if (messages[reading] case final message?) message,
        ],
        transaction,
      );
      if (!payment.isWanted || !_wantsPayment(payment)) continue;
      final reasons = {
        for (final message in [payment, ...payment.others])
          if (known.leftOut(message) case final reason?
              when reason.typedReference != null || !_wasAboutOther(message))
            reason,
      };
      final reason = reasons
          .where((reason) => _keepsOut(
              reason, payment, typed[reason.typedReference], newAccounts))
          .firstOrNull;
      if (reason != null) {
        staysOut[payment] = reason;
      } else {
        outdated.addAll(reasons);
        missing.add(payment);
      }
    }

    // A payment typed in by hand stands for one payment for good, not for
    // another one each time something is taught.
    for (final message in known.typedIn) {
      if (!outdated.contains(message)) typed.remove(message.typedReference);
    }
    staysOut.addAll(_typedInBefore(missing, typed.values));
    if (isDouble != null) {
      for (final payment in missing) {
        if (staysOut.containsKey(payment) || !isDouble(payment.transaction)) {
          continue;
        }
        staysOut[payment] = _leftOutSms(
          payment,
          accountNumber: payment.transaction.ownerAccountNumber,
        );
      }
    }
    // Written down before the payments are saved: closing the app in between
    // can't make a typed payment stand for a second one then. Each SMS about
    // it, for when only one of them is still on the phone.
    await _leftOut.deleteAll(outdated);
    await _leftOut.insertAll([
      for (final MapEntry(key: payment, value: reason) in staysOut.entries)
        for (final message in [payment, ...payment.others])
          if (switch (known.leftOut(message)) {
            final written? => outdated.contains(written),
            null => true,
          })
            _leftOutSms(
              message,
              accountNumber: reason.accountNumber,
              typedReference: reason.typedReference,
            ),
    ]);

    final toAdd = [
      for (final payment in missing)
        if (!staysOut.containsKey(payment)) payment,
    ];
    final notAdded = {
      for (final transaction in plan.toSave) transaction.reference,
    }..removeAll([for (final payment in toAdd) payment.transaction.reference]);
    await joined.apply(
      PairedSmsPlan(
        toUpdate: plan.toUpdate,
        toRemember: [
          for (final message in plan.toRemember)
            if (!notAdded.contains(message.transactionReference)) message,
        ],
      ),
    );
    final before = {
      for (final payment in known.all) payment.reference: payment,
    };
    var corrected = 0;
    for (final now in plan.toUpdate) {
      final was = before[now.reference];
      if (was != null && _saysSomethingElse(was, now)) corrected++;
    }
    final completed = plan.toUpdate.length - corrected;
    if (toAdd.isEmpty) {
      return (
        added: <SmsPayment>[],
        completed: completed,
        corrected: corrected,
      );
    }
    await _transactions.saveAllTransactions(
      [for (final payment in toAdd) payment.transaction],
      skipAutoCategorization: false,
    );

    // The database drops a number another profile already uses, so look at
    // what is really there.
    final fingerprintOf = await _savedFingerprints();
    final added = [
      for (final payment in toAdd)
        if (fingerprintOf.containsKey(payment.transaction.reference) &&
            fingerprintOf[payment.transaction.reference] ==
                payment.transaction.sourceFingerprint)
          payment,
    ];
    await TransactionSourceSmsRepository().upsertAll([
      for (final payment in added)
        TransactionSourceSms(
          transactionReference: payment.transaction.reference,
          body: payment.sms.body,
          senderAddress: payment.sms.address,
          receivedAt: payment.sms.date,
          messageId: payment.sms.id?.toString(),
        ),
    ]);
    return (added: added, completed: completed, corrected: corrected);
  }

  bool _keepsOut(LeftOutSms reason, SmsPayment payment, Transaction? typedIn,
      Set<String> newAccounts) {
    final owner = _ownerWhenSure(payment);
    return reason.typedReference == null
        ? reason.accountNumber == owner || !newAccounts.contains(owner)
        : typedIn != null && _canBeSame(typedIn, payment);
  }

  /// For the daily catch-up, which reads the last messages once more: whether
  /// the user deleted the payment of this one, or had typed it in. By the same
  /// rules as an import, only that no account is new here.
  static Future<bool> leftOutOnReplay(Bank bank, SmsPayment payment) async {
    final profile = await ProfileRepository().getActiveProfileId();
    final index = await SavedSmsPayments._exclusions(bank.id, profile);
    final known = SavedSmsPayments._(const [], _SmsIndex<Transaction>(), index);
    final reason = known.leftOut(payment);
    if (reason == null) return false;
    final ref = reason.typedReference;
    if (ref == null) return !_wasAboutOther(payment);
    final typed = await TransactionRepository().getTransactionByReference(ref);
    if (typed == null ||
        !isManuallyAddedTransaction(typed) ||
        typed.bankId != bank.id ||
        (profile != null && typed.profileId != profile)) {
      return false;
    }
    final importer = await forBank(bank.id, profileId: profile);
    return importer?._keepsOut(reason, payment, typed, const {}) ?? false;
  }

  /// Whether older answers made another payment of [message]: another amount,
  /// or the other direction. The user deleted that one, not this. Without this,
  /// who deletes what was read wrong and then gives the right answers gets
  /// nothing.
  static bool _wasAboutOther(SmsPayment message) =>
      message.olderReadings.isNotEmpty &&
      message.olderReadings.every(
        (older) =>
            older.type != message.transaction.type ||
            older.amountMinor != message.transaction.amountMinor,
      );

  /// Whether [now] says something else where [was] said something already.
  /// If not, the payment only got more.
  static bool _saysSomethingElse(Transaction was, Transaction now) {
    bool text(String? was, String? now) =>
        was != null && was.trim().isNotEmpty && was.trim() != now?.trim();
    bool money(double? was, double? now) =>
        was != null &&
        was.abs() >= 0.005 &&
        (now == null || (was - now).abs() >= 0.005);
    return was.type != now.type ||
        money(was.amount, now.amount) ||
        money(was.serviceCharge, now.serviceCharge) ||
        money(was.vat, now.vat) ||
        text(was.creditor, now.creditor) ||
        text(was.receiver, now.receiver) ||
        text(was.currentBalance, now.currentBalance) ||
        text(was.accountNumber, now.accountNumber) ||
        text(was.ownerAccountNumber, now.ownerAccountNumber);
  }

  /// Takes out which of the [changed] payments the user had typed in by hand:
  /// read wrong, or at another bank, nothing showed it. The typed one stands for
  /// the SMS from here on. Returns which went.
  ///
  /// It can already stand for the bank's other SMS about the payment, one of
  /// those that were [read]. If not, one of the same day and amount is it, but
  /// only for payments [aboutOtherMoney] than before. The others were next to it
  /// all the time.
  Future<Set<String>> leaveTypedOnes(
    List<SmsPayment> changed,
    SavedSmsPayments known, {
    required List<SmsPayment> read,
    required Set<String> aboutOtherMoney,
  }) async {
    if (changed.isEmpty) return const <String>{};
    final typed = {
      for (final transaction in known.all)
        if (transaction.bankId == bank.id &&
            isManuallyAddedTransaction(transaction))
          transaction.reference: transaction,
    };
    if (typed.isEmpty) return const <String>{};
    final savedFrom = _savedFrom(read, known);
    final mine = [
      for (final payment in changed)
        if (savedFrom.containsKey(payment)) payment,
    ];
    bool isAboutOtherMoney(SmsPayment payment) =>
        savedFrom[payment]!.any(aboutOtherMoney.contains);
    // Written down already, when the app was closed right after that. The bank
    // can send the same words again the next day, so it has to be this SMS.
    final going = {
      for (final payment in mine)
        if (known.leftOut(payment) case final message?
            when typed.containsKey(message.typedReference) &&
                message.receivedAt == payment.sms.date &&
                isAboutOtherMoney(payment))
          payment,
    };
    final standsFor = <String, int>{};
    for (final message in known.typedIn) {
      standsFor.update(message.typedReference!, (n) => n + 1,
          ifAbsent: () => 1);
    }
    final found = <SmsPayment, LeftOutSms>{};
    for (final other in read) {
      final message = known.leftOut(other);
      final transaction = typed[message?.typedReference];
      if (transaction == null ||
          standsFor[transaction.reference] != 1 ||
          savedFrom.containsKey(other)) {
        continue;
      }
      final second = mine
          .where(
            (payment) =>
                !going.contains(payment) &&
                !found.containsKey(payment) &&
                _canBeSame(transaction, payment) &&
                pairedSmsEvidence(other.reading, payment.reading, bank: bank) !=
                    null,
          )
          .firstOrNull;
      if (second == null) continue;
      found[second] = _leftOutSms(
        second,
        accountNumber: message!.accountNumber,
        typedReference: message.typedReference,
      );
    }
    for (final message in known.typedIn) {
      typed.remove(message.typedReference);
    }
    found.addAll(
      _typedInBefore(
        [
          for (final payment in mine)
            if (!going.contains(payment) &&
                !found.containsKey(payment) &&
                isAboutOtherMoney(payment))
              payment,
        ],
        typed.values,
      ),
    );
    going.addAll(found.keys);
    if (going.isEmpty) return const <String>{};
    final gone = {for (final payment in going) ...savedFrom[payment]!};
    await _leftOut.insertAll(found.values);
    await _transactions.deleteTransactionsByReferences(gone);
    return gone;
  }

  /// Which saved payments are from which of [payments], by reference. The bank
  /// can send the same words again the next day, so it goes by the time too: one
  /// is from the SMS closest to it. Payments that nothing was saved from are
  /// left out.
  static Map<SmsPayment, Set<String>> _savedFrom(
    List<SmsPayment> payments,
    SavedSmsPayments known,
  ) {
    final closest = <String, (SmsPayment, Duration)>{};
    for (final payment in payments) {
      for (final saved in known.from(payment)) {
        final at = DateTime.tryParse(saved.time ?? '');
        final away = at == null
            ? Duration.zero
            : payment.sms.date?.difference(at).abs() ?? Duration.zero;
        final other = closest[saved.reference];
        if (other == null || away < other.$2) {
          closest[saved.reference] = (payment, away);
        }
      }
    }
    final savedFrom = Map<SmsPayment, Set<String>>.identity();
    for (final MapEntry(key: reference, value: (payment, _))
        in closest.entries) {
      savedFrom.putIfAbsent(payment, () => {}).add(reference);
    }
    return savedFrom;
  }

  /// Takes back which of [added] came in twice, and returns how many. A new
  /// SMS is in the inbox while Totals is still reading it as it arrives, so an
  /// import that begins right then can save it as well.
  Future<int> takeBackDoubles(List<SmsPayment> added) async {
    if (added.isEmpty) return 0;
    final references = {
      for (final payment in added) payment.transaction.reference,
    };
    final others = <String, List<Transaction>>{};
    for (final transaction
        in await _transactions.getTransactions(profileId: profileId)) {
      final fingerprint = transaction.sourceFingerprint;
      if (transaction.bankId != bank.id ||
          fingerprint == null ||
          references.contains(transaction.reference)) {
        continue;
      }
      others.putIfAbsent(fingerprint, () => []).add(transaction);
    }
    final doubles = [
      for (final payment in added)
        if (others[payment.transaction.sourceFingerprint] case final sameWords?)
          if (!payment.reading.canRepeat ||
              closestInTime(payment.reading, sameWords) != null)
            payment.transaction.reference,
    ];
    await _transactions.deleteTransactionsByReferences(doubles);
    return doubles.length;
  }

  /// The payments from the bank's SMS that are in Totals now, just with the
  /// fingerprint of the SMS: there can be thousands.
  Future<Map<String, String?>> _savedFingerprints() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'transactions',
      columns: const ['reference', 'sourceFingerprint'],
      where: [
        'bankId = ?',
        'sourceType = ?',
        if (profileId != null) 'profileId = ?',
      ].join(' AND '),
      whereArgs: [
        bank.id,
        SmsTransactionSource.smsType,
        if (profileId != null) profileId,
      ],
    );
    return {
      for (final row in rows)
        row['reference'] as String: row['sourceFingerprint'] as String?,
    };
  }

  LeftOutSms _leftOutSms(
    SmsPayment payment, {
    required String? accountNumber,
    String? typedReference,
  }) =>
      LeftOutSms(
        profileId: profileId,
        bankId: bank.id,
        accountNumber: accountNumber,
        fingerprint: payment.transaction.sourceFingerprint,
        messageId: payment.transaction.sourceMessageId,
        textKey: payment.textKey,
        receivedAt: payment.sms.date,
        typedReference: typedReference,
      );

  /// Takes messages off Failed Parsings that are [read] by now, and the
  /// questions about them down. Left there, they could only be tried again and
  /// found to be in Totals already.
  Future<void> takeOffUnread(List<SmsPayment> read) async {
    if (read.isEmpty) return;
    final texts = {
      for (final payment in read)
        if (payment.textKey case final text?) text,
    };
    await NotificationService.instance.dismissReadQuestions(bank.id, texts);
    final repository = FailedParseRepository();
    final waiting = [
      for (final failed in await repository.getAll())
        if (failed.isMissingPattern &&
            failed.id != null &&
            senderAddressMatchesBank(
              bank,
              failed.address,
              allBanks: _allBanks,
            ))
          failed,
    ];
    for (final failed in waiting) {
      final text = SmsTransactionSource.textKey(
        bankId: bank.id,
        body: failed.body,
      );
      if (texts.contains(text)) await repository.deleteById(failed.id!);
    }
  }

  /// Whether the payment's account wants it. A payment that can't be put on
  /// an account comes in when any of the bank's accounts would take it.
  bool _wantsPayment(SmsPayment payment) {
    final at = payment.sms.date;
    final owner = payment.transaction.ownerAccountNumber;
    return accounts.any((account) {
      if (owner != null && account.accountNumber != owner) return false;
      final start = _starts[account.accountNumber];
      return start == null || (at != null && !at.isBefore(start));
    });
  }

  String? _ownerWhenSure(SmsPayment payment) =>
      payment.ownerIsGuess ? null : payment.transaction.ownerAccountNumber;

  /// Whether the user said messages like this one aren't payments.
  bool _isPutAway(SmsPayment payment) => _notPayments.keepsOut(
        taught: switch (payment.pattern) {
          final pattern? => _taught[(pattern.type, pattern.regex)],
          null => null,
        },
        address: payment.sms.address,
        body: payment.sms.body,
      );

  /// Which of [payments] the user had [typed] in by hand: for each typed one
  /// the SMS of the same day, direction and amount, the nearest in time. Not
  /// more than that one, since two equal messages are two payments.
  Map<SmsPayment, LeftOutSms> _typedInBefore(
    List<SmsPayment> payments,
    Iterable<Transaction> typed,
  ) {
    final found = <SmsPayment, LeftOutSms>{};
    for (final transaction in typed) {
      final at = DateTime.tryParse(transaction.time ?? '')?.toLocal();
      if (at == null) continue;
      SmsPayment? nearest;
      Duration? shortest;
      for (final payment in payments) {
        final date = payment.sms.date;
        if (date == null ||
            date.year != at.year ||
            date.month != at.month ||
            date.day != at.day ||
            found.containsKey(payment) ||
            !_canBeSame(transaction, payment)) {
          continue;
        }
        final away = date.difference(at).abs();
        if (shortest == null || away < shortest) {
          nearest = payment;
          shortest = away;
        }
      }
      if (nearest == null) continue;
      found[nearest] = _leftOutSms(
        nearest,
        accountNumber: _accountOf(transaction),
        typedReference: transaction.reference,
      );
    }
    return found;
  }

  /// Whether the payment that was [typed] in can be [payment]: the same money,
  /// and not on two accounts.
  bool _canBeSame(Transaction typed, SmsPayment payment) {
    final transaction = payment.transaction;
    if (typed.type != transaction.type ||
        (typed.amount - transaction.amount).abs() >= 0.005) {
      return false;
    }
    final account = _accountOf(typed);
    final owner = _ownerWhenSure(payment);
    return account == null || owner == null || account == owner;
  }

  String? _accountOf(Transaction payment) => resolveTransactionOwnership(
        transaction: payment,
        bank: bank,
        accounts: accounts,
      )?.accountNumber;
}

/// What Totals knows about a bank's SMS: the payments that came from them, and
/// the ones that mustn't come in. Found by the SMS, never by the transaction
/// number: that can be the very thing older answers got wrong.
class SavedSmsPayments {
  SavedSmsPayments._(this.all, this._saved, this._leftOut);

  /// Every payment in Totals, of other banks too.
  final List<Transaction> all;

  final _SmsIndex<Transaction> _saved;
  final _SmsIndex<LeftOutSms> _leftOut;

  late final Set<String> _references = {
    for (final transaction in all) transaction.reference,
  };

  /// What's in Totals now, ready to look up each of [payments].
  static Future<SavedSmsPayments> load(
    Bank bank,
    List<SmsPayment> payments, {
    required int? profileId,
  }) async {
    final all =
        await TransactionRepository().getTransactions(profileId: profileId);
    final fromSms = [
      for (final transaction in all)
        if (transaction.bankId == bank.id &&
            transaction.sourceType == SmsTransactionSource.smsType)
          transaction,
    ];
    final saved = _SmsIndex<Transaction>();
    for (final transaction in fromSms) {
      saved.add(
        transaction,
        fingerprint: transaction.sourceFingerprint,
        messageId: transaction.sourceMessageId,
        at: DateTime.tryParse(transaction.time ?? ''),
      );
    }
    if (payments.any((payment) => saved.find(payment).isEmpty)) {
      await _addTexts(saved, bank, fromSms, payments);
    }

    final leftOut = await _exclusions(bank.id, profileId);
    return SavedSmsPayments._(all, saved, leftOut);
  }

  static Future<_SmsIndex<LeftOutSms>> _exclusions(
      int bankId, int? profileId) async {
    final leftOut = _SmsIndex<LeftOutSms>();
    for (final message in await LeftOutSmsRepository()
        .getForBank(bankId, profileId: profileId)) {
      leftOut.add(
        message,
        fingerprint: message.fingerprint,
        messageId: message.messageId,
        textKey: message.textKey,
        at: message.receivedAt,
      );
    }
    return leftOut;
  }

  /// To the fingerprint, a long SMS that lost a space on arrival and its copy
  /// in the inbox are two messages. The text it was saved with tells they are
  /// one.
  static Future<void> _addTexts(
    _SmsIndex<Transaction> saved,
    Bank bank,
    List<Transaction> fromSms,
    List<SmsPayment> payments,
  ) async {
    final found = {
      for (final payment in payments) payment.transaction.sourceFingerprint,
    };
    final others = {
      for (final transaction in fromSms)
        if (!found.contains(transaction.sourceFingerprint))
          transaction.reference.trim(): transaction,
    };
    if (others.isEmpty) return;
    final sources = await TransactionSourceSmsRepository()
        .getForTransactionReferences(others.keys);
    for (final (index, source) in sources.indexed) {
      await pauseNowAndThen(index);
      final transaction = others[source.transactionReference];
      if (transaction == null) continue;
      saved.add(
        transaction,
        textKey: SmsTransactionSource.textKey(
          bankId: bank.id,
          body: source.body,
        ),
        at: source.receivedAt,
      );
    }
  }

  /// The payments saved from [payment]'s SMS: none when it isn't in Totals
  /// yet, and more than one only when something saved it twice.
  List<Transaction> from(SmsPayment payment) => _saved.find(payment);

  /// What says that [payment]'s SMS mustn't come in, or null. The same words
  /// weeks later are another payment, so the time has to fit too.
  LeftOutSms? leftOut(SmsPayment payment) {
    for (final message in _leftOut.find(payment)) {
      if (_isNear(message.receivedAt, payment.sms.date)) return message;
    }
    return null;
  }

  /// The messages that a payment typed in by hand stands for.
  Iterable<LeftOutSms> get typedIn =>
      _leftOut.values.where((message) => message.typedReference != null);

  bool hasReference(String reference) => _references.contains(reference);
}

/// How far apart one SMS can say it came in: live it carries the time it was
/// sent, in the inbox the time the phone got it, and the phone can have been
/// off in between.
const Duration _sameSmsWithin = Duration(days: 3);

bool _isNear(DateTime? a, DateTime? b) =>
    a == null || b == null || a.difference(b).abs() <= _sameSmsWithin;

/// Finds what is known about an SMS by the SMS itself.
class _SmsIndex<T> {
  final Set<T> values = <T>{};
  final Map<String, List<(T, DateTime?)>> _byFingerprint =
      <String, List<(T, DateTime?)>>{};

  /// Only for what kept nothing but the phone's number for the message.
  final Map<String, List<T>> _byMessageId = <String, List<T>>{};

  /// By [SmsPayment.textKey], with the time the message came in.
  final Map<String, List<(T, DateTime?)>> _byText =
      <String, List<(T, DateTime?)>>{};

  void add(
    T value, {
    String? fingerprint,
    String? messageId,
    String? textKey,
    DateTime? at,
  }) {
    values.add(value);
    final words = _text(fingerprint);
    final number = _text(messageId);
    if (words != null) {
      _byFingerprint.putIfAbsent(words, () => []).add((value, at));
    } else if (number != null) {
      _byMessageId.putIfAbsent(number, () => []).add(value);
    }
    if (textKey != null) {
      _byText.putIfAbsent(textKey, () => []).add((value, at));
    }
  }

  List<T> find(SmsPayment payment) {
    final transaction = payment.transaction;
    final sameWords = _byFingerprint[_text(transaction.sourceFingerprint)];
    if (sameWords != null) {
      // A plain message about the rent has the same words every month.
      return [
        for (final (value, receivedAt) in sameWords)
          if (!payment.reading.canRepeat ||
              _isNear(receivedAt, payment.sms.date))
            value,
      ];
    }
    final sameNumber = _byMessageId[_text(transaction.sourceMessageId)];
    if (sameNumber != null) {
      return [
        for (final value in sameNumber)
          if (value is! Transaction ||
              SmsTransactionSource.containsAmount(
                  payment.sms.body, value.amount))
            value,
      ];
    }
    if (_byText.isEmpty) return <T>[];

    final at = payment.sms.date;
    (T, Duration)? nearest;
    for (final (value, receivedAt)
        in _byText[payment.textKey] ?? <(T, DateTime?)>[]) {
      if (!_isNear(receivedAt, at)) continue;
      final away = at == null || receivedAt == null
          ? Duration.zero
          : receivedAt.difference(at).abs();
      if (nearest == null || away < nearest.$2) nearest = (value, away);
    }
    return [if (nearest != null) nearest.$1];
  }

  static String? _text(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}

/// What [_readMessages] needs, in a form that can go to another isolate.
class _ReadingJob {
  const _ReadingJob({
    required this.messages,
    required this.bank,
    required this.accounts,
    required this.profileId,
    required this.patterns,
    required this.taught,
    required this.older,
    required this.onlyTaught,
    required this.newSenders,
  });

  final List<InboxSms> messages;
  final Bank bank;
  final List<Account> accounts;
  final int? profileId;
  final List<SmsPattern> patterns;

  /// Places in [patterns].
  final Set<int> taught;
  final List<SmsPattern> older;
  final bool onlyTaught;
  final Set<String> newSenders;

  String clean(InboxSms sms) => SmsConfigService().cleanSmsText(sms.body);

  /// Whether a payment from [sms] is wanted whatever reads it.
  bool wantsAll(InboxSms sms) =>
      !onlyTaught || newSenders.contains(normalizeBankSenderToken(sms.address));

  SmsTransactionSource sourceOf(InboxSms sms) => SmsTransactionSource.fromParts(
        bankId: bank.id,
        messageId: sms.id,
        senderAddress: sms.address,
        body: sms.body,
        dateMillis: sms.dateMillis,
      );

  /// What a parser read in [sms], as a payment of the account it belongs to.
  SmsReading? read(Map<String, dynamic> details, InboxSms sms) {
    final source = sourceOf(sms);
    final reference = source.scopeReference(
      bankId: bank.id,
      reference: details['reference']?.toString(),
      transactionType: details['type']?.toString(),
    );
    if (reference == null || reference.trim().isEmpty) return null;

    final owner = resolveSmsOwnership(
      bank: bank,
      accounts: accounts,
      messageBody: clean(sms),
      parsedAccountNumber: details['accountNumber']?.toString(),
      sourceSubscriptionId: sms.subscriptionId,
    );
    final subscriptionId = sms.subscriptionId;
    return SmsReading.fromDetails(
      {
        ...details,
        ...source.toJson(),
        'reference': reference,
        if (sms.date case final date?) 'time': date.toIso8601String(),
        if (subscriptionId != null && subscriptionId >= 0)
          'sourceSubscriptionId': subscriptionId,
        if (owner != null) ...{
          'ownerAccountNumber': owner.accountNumber,
          'ownerAssignmentSource': Transaction.automaticOwnerAssignment,
        },
        if (profileId != null) 'profileId': profileId,
      },
      body: sms.body,
      bank: bank,
      accounts: accounts,
    );
  }
}

class _Reading {
  const _Reading(
    this.message, {
    this.pattern,
    this.reading,
    required this.isWanted,
  });

  /// Places in the job's messages and patterns. No pattern: nothing reads it.
  final int message;
  final int? pattern;
  final SmsReading? reading;
  final bool isWanted;
}

/// Tries the patterns on every message, the way [PatternParser] does: the
/// first one that reads it wins. Also returns what tells the messages apart,
/// for [SmsPaymentImporter.messagesGone].
Future<(List<_Reading>, Set<String>)> _readMessages(_ReadingJob job) async {
  List<(SmsPattern, RegExp)> compiled(List<SmsPattern> patterns) => [
        for (final pattern in patterns) (pattern, _compile(pattern.regex)),
      ];

  Future<SmsReading?> readWith(
    (SmsPattern, RegExp) tried,
    InboxSms sms,
    String body,
  ) async {
    final (pattern, regex) = tried;
    if (!regex.hasMatch(body)) return null;
    final details = await PatternParser.extractTransactionDetails(
      body,
      sms.address,
      sms.date,
      [pattern],
      banks: [job.bank],
    );
    return details == null ? null : job.read(details, sms);
  }

  final patterns = compiled(job.patterns);
  final gone = compiled(job.older);

  Future<_Reading?> readMessage(int m) async {
    final sms = job.messages[m];
    final body = job.clean(sms);
    int? winner;
    SmsReading? read;
    for (var p = 0; p < patterns.length; p++) {
      read = await readWith(patterns[p], sms, body);
      if (read == null) continue;
      winner = p;
      break;
    }

    final isTaught = winner != null && job.taught.contains(winner);
    final isWanted = isTaught || job.wantsAll(sms);
    if (read == null && !isWanted) return null;
    final older = <Transaction>[];
    if (isTaught) {
      final tried = [
        for (var p = winner + 1; p < patterns.length; p++)
          if (!job.taught.contains(p)) patterns[p],
        ...gone,
      ];
      for (final pattern in tried) {
        final other = await readWith(pattern, sms, body);
        if (other != null) older.add(other.payment);
      }
    }
    return _Reading(
      m,
      pattern: winner,
      reading: read?.withOlderReadings(older),
      isWanted: isWanted,
    );
  }

  final readings = <_Reading>[];
  final seen = <String>{};
  for (final (m, sms) in job.messages.indexed) {
    try {
      final fingerprint = job.sourceOf(sms).sourceFingerprint;
      final text =
          SmsTransactionSource.textKey(bankId: job.bank.id, body: sms.body);
      if (fingerprint != null) seen.add(fingerprint);
      if (text != null) seen.add(text);
      final reading = await readMessage(m);
      if (reading != null) readings.add(reading);
    } catch (_) {
      // One odd message doesn't hold back all the others.
    }
  }
  return (readings, seen);
}

/// A pattern that can't be compiled reads nothing, as in [PatternParser].
RegExp _compile(String regex) {
  try {
    return RegExp(regex, caseSensitive: false, multiLine: true, dotAll: true);
  } on FormatException {
    return RegExp(r'(?!)');
  }
}
