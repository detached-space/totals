import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' hide Transaction;
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/shared_expense_repository.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/background_refresh_signal_service.dart';
import 'package:totals/services/bank_import_queue.dart';
import 'package:totals/services/data_sync/sync_enqueuer.dart';
import 'package:totals/services/data_sync/sync_models.dart';
import 'package:totals/services/older_answers.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_payment_importer.dart';
import 'package:totals/services/turned_categories.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/account_balance_resolver.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/payment_correction.dart';
import 'package:totals/utils/transaction_duplicate_detector.dart';

const int _dashenBankId = 4;

/// Brings a bank's old payments in line with what was just taught: adds the
/// ones the new answers made readable, and puts right the ones older answers
/// read wrong.
///
/// One pass over the bank's messages, not "Reparse accounts": that would
/// bring back payments the user deleted, put old balances on the accounts,
/// and add old ATM withdrawals to Cash.
class TaughtHistoryService {
  TaughtHistoryService._();

  static final TaughtHistoryService instance = TaughtHistoryService._();

  /// The bank's place in [AccountSyncStatusService] while this works on it.
  static const String _statusKey = 'taught_payments';

  late final SharedExpenseRepository _sharedExpenses =
      SharedExpenseRepository();

  /// To call after every save on Teach a bank, with what `savePattern`
  /// returned, when the bank has an account. Without one there's nothing to
  /// do: adding the account brings everything in.
  ///
  /// Waits for the bank's first import and for earlier saves, tells
  /// [PaymentsImportTracker], and has the app load its payments again. What
  /// can't be finished now (the app was closed, the phone refused) is done by
  /// the next save or import, so this never throws.
  Future<PaymentsImportResult> bringIn({
    required int bankId,
    required Iterable<CustomSmsPattern> saved,
    Iterable<CustomSmsPattern> replaced = const <CustomSmsPattern>[],
  }) {
    if (!CustomPatternConstants.enabled || saved.isEmpty) {
      return Future.value(const PaymentsImportResult());
    }
    return _tracked(bankId, () async {
      await OlderAnswers.keep(replaced);
      await UnfinishedImports.addTaught(bankId, saved: saved);
    });
  }

  /// Does what earlier imports couldn't finish, for one bank or for all.
  /// Quick when there's nothing left, and never throws.
  Future<void> finishUnfinished({int? bankId}) async {
    if (!await CustomPatternConstants.load()) return;
    final Set<int> banks;
    try {
      banks = {
        for (final entry in await UnfinishedImports.left(bankId: bankId))
          if (!entry.isUnderWay) entry.bankId,
      };
    } catch (error) {
      debugPrint('debug: Unfinished imports not read: ${error.runtimeType}');
      return;
    }
    for (final bankId in banks) {
      await _tracked(bankId, () async {});
    }
  }

  /// [finishUnfinished] as a part of an import of [bankId], which has the
  /// bank's turn already. What can't be done now stays on the list.
  Future<PaymentsImportResult> finishInTurn(int bankId, int? profileId) async {
    if (!await CustomPatternConstants.load()) {
      return const PaymentsImportResult();
    }
    try {
      return await _pass(bankId, profileId);
    } catch (error) {
      debugPrint('debug: Old payments wait: ${error.runtimeType}');
      return const PaymentsImportResult();
    }
  }

  Future<PaymentsImportResult> _tracked(
    int bankId,
    Future<void> Function() remember,
  ) async {
    final tracker = PaymentsImportTracker.instance..started(bankId);
    var result = const PaymentsImportResult();
    try {
      final profileId = await ProfileRepository().getActiveProfileId();
      await remember();
      result = await BankImportQueue.run(bankId, () => _run(bankId, profileId));
    } catch (error) {
      // Only what kind of error: its text can hold a payment.
      debugPrint('debug: Old payments wait for the next save: '
          '${error.runtimeType}');
    } finally {
      tracker.finished(bankId, result);
    }
    return result;
  }

  Future<PaymentsImportResult> _run(int bankId, int? profileId) async {
    final status = AccountSyncStatusService.instance
      ..setSyncStatus(
        _statusKey,
        bankId,
        BankImportQueue.addingPayments,
      );
    try {
      return await _pass(bankId, profileId);
    } finally {
      status.clearSyncStatus(_statusKey, bankId);
    }
  }

  /// For the profile it was asked for, also when the user has switched to
  /// another one since.
  Future<PaymentsImportResult> _pass(
    int bankId,
    int? profileId, {
    int triesLeft = 5,
  }) async {
    if (!CustomPatternConstants.enabled) return const PaymentsImportResult();
    // An earlier turn may have done this save's work along with its own.
    final jobs = [
      for (final job
          in await UnfinishedImports.left(bankId: bankId, profileId: profileId))
        if (!job.isUnderWay) job,
    ];
    if (jobs.isEmpty) return const PaymentsImportResult();
    final importer =
        await SmsPaymentImporter.forBank(bankId, profileId: profileId);
    if (importer == null || importer.accounts.isEmpty) {
      await UnfinishedImports.done(jobs);
      return const PaymentsImportResult();
    }

    final older = await OlderAnswers.of(bankId);
    final keys = [for (final job in jobs) ...?job.saved];
    final taught = {
      for (final pattern in importer.patterns)
        if (keys.any((key) => key.matches(pattern))) pattern,
    };
    final everything = jobs.any((job) => job.isAboutEverything);
    // A pattern that is neither there nor gone is just being saved: that save
    // asks for its payments itself. If it never got that far, a day is enough.
    final settled = [
      for (final job in jobs)
        if (job.isOld ||
            (job.saved ?? const <TaughtPatternKey>[]).every(
              (key) => taught.any(key.matches) || older.any(key.matches),
            ))
          job,
    ];
    if (taught.isEmpty && !everything) {
      await UnfinishedImports.done(settled);
      return const PaymentsImportResult();
    }

    final before = await OlderAnswers.asOf(bankId);
    final payments = await importer.read(
      await importer.messages(),
      taught: taught,
      older: before,
      onlyTaught: !everything,
      newSenders: {
        for (final job in jobs)
          if (job.newSender case final sender?) sender,
      },
    );
    // These payments are in Totals, and can only be put right.
    final offPhone = await importer.read(
      await importer.messagesGone(),
      taught: taught,
      older: before,
      onlyTaught: true,
    );

    // "Stop" can have come while the messages were read. Then once more, with
    // what is taught now.
    if (triesLeft > 0 && await importer.isOutdated()) {
      return _pass(bankId, profileId, triesLeft: triesLeft - 1);
    }

    final read = [...payments, ...offPhone];
    Future<SavedSmsPayments> look() => SavedSmsPayments.load(
          importer.bank,
          read,
          profileId: importer.profileId,
        );

    // The jobs go off the list last. Closing the app before that is no problem:
    // done once more, each step finds what is there already. Only that a payment
    // changed can't be seen on it, so that is written down first.
    final changed = {for (final job in jobs) ...job.changed};
    Future<void> note(Set<String> references) async {
      if (changed.containsAll(references)) return;
      changed.addAll(references);
      await UnfinishedImports.noteChanged(jobs.first, changed);
    }

    var known = await look();
    final moved = await importer.takeOver(payments, known, noted: note);
    if (moved.isNotEmpty) known = await look();
    final own = [
      for (final payment in read)
        if (taught.contains(payment.pattern) ||
            // They came from another bank, just now or before the app was
            // closed.
            known
                .from(payment)
                .any((saved) => changed.contains(saved.reference)))
          payment,
    ];
    final corrections = await _correct(importer, own, known, noted: note);
    if (corrections.fixed > 0) known = await look();

    // Read wrong, or saved at another bank, a payment hides that it's in Totals
    // already.
    final joined = <String>{};
    var typed = const <String>{};
    final moreToSee = {...changed, ...corrections.references};
    if (moreToSee.isNotEmpty || bankId == _dashenBankId) {
      final tied = await _tiedPayments(
        await DatabaseHelper.instance.database,
        await _sharedPayments(),
      );
      joined.addAll(await _joinDashenDoubles(importer, own, known, tied));
      if (joined.isNotEmpty) known = await look();
      // Type by type: when both SMS about a payment were wrong, the one that
      // comes first here goes, and the other one is there for it.
      for (final pattern in {for (final payment in own) payment.pattern}) {
        final went = await _joinChanged(
          importer,
          [
            for (final payment in own)
              if (payment.pattern == pattern) payment,
          ],
          known,
          changed: moreToSee,
          read: read,
          tied: tied,
        );
        if (went.isEmpty) continue;
        joined.addAll(went);
        known = await look();
      }
      typed = await importer.leaveTypedOnes(
        [
          for (final payment in own)
            if (known.from(payment) case final saved
                when saved.any((one) => moreToSee.contains(one.reference)) &&
                    saved.every((one) => _canGo(one, tied, known)))
              payment,
        ],
        known,
        read: read,
        aboutOtherMoney: changed,
      );
      if (typed.isNotEmpty) known = await look();
    }
    final (:added, :completed, :corrected) = await _add(
      importer,
      payments,
      known,
      newAccounts: {
        for (final job in jobs)
          if (job.accountNumber case final number?) number,
      },
    );
    final hasChanged = added.isNotEmpty || completed > 0 || corrected > 0;
    if (hasChanged) known = await look();
    final hasNewBalance = await _storeNewestBalances(importer, read, known);
    await importer.takeOffUnread([
      for (final payment in payments)
        if (payment.isWanted) payment,
    ]);
    final doubles = await importer.takeBackDoubles(added);
    await UnfinishedImports.done(settled);

    if (moved.isNotEmpty ||
        corrections.fixed > 0 ||
        joined.isNotEmpty ||
        typed.isNotEmpty ||
        hasChanged ||
        hasNewBalance) {
      BackgroundRefreshSignalService.notifyDataChanged();
    }
    return PaymentsImportResult(
      added: moved.difference({...joined, ...typed}).length +
          added.length -
          doubles,
      // What came from another bank told the one that was here more.
      completed: completed + moved.intersection(joined).length,
      fixed: corrections.references.difference(moved).length + corrected,
      leftAlone: corrections.leftAlone,
    );
  }

  // ── New payments ──────────────────────────────────────────────────────

  Future<({List<SmsPayment> added, int completed, int corrected})> _add(
    SmsPaymentImporter importer,
    List<SmsPayment> payments,
    SavedSmsPayments known, {
    required Set<String> newAccounts,
  }) {
    if (importer.bank.id != _dashenBankId) {
      return importer.addMissing(
        payments,
        known: known,
        newAccounts: newAccounts,
      );
    }

    // Dashen sends two messages for one payment. The guard new messages go
    // through holds here as well, but only for those of about the same time:
    // the same amount can leave the same balance every month.
    final byAmount = _byAmount(known.all);
    // One that came in live has the time it was sent. When the phone was off,
    // that can be long before the inbox got it, like these here.
    final cameAt = {
      for (final payment in payments)
        for (final saved in known.from(payment))
          saved.reference: payment.sms.date,
    };
    return importer.addMissing(
      payments,
      known: known,
      newAccounts: newAccounts,
      isDouble: (payment) {
        final sameAmount = byAmount.putIfAbsent(payment.amountMinor, () => []);
        final at = DateTime.tryParse(payment.time ?? '');
        final near = [
          for (final other in sameAmount)
            if (_timeBetween(other, at, cameAt: cameAt[other.reference])
                case final away? when away <= dashenDeduplicationWindow)
              other,
        ];
        if (_isDashenDouble(payment, near)) return true;
        sameAmount.add(payment);
        return false;
      },
    );
  }

  /// There can be thousands to look for a double among.
  Map<int, List<Transaction>> _byAmount(Iterable<Transaction> payments) {
    final byAmount = <int, List<Transaction>>{};
    for (final payment in payments) {
      byAmount.putIfAbsent(payment.amountMinor, () => []).add(payment);
    }
    return byAmount;
  }

  Duration? _timeBetween(
    Transaction payment,
    DateTime? at, {
    DateTime? cameAt,
  }) =>
      at == null
          ? null
          : (cameAt ?? DateTime.tryParse(payment.time ?? ''))
              ?.difference(at)
              .abs();

  bool _isDashenDouble(Transaction payment, List<Transaction> others) =>
      hasExactAmountAndBalanceDuplicate(
        bankId: _dashenBankId,
        type: payment.type ?? '',
        amount: payment.amount,
        currentBalance: payment.currentBalance,
        accountNumber: payment.accountNumber,
        existingTransactions: others,
      );

  /// While Dashen's second messages were read wrong, that guard couldn't see
  /// they are second ones, and their payments came in. Once put right, each of
  /// [payments] is there twice. The one from Dashen's own message stays, with
  /// all that hangs on it, and gets what only the other one tells. Returns which
  /// went.
  Future<Set<String>> _joinDashenDoubles(
    SmsPaymentImporter importer,
    List<SmsPayment> payments,
    SavedSmsPayments known,
    _TiedPayments tied,
  ) async {
    if (importer.bank.id != _dashenBankId) return const <String>{};
    final own = <String, (Transaction, SmsReading)>{
      for (final payment in payments)
        for (final saved in known.from(payment))
          saved.reference: (saved, payment.reading),
    };
    if (own.isEmpty) return const <String>{};
    final others = _byAmount(
      known.all.where((payment) => !own.containsKey(payment.reference)),
    );
    final doubles = <GivesWay>[];
    for (final (index, (payment, reading)) in own.values.indexed) {
      await pauseNowAndThen(index);
      final at = DateTime.tryParse(payment.time ?? '');
      final sameAmount = others[payment.amountMinor];
      if (at == null || sameAmount == null || !_canGo(payment, tied, known)) {
        continue;
      }
      // With the same amount and balance twice in a day, the closest one.
      Transaction? first;
      var nearest = dashenDeduplicationWindow;
      for (final other in sameAmount) {
        final away = _timeBetween(other, at);
        if (away == null ||
            away > nearest ||
            (away == nearest && first != null) ||
            !_isDashenDouble(payment, [other])) {
          continue;
        }
        first = other;
        nearest = away;
      }
      if (first == null) continue;
      sameAmount.remove(first);
      doubles.add(
        GivesWay(payment, to: first, completed: first, reading: reading),
      );
    }
    return JoinedSmsRepository().giveWay(doubles);
  }

  /// While one of two SMS about a payment was read wrong, or at another bank,
  /// nothing showed that they are about one, and both became payments. Those of
  /// [payments] that [changed] are looked at once more, by the rule that joins a
  /// new SMS. Returns which went.
  Future<Set<String>> _joinChanged(
    SmsPaymentImporter importer,
    List<SmsPayment> payments,
    SavedSmsPayments known, {
    required Set<String> changed,
    required List<SmsPayment> read,
    required _TiedPayments tied,
  }) async {
    if (changed.isEmpty) return const <String>{};
    final joinedSms = JoinedSmsRepository();
    final hasSecond = await joinedSms.joinedReferences([
      for (final payment in known.all)
        if (changed.contains(payment.reference)) payment,
    ]);
    final leaving = Map<SmsReading, Transaction>.identity();
    for (final payment in payments) {
      for (final saved in known.from(payment)) {
        if (changed.contains(saved.reference) &&
            !hasSecond.contains(saved.reference) &&
            _canGo(saved, tied, known)) {
          leaving[payment.reading] = saved;
        }
      }
    }
    if (leaving.isEmpty) return const <String>{};

    final references = {
      for (final payment in leaving.values) payment.reference,
    };
    final others = {
      for (final payment in known.all)
        if (!references.contains(payment.reference)) payment.reference: payment,
    };
    // What the others' own SMS say. Totals didn't always keep the text, nor
    // which SMS a payment is from. And one that came in live has the time it was
    // sent, not the one when the phone got it.
    bool isAnother(SmsPayment payment) {
      if (leaving.containsKey(payment.reading)) return false;
      final saved = known.from(payment);
      return saved.isEmpty
          ? known.leftOut(payment) == null
          : saved.any((one) => others.containsKey(one.reference));
    }

    final plan = await joinedSms.plan(
      bank: importer.bank,
      accounts: importer.accounts,
      patterns: importer.patterns,
      readings: const <SmsReading>[],
      onlyToJoin: [
        ...leaving.keys,
        for (final payment in read)
          if (isAnother(payment)) payment.reading,
      ],
      savedPayments: others.values,
    );
    final completed = {
      for (final payment in plan.toUpdate) payment.reference: payment,
    };
    final staysFor = {
      for (final second in plan.toRemember)
        (second.fingerprint, second.receivedAt): second.transactionReference,
    };
    final doubles = <GivesWay>[];
    for (final MapEntry(key: reading, value: payment) in leaving.entries) {
      // Its SMS can also be known as the second one about a payment here, from
      // before its sender went to another bank and came back.
      final stays = others[
          staysFor[(reading.payment.sourceFingerprint, reading.time)] ??
              await joinedSms.joinedTo(payment)];
      if (stays == null) continue;
      doubles.add(
        GivesWay(
          payment,
          to: stays,
          completed: completed[stays.reference] ?? stays,
          reading: reading,
        ),
      );
    }
    return joinedSms.giveWay(doubles);
  }

  /// Whether nothing else in the app counts on [payment].
  bool _canGo(
    Transaction payment,
    _TiedPayments tied,
    SavedSmsPayments known,
  ) =>
      !_isSplit(payment) &&
      !tied.links.contains(payment.reference.trim()) &&
      !tied.loans.contains(payment.reference.trim()) &&
      !known.hasReference(CashConstants.buildAtmReference(payment.reference));

  // ── Saved payments ────────────────────────────────────────────────────

  /// Puts the saved ones of [payments] right. [noted] gets those that are about
  /// other money then, before that is saved.
  Future<({int fixed, int leftAlone, Set<String> references})> _correct(
    SmsPaymentImporter importer,
    List<SmsPayment> payments,
    SavedSmsPayments known, {
    required Future<void> Function(Set<String> references) noted,
  }) async {
    final joined = await JoinedSmsRepository().joinedReferences([
      for (final payment in payments) ...known.from(payment),
    ]);
    final readings = <String, SmsPayment>{};
    final otherMoney = <String>{};
    for (final (index, payment) in payments.indexed) {
      await pauseNowAndThen(index);
      for (final saved in known.from(payment)) {
        final corrected = _corrected(importer, saved, payment, joined);
        if (corrected == null) continue;
        readings.putIfAbsent(saved.reference, () => payment);
        if (corrected.type != saved.type ||
            corrected.amountMinor != saved.amountMinor ||
            corrected.ownerAccountNumber != saved.ownerAccountNumber) {
          otherMoney.add(saved.reference);
        }
      }
    }
    if (readings.isEmpty) {
      return (fixed: 0, leftAlone: 0, references: const <String>{});
    }
    await noted(otherMoney);

    var leftAlone = 0;
    final changedRows = <String, Map<String, Object?>>{};
    final removedCash = <String>[];
    final shared = await _sharedPayments();
    final turnedBefore = await TurnedCategories.load();
    final turning = <Map<String, Object?>>[];
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      final tied = await _tiedPayments(txn, shared);
      // Read again here: the user can have changed one a moment ago.
      final rows = await _rows(txn, [
        for (final reference in readings.keys) ...[
          reference,
          CashConstants.buildAtmReference(reference),
        ],
      ]);
      final batch = txn.batch();
      // Just what changed, so nothing else about the payment is touched.
      void update(Map<String, Object?> row, Map<String, Object?> changes) {
        batch.update(
          'transactions',
          changes,
          where: 'reference = ?',
          whereArgs: [row['reference']],
        );
        changedRows[row['reference'] as String] = {...row, ...changes};
      }

      for (final (index, reference) in readings.keys.indexed) {
        await pauseNowAndThen(index);
        final row = rows[reference];
        if (row == null) continue;
        final saved = Transaction.fromJson(row);
        final corrected =
            _corrected(importer, saved, readings[reference]!, joined);
        if (corrected == null) continue;

        final cashReference = CashConstants.buildAtmReference(reference);
        final cash = rows[cashReference];
        if (_isSplit(saved) ||
            tied.isTied(saved, corrected) ||
            (cash != null &&
                (_isSplit(Transaction.fromJson(cash)) ||
                    tied.links.contains(cashReference)))) {
          leftAlone++;
          continue;
        }
        if (saved.type != corrected.type) turning.add(row);
        update(row, _changes(saved, corrected, turnedBefore[reference]));

        // Money taken from an ATM is in Cash too.
        if (cash == null) continue;
        if (corrected.type != 'DEBIT') {
          batch.delete(
            'transactions',
            where: 'reference = ?',
            whereArgs: [cashReference],
          );
          removedCash.add(cashReference);
        } else if (corrected.amount != saved.amount) {
          update(cash, _cashChanges(cash, corrected.amount - saved.amount));
        }
      }
      await TurnedCategories.keep(turning);
      await batch.commit(noResult: true);
    });

    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: [
        for (final entry in changedRows.entries)
          MapEntry(entry.key, {...entry.value}..remove('sourceSubscriptionId')),
      ],
    );
    for (final reference in removedCash) {
      await SyncEnqueuer.instance.onEntityWritten(
        entity: SyncEntity.transactions,
        entityRef: reference,
        op: SyncOp.delete,
        deleteSnapshot: {'reference': reference},
      );
    }
    final references = {...changedRows.keys.where(readings.containsKey)};
    return (
      fixed: references.length,
      leftAlone: leftAlone,
      references: references,
    );
  }

  /// Of two SMS about one payment the other one can have named the account,
  /// so [joined] payments keep theirs.
  Transaction? _corrected(
    SmsPaymentImporter importer,
    Transaction saved,
    SmsPayment payment,
    Set<String> joined,
  ) =>
      correctedPayment(
        saved: saved,
        now: payment.transaction,
        ownerIsGuess: payment.ownerIsGuess || joined.contains(saved.reference),
        before: payment.olderReadings,
        bank: importer.bank,
        accounts: importer.accounts,
      );

  /// A payment divided over categories. New answers can't divide it again,
  /// so the user has to.
  bool _isSplit(Transaction transaction) =>
      (transaction.categorySplits?.length ?? 0) > 1;

  Future<Map<String, Map<String, Object?>>> _rows(
    DatabaseExecutor txn,
    List<String> references,
  ) async {
    const step = 500;
    final rows = <String, Map<String, Object?>>{};
    for (var start = 0; start < references.length; start += step) {
      final some = references.skip(start).take(step).toList();
      for (final row in await txn.query(
        'transactions',
        where: 'reference IN (${List.filled(some.length, '?').join(', ')})',
        whereArgs: some,
      )) {
        rows[row['reference'] as String] = row;
      }
    }
    return rows;
  }

  /// [before] is the category it had when it last turned around.
  Map<String, Object?> _changes(
    Transaction saved,
    Transaction corrected,
    TurnedCategory? before,
  ) =>
      {
        'amount': corrected.amount,
        'type': corrected.type,
        'creditor': corrected.creditor,
        'receiver': corrected.receiver,
        'currentBalance': corrected.currentBalance,
        'serviceCharge': corrected.serviceCharge,
        'vat': corrected.vat,
        'accountNumber': corrected.accountNumber,
        'ownerAccountNumber': corrected.ownerAccountNumber,
        'ownerAssignmentSource': corrected.ownerAssignmentSource,
        if (saved.type != corrected.type) ...{
          'categoryId':
              before?.type == corrected.type ? before?.categoryId : null,
          'categoryIds':
              before?.type == corrected.type ? before?.categoryIds : null,
          'categorySplits': null,
        },
      };

  Map<String, Object?> _cashChanges(Map<String, Object?> cash, double more) {
    final balance = double.tryParse('${cash['currentBalance'] ?? ''}');
    return {
      'amount': ((cash['amount'] as num?)?.toDouble() ?? 0) + more,
      if (balance != null)
        'currentBalance': (balance + more).toStringAsFixed(2),
    };
  }

  /// The payments other things in the app count on as they are. [shared] are
  /// those in a shared expense: the friends in it keep the amount they saw.
  Future<_TiedPayments> _tiedPayments(
    DatabaseExecutor txn,
    Set<String> shared,
  ) async {
    Future<Set<String>> references(String table, List<String> columns) async {
      final rows = await txn.query(table, columns: columns);
      return {
        for (final row in rows)
          for (final column in columns)
            if (row[column] case final String reference) reference.trim(),
      };
    }

    return _TiedPayments(
      links: {
        ...shared,
        ...await references('reimbursement_allocations', const [
          'reimbursementTransactionReference',
          'expenseTransactionReference',
        ]),
        ...await references('loan_debt_repayments', const [
          'repaymentTransactionReference',
          'loanDebtTransactionReference',
        ]),
      },
      loans: await references(
        'loan_debt_entries',
        const ['transactionReference'],
      ),
    );
  }

  Future<Set<String>> _sharedPayments() async {
    try {
      return await _sharedExpenses.getAllLinkedTxRefs();
    } catch (error) {
      debugPrint('debug: Shared expenses not read: ${error.runtimeType}');
      return const <String>{};
    }
  }

  // ── Balances ──────────────────────────────────────────────────────────

  /// The balance kept with an account is the one of its newest payment, also
  /// when that payment came in or was put right just now. Returns whether one
  /// changed. [read] are the payments of this pass.
  Future<bool> _storeNewestBalances(
    SmsPaymentImporter importer,
    List<SmsPayment> read,
    SavedSmsPayments known,
  ) async {
    final repository = AccountRepository();
    final accounts = [
      for (final account
          in await repository.getAccounts(profileId: importer.profileId))
        if (account.bank == importer.bank.id) account,
    ];
    var hasChanged = false;
    for (final account in accounts) {
      double? newest;
      // Newest first.
      for (final (index, payment) in known.all.indexed) {
        await pauseNowAndThen(index);
        if (payment.bankId != importer.bank.id) continue;
        final shown = latestParsedBalanceAfter([payment]);
        if (shown == null ||
            !transactionBelongsToAccount(
              transaction: payment,
              account: account,
              bank: importer.bank,
              accounts: accounts,
            )) {
          continue;
        }
        newest = shown;
        break;
      }
      final balance = newest ??
          (_wasReadIn(account.balance, read, known) ? 0.0 : account.balance);
      if ((balance - account.balance).abs() < 0.005) continue;
      await repository.saveAccount(
        Account(
          accountNumber: account.accountNumber,
          bank: account.bank,
          balance: balance,
          accountHolderName: account.accountHolderName,
          settledBalance: account.settledBalance,
          pendingCredit: account.pendingCredit,
          profileId: account.profileId,
          smsSubscriptionId: account.smsSubscriptionId,
        ),
        onlyIfThere: true,
      );
      hasChanged = true;
    }
    return hasChanged;
  }

  /// Whether [balance], kept with an account that has no payment with a
  /// balance, once came from one of the payments just [read]. Then it isn't
  /// this account's any more: the payment went to another account, or what it
  /// showed is no balance after all.
  bool _wasReadIn(
    double balance,
    List<SmsPayment> read,
    SavedSmsPayments known,
  ) {
    bool shows(Transaction reading) {
      final shown = reading.currentBalance?.replaceAll(',', '').trim();
      final value = shown == null ? null : double.tryParse(shown);
      return value != null && (value - balance).abs() < 0.005;
    }

    return read.any(
      (payment) =>
          (shows(payment.transaction) || payment.olderReadings.any(shows)) &&
          known.from(payment).isNotEmpty,
    );
  }
}

class _TiedPayments {
  const _TiedPayments({required this.links, required this.loans});

  /// Paid back, paying something back, or shared, with an amount of its own.
  final Set<String> links;

  /// Lent or borrowed.
  final Set<String> loans;

  /// Whether [corrected] no longer fits what hangs on [saved]. A loan takes
  /// its amount from the payment, so only its direction matters.
  bool isTied(Transaction saved, Transaction corrected) =>
      links.contains(saved.reference.trim()) ||
      (loans.contains(saved.reference.trim()) && saved.type != corrected.type);
}
