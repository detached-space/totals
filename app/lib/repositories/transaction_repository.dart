import 'dart:convert';
import 'dart:math' as math;

import 'package:sqflite/sqflite.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/reimbursement_allocation.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction_source_sms.dart';
import 'package:totals/utils/account_balance_resolver.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/repositories/left_out_sms_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/auto_categorization_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/data_sync/sync_enqueuer.dart';
import 'package:totals/services/data_sync/sync_models.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/models/account.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/reimbursement_utils.dart';
import 'package:totals/utils/transaction_amounts.dart';

class TransactionOwnershipUpdate {
  final String reference;
  final String? ownerAccountNumber;
  final String? ownerAssignmentSource;
  final int? sourceSubscriptionId;
  final String? sourceMessageId;

  const TransactionOwnershipUpdate({
    required this.reference,
    required this.ownerAccountNumber,
    this.ownerAssignmentSource,
    this.sourceSubscriptionId,
    this.sourceMessageId,
  });
}

class TransactionRepository {
  final BankConfigService _bankConfigService = BankConfigService();
  final ProfileRepository _profileRepo = ProfileRepository();
  final AutoCategorizationService _autoCategorizationService =
      AutoCategorizationService.instance;

  Future<int?> _getActiveProfileId() async {
    return await _profileRepo.getActiveProfileId();
  }

  String? _encodeCategorySplits(Transaction transaction) {
    if (!transaction.hasCategorySplit) return null;
    return jsonEncode(
      transaction.categorySplits!.map((split) => split.toJson()).toList(),
    );
  }

  /// Of the active profile, unless [profileId] is another one.
  Future<List<Transaction>> getTransactions({int? profileId}) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = profileId ?? await _getActiveProfileId();

    final List<Map<String, dynamic>> maps = activeProfileId != null
        ? await db.query(
            'transactions',
            where: 'profileId = ?',
            whereArgs: [activeProfileId],
            orderBy: 'time DESC, id DESC',
          )
        : await db.query('transactions', orderBy: 'time DESC, id DESC');

    return maps.map<Transaction>(_transactionFromMap).toList();
  }

  /// Which SMS the payments at [bankId] came from, in any profile: see
  /// [SmsTransactionSource.sourceFingerprint].
  Future<Set<String>> smsFingerprintsAt(int bankId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'transactions',
      columns: const ['sourceFingerprint'],
      where: 'bankId = ? AND sourceFingerprint IS NOT NULL',
      whereArgs: [bankId],
    );
    return {for (final row in rows) row['sourceFingerprint'] as String};
  }

  /// The saved payments that a new message can have to do with: the one from
  /// this very SMS, the one with its transaction number, whenever they were,
  /// and those of the same money at about the same time, since it can be the
  /// second SMS about one of them. For an ATM withdrawal, [atm], also what is
  /// in the cash wallet.
  ///
  /// This runs for every SMS, so not over the whole history. At Dashen (4) the
  /// same amount with the same balance is a copy, however old it is.
  Future<List<Transaction>> smsCandidates(SmsReading reading,
      {required bool atm}) async {
    final db = await DatabaseHelper.instance.database;
    final profile = await _getActiveProfileId();
    final p = reading.payment;
    final time = reading.time?.toLocal();
    final rows = await db.query('transactions',
        where: '''
        ${profile == null ? '' : 'profileId = ? AND '}(
          reference = ? OR (sourceType = 'sms' AND sourceFingerprint = ?)
          OR (sourceType = 'sms' AND bankId = ? AND sourceMessageId = ?)
          OR (bankId = ? AND amount BETWEEN ? AND ? AND upper(trim(type)) = ?
              AND (bankId = 4 OR time IS NULL OR ? IS NULL OR time BETWEEN ? AND ?))
          ${atm ? 'OR bankId = ?' : ''}
          OR reference IN (SELECT transactionReference FROM joined_sms
            WHERE bankId = ? AND (fingerprint = ? OR textKey = ? OR number = ?))
          OR (sourceType = 'sms' AND sourceFingerprint IN (SELECT paymentFingerprint FROM joined_sms
            WHERE bankId = ? AND (fingerprint = ? OR textKey = ? OR number = ?)))
        )''',
        whereArgs: [
          if (profile != null) profile,
          p.reference, p.sourceFingerprint, p.bankId, p.sourceMessageId,
          p.bankId, p.amount - 0.01, p.amount + 0.01,
          p.type?.trim().toUpperCase(),
          // Two days for copies with lost spaces plus a day for UTC offsets.
          time?.toIso8601String(),
          time?.subtract(const Duration(days: 3)).toIso8601String(),
          time?.add(const Duration(days: 3)).toIso8601String(),
          if (atm) CashConstants.bankId,
          for (var i = 0; i < 2; i++) ...[
            p.bankId,
            p.sourceFingerprint,
            reading.textKey,
            p.reference
          ],
        ],
        orderBy: 'time DESC, id DESC');
    final candidates = rows.map(_transactionFromMap).toList();
    // Without a number the reference is made from the time, and two messages
    // can come in the same moment. Then the next free one is taken, so the
    // payments that hold those in between belong here too.
    if (!reading.hasNumber &&
        candidates.any((t) => t.reference == p.reference)) {
      final byReference = {for (final t in candidates) t.reference: t};
      while (true) {
        final next =
            paymentOfItsOwn(reading, (ref) => byReference[ref]).reference;
        if (byReference.containsKey(next)) break;
        final hit = await db.query('transactions',
            where: profile == null
                ? 'reference = ?'
                : 'reference = ? AND profileId = ?',
            whereArgs: [next, if (profile != null) profile],
            limit: 1);
        if (hit.isEmpty) break;
        final taken = _transactionFromMap(hit.single);
        byReference[next] = taken;
        candidates.add(taken);
      }
    }
    return candidates;
  }

  /// [payment], and those that can be its other half when the user moved money
  /// between two accounts of their own: the same amount within a day, and the
  /// cash that came out of the ATM.
  Future<List<Transaction>> notificationCandidates(Transaction payment) async {
    final db = await DatabaseHelper.instance.database;
    final profile = payment.profileId ?? await _getActiveProfileId();
    final time = DateTime.tryParse(payment.time ?? '')?.toLocal();
    final amount = payment.amount.abs();
    final rows = await db.query('transactions',
        where: '''
        ${profile == null ? '' : 'profileId = ? AND '}
        reference != ? AND (reference = ? OR
          (abs(amount) BETWEEN ? AND ? AND time BETWEEN ? AND ?))''',
        whereArgs: [
          if (profile != null) profile,
          payment.reference,
          CashConstants.buildAtmReference(payment.reference),
          amount - 0.02,
          amount + 0.02,
          time?.subtract(const Duration(days: 1)).toIso8601String(),
          time?.add(const Duration(days: 1)).toIso8601String(),
        ],
        orderBy: 'time DESC, id DESC');
    return [payment, ...rows.map(_transactionFromMap)];
  }

  Future<Transaction?> getTransactionByReference(String reference) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();

    List<Map<String, dynamic>> maps;
    if (activeProfileId != null) {
      maps = await db.query(
        'transactions',
        where: 'reference = ? AND profileId = ?',
        whereArgs: [reference, activeProfileId],
        limit: 1,
      );
      if (maps.isEmpty) {
        maps = await db.query(
          'transactions',
          where: 'reference = ?',
          whereArgs: [reference],
          limit: 1,
        );
      }
    } else {
      maps = await db.query(
        'transactions',
        where: 'reference = ?',
        whereArgs: [reference],
        limit: 1,
      );
    }

    if (maps.isEmpty) return null;
    return _transactionFromMap(maps.first);
  }

  Transaction _transactionFromMap(Map<String, dynamic> map) {
    return Transaction.fromJson({
      'amount': map['amount'],
      'reference': map['reference'],
      'creditor': map['creditor'],
      'receiver': map['receiver'],
      'note': map['note'],
      'time': map['time'],
      'status': map['status'],
      'currentBalance': map['currentBalance'],
      'serviceCharge': map['serviceCharge'],
      'vat': map['vat'],
      'bankId': map['bankId'],
      'type': map['type'],
      'transactionLink': map['transactionLink'],
      'accountNumber': map['accountNumber'],
      'ownerAccountNumber': map['ownerAccountNumber'],
      'ownerAssignmentSource': map['ownerAssignmentSource'],
      'categoryId': map['categoryId'],
      'categoryIds': map['categoryIds'],
      'categorySplits': map['categorySplits'],
      'profileId': map['profileId'],
      'sourceType': map['sourceType'],
      'sourceMessageId': map['sourceMessageId'],
      'sourceFingerprint': map['sourceFingerprint'],
      'sourceSubscriptionId': map['sourceSubscriptionId'],
    });
  }

  /// Saves [transaction]. A payment read from an SMS comes with that message,
  /// [sourceSms]: the two and the new balance of its account go in together, or
  /// none of them does.
  ///
  /// Null when such a payment is here already. The app and its background
  /// service can read one SMS at the same moment, and what was saved first
  /// stays, with all that hangs on it.
  Future<Transaction?> saveTransaction(
    Transaction transaction, {
    bool skipAutoCategorization = false,
    TransactionSourceSms? sourceSms,
    Account? balanceAccount,
    Bank? bank,
    List<Account> accounts = const [],
  }) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();

    // Use transaction's profileId if provided, otherwise use active profile
    final profileId = transaction.profileId ?? activeProfileId;

    // Apply auto-categorization if enabled and transaction has no category
    // Skip if explicitly requested (e.g., when user clears category)
    Transaction transactionToSave = transaction;
    if (!skipAutoCategorization && transaction.categoryId == null) {
      final selection =
          await _autoCategorizationService.getCategorySelectionForTransaction(
        type: transaction.type,
        receiver: transaction.receiver,
        creditor: transaction.creditor,
      );
      if (selection != null && !selection.isEmpty) {
        transactionToSave = transaction.copyWith(
          categoryId: selection.primaryCategoryId,
          categoryIds: selection.categoryIds,
        );
      }
    }

    // Parse and extract date components for faster queries
    int? year, month, day, week;
    if (transactionToSave.time != null) {
      try {
        final date = DateTime.parse(transactionToSave.time!);
        year = date.year;
        month = date.month;
        day = date.day;
        week = ((date.day - 1) ~/ 7) + 1;
      } catch (e) {
        // Handle parse error - date columns will remain null
      }
    }

    final dataToSave = {
      'amount': transactionToSave.amount,
      'reference': transactionToSave.reference,
      'creditor': transactionToSave.creditor,
      'receiver': transactionToSave.receiver,
      'note': transactionToSave.note,
      'time': transactionToSave.time,
      'status': transactionToSave.status,
      'currentBalance': transactionToSave.currentBalance,
      'serviceCharge': transactionToSave.serviceCharge,
      'vat': transactionToSave.vat,
      'bankId': transactionToSave.bankId,
      'type': transactionToSave.type,
      'transactionLink': transactionToSave.transactionLink,
      'accountNumber': transactionToSave.accountNumber,
      'ownerAccountNumber': transactionToSave.ownerAccountNumber,
      'ownerAssignmentSource': transactionToSave.ownerAssignmentSource,
      'categoryId': transactionToSave.categoryId,
      'categoryIds': transactionToSave.selectedCategoryIds.isEmpty
          ? null
          : jsonEncode(transactionToSave.selectedCategoryIds),
      'categorySplits': _encodeCategorySplits(transactionToSave),
      'sourceType': transactionToSave.sourceType,
      'sourceMessageId': transactionToSave.sourceMessageId,
      'sourceFingerprint': transactionToSave.sourceFingerprint,
      'sourceSubscriptionId': transactionToSave.sourceSubscriptionId,
      'year': year,
      'month': month,
      'day': day,
      'week': week,
    };

    // Add profileId to dataToSave
    dataToSave['profileId'] = profileId;

    if (sourceSms == null) {
      await db.insert('transactions', dataToSave,
          conflictAlgorithm: ConflictAlgorithm.replace);
    } else {
      double? balance;
      final isNew = await db.transaction((txn) async {
        final there = await txn.query('transactions',
            columns: const ['profileId'],
            where: 'reference = ?',
            whereArgs: [transactionToSave.reference],
            limit: 1);
        if (there.isNotEmpty && there.single['profileId'] == profileId) {
          return false;
        }
        // One in the user's other profile moves to this one, as it always did.
        await txn.insert('transactions', dataToSave,
            conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('transaction_source_sms', sourceSms.toDb(),
            conflictAlgorithm: ConflictAlgorithm.replace);
        if (balanceAccount == null ||
            bank == null ||
            transactionToSave.currentBalance == null) {
          return true;
        }
        // An SMS can be read long after it was sent, and an old one must not
        // bring its old balance back.
        final time = DateTime.tryParse(transactionToSave.time ?? '')?.toLocal();
        final newer = await txn.query('transactions',
            where:
                'bankId = ? AND currentBalance IS NOT NULL AND reference != ? '
                "AND (? IS NULL OR (time > ? AND time NOT LIKE '%Z') "
                "OR (time > ? AND time LIKE '%Z')) "
                "${profileId == null ? '' : 'AND profileId = ?'}",
            whereArgs: [
              bank.id,
              transactionToSave.reference,
              time?.toIso8601String(),
              time?.toIso8601String(),
              time?.toUtc().toIso8601String(),
              if (profileId != null) profileId
            ],
            orderBy: 'time DESC, id DESC');
        balance = newestOwnBalance(
            account: balanceAccount,
            bank: bank,
            accounts: accounts,
            transactions: [
              transactionToSave,
              ...newer.map(_transactionFromMap)
            ]);
        if (balance == null) return true;
        await txn.update('accounts', {'balance': balance},
            where: 'accountNumber = ? AND bank = ? AND profileId IS ?',
            whereArgs: [
              balanceAccount.accountNumber,
              bank.id,
              balanceAccount.profileId
            ]);
        return true;
      });
      if (!isNew) return null;
      if (balanceAccount != null && balance != null) {
        await SyncEnqueuer.instance.onEntityWritten(
          entity: SyncEntity.accounts,
          entityRef: '${balanceAccount.accountNumber}|${balanceAccount.bank}',
          op: SyncOp.upsert,
          row: {
            'accountNumber': balanceAccount.accountNumber,
            'bank': balanceAccount.bank,
            'profileId': balanceAccount.profileId,
            'includeInTotals': balanceAccount.includeInTotals ? 1 : 0,
            'isDormant': balanceAccount.isDormant ? 1 : 0,
            'isDefault': balanceAccount.isDefault ? 1 : 0
          },
        );
      }
    }

    await SyncEnqueuer.instance.onEntityWritten(
      entity: SyncEntity.transactions,
      entityRef: transactionToSave.reference,
      op: SyncOp.upsert,
      row: Map<String, dynamic>.from(dataToSave)
        ..remove('sourceSubscriptionId'),
    );
    return transactionToSave.copyWith(profileId: profileId);
  }

  Future<void> saveAllTransactions(
    List<Transaction> transactions, {
    bool skipAutoCategorization = true,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final batch = db.batch();
    final syncRecords = <MapEntry<String, Map<String, dynamic>>>[];

    for (var transaction in transactions) {
      var transactionToSave = transaction;
      if (!skipAutoCategorization && transaction.categoryId == null) {
        final selection =
            await _autoCategorizationService.getCategorySelectionForTransaction(
          type: transaction.type,
          receiver: transaction.receiver,
          creditor: transaction.creditor,
        );
        if (selection != null && !selection.isEmpty) {
          transactionToSave = transaction.copyWith(
            categoryId: selection.primaryCategoryId,
            categoryIds: selection.categoryIds,
          );
        }
      }

      // Use transaction's profileId if provided, otherwise use active profile
      final profileId = transactionToSave.profileId ?? activeProfileId;

      // Parse and extract date components for faster queries
      int? year, month, day, week;
      if (transactionToSave.time != null) {
        try {
          final date = DateTime.parse(transactionToSave.time!);
          year = date.year;
          month = date.month;
          day = date.day;
          week = ((date.day - 1) ~/ 7) + 1;
        } catch (e) {
          // Handle parse error - date columns will remain null
        }
      }

      batch.insert(
        'transactions',
        {
          'amount': transactionToSave.amount,
          'reference': transactionToSave.reference,
          'creditor': transactionToSave.creditor,
          'receiver': transactionToSave.receiver,
          'note': transactionToSave.note,
          'time': transactionToSave.time,
          'status': transactionToSave.status,
          'currentBalance': transactionToSave.currentBalance,
          'serviceCharge': transactionToSave.serviceCharge,
          'vat': transactionToSave.vat,
          'bankId': transactionToSave.bankId,
          'type': transactionToSave.type,
          'transactionLink': transactionToSave.transactionLink,
          'accountNumber': transactionToSave.accountNumber,
          'ownerAccountNumber': transactionToSave.ownerAccountNumber,
          'ownerAssignmentSource': transactionToSave.ownerAssignmentSource,
          'categoryId': transactionToSave.categoryId,
          'categoryIds': transactionToSave.selectedCategoryIds.isEmpty
              ? null
              : jsonEncode(transactionToSave.selectedCategoryIds),
          'categorySplits': _encodeCategorySplits(transactionToSave),
          'profileId': profileId,
          'sourceType': transactionToSave.sourceType,
          'sourceMessageId': transactionToSave.sourceMessageId,
          'sourceFingerprint': transactionToSave.sourceFingerprint,
          'sourceSubscriptionId': transactionToSave.sourceSubscriptionId,
          'year': year,
          'month': month,
          'day': day,
          'week': week,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

      syncRecords.add(MapEntry(transactionToSave.reference, {
        'reference': transactionToSave.reference,
        'type': transactionToSave.type,
        'amount': transactionToSave.amount,
        'bankId': transactionToSave.bankId,
        'time': transactionToSave.time,
        'profileId': profileId,
        'sourceType': transactionToSave.sourceType,
        'sourceMessageId': transactionToSave.sourceMessageId,
        'sourceFingerprint': transactionToSave.sourceFingerprint,
        'ownerAccountNumber': transactionToSave.ownerAccountNumber,
        'ownerAssignmentSource': transactionToSave.ownerAssignmentSource,
        'categoryId': transactionToSave.categoryId,
        'categoryIds': transactionToSave.selectedCategoryIds.isEmpty
            ? null
            : jsonEncode(transactionToSave.selectedCategoryIds),
        'categorySplits': _encodeCategorySplits(transactionToSave),
      }));
    }

    await batch.commit(noResult: true);

    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: syncRecords,
    );
  }

  /// Updates category fields for existing transactions in one database batch.
  /// All other transaction fields, including SMS source and account ownership,
  /// are left untouched.
  Future<int> updateTransactionCategories(
    Iterable<Transaction> transactions,
  ) async {
    final deduped = <String, Transaction>{
      for (final transaction in transactions)
        if (transaction.reference.trim().isNotEmpty)
          transaction.reference: transaction,
    };
    if (deduped.isEmpty) return 0;

    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final previousRowsByReference = <String, Map<String, dynamic>>{};
    final references = deduped.keys.toList(growable: false);
    const maxSqlVars = 900;
    for (var start = 0; start < references.length; start += maxSqlVars) {
      final end = math.min(start + maxSqlVars, references.length);
      final chunk = references.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final where = StringBuffer('reference IN ($placeholders)');
      final args = <Object?>[...chunk];
      if (activeProfileId != null) {
        where.write(' AND profileId = ?');
        args.add(activeProfileId);
      }
      final rows = await db.query(
        'transactions',
        where: where.toString(),
        whereArgs: args,
      );
      for (final row in rows) {
        final reference = row['reference']?.toString();
        if (reference == null || reference.isEmpty) continue;
        previousRowsByReference[reference] = Map<String, dynamic>.from(row);
      }
    }

    final updates = deduped.values
        .where(
          (transaction) =>
              previousRowsByReference.containsKey(transaction.reference),
        )
        .toList(growable: false);
    if (updates.isEmpty) return 0;

    final batch = db.batch();
    for (final transaction in updates) {
      final where = <String>['reference = ?'];
      final args = <Object?>[transaction.reference];
      if (activeProfileId != null) {
        where.add('profileId = ?');
        args.add(activeProfileId);
      }
      batch.update(
        'transactions',
        <String, Object?>{
          'categoryId': transaction.categoryId,
          'categoryIds': transaction.selectedCategoryIds.isEmpty
              ? null
              : jsonEncode(transaction.selectedCategoryIds),
          'categorySplits': _encodeCategorySplits(transaction),
        },
        where: where.join(' AND '),
        whereArgs: args,
      );
    }
    await batch.commit(noResult: true);

    final syncRecords = <MapEntry<String, Map<String, dynamic>>>[];
    for (final transaction in updates) {
      final row = Map<String, dynamic>.from(
        previousRowsByReference[transaction.reference]!,
      );
      row['categoryId'] = transaction.categoryId;
      row['categoryIds'] = transaction.selectedCategoryIds.isEmpty
          ? null
          : jsonEncode(transaction.selectedCategoryIds);
      row['categorySplits'] = _encodeCategorySplits(transaction);
      row.remove('sourceSubscriptionId');
      syncRecords.add(MapEntry(transaction.reference, row));
    }
    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: syncRecords,
    );
    return updates.length;
  }

  Future<bool> updateTransactionOwnership({
    required String reference,
    required String ownerAccountNumber,
    required String ownerAssignmentSource,
    int? sourceSubscriptionId,
    String? sourceMessageId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final where = <String>['reference = ?'];
    final args = <Object?>[reference];
    if (activeProfileId != null) {
      where.add('profileId = ?');
      args.add(activeProfileId);
    }

    final existingRows = await db.query(
      'transactions',
      columns: const <String>['ownerAssignmentSource'],
      where: where.join(' AND '),
      whereArgs: args,
      limit: 1,
    );
    if (existingRows.isNotEmpty &&
        existingRows.single['ownerAssignmentSource'] ==
            Transaction.manualOwnerAssignment &&
        ownerAssignmentSource != Transaction.manualOwnerAssignment) {
      return false;
    }

    final values = <String, Object?>{
      'ownerAccountNumber': ownerAccountNumber,
      'ownerAssignmentSource': ownerAssignmentSource,
      if (sourceSubscriptionId != null && sourceSubscriptionId >= 0)
        'sourceSubscriptionId': sourceSubscriptionId,
      if (sourceMessageId != null && sourceMessageId.trim().isNotEmpty)
        'sourceMessageId': sourceMessageId.trim(),
    };
    final changed = await db.update(
      'transactions',
      values,
      where: where.join(' AND '),
      whereArgs: args,
    );
    if (changed == 0) return false;

    final currentRows = await db.query(
      'transactions',
      where: where.join(' AND '),
      whereArgs: args,
      limit: 1,
    );
    final syncRow = currentRows.isEmpty
        ? <String, dynamic>{
            'reference': reference,
            'ownerAccountNumber': ownerAccountNumber,
            'ownerAssignmentSource': ownerAssignmentSource,
          }
        : Map<String, dynamic>.from(currentRows.single)
      ..remove('sourceSubscriptionId');

    await SyncEnqueuer.instance.onEntityWritten(
      entity: SyncEntity.transactions,
      entityRef: reference,
      op: SyncOp.upsert,
      row: syncRow,
    );
    return true;
  }

  Future<int> updateTransactionOwnerships(
    Iterable<TransactionOwnershipUpdate> updates,
  ) async {
    final deduped = <String, TransactionOwnershipUpdate>{
      for (final update in updates) update.reference: update,
    };
    if (deduped.isEmpty) return 0;

    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final previousRowsByReference = <String, Map<String, dynamic>>{};
    final references = deduped.keys.toList(growable: false);
    const maxSqlVars = 900;
    for (var start = 0; start < references.length; start += maxSqlVars) {
      final candidateEnd = start + maxSqlVars;
      final end =
          candidateEnd < references.length ? candidateEnd : references.length;
      final chunk = references.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final where = StringBuffer('reference IN ($placeholders)');
      final args = <Object?>[...chunk];
      if (activeProfileId != null) {
        where.write(' AND profileId = ?');
        args.add(activeProfileId);
      }
      final rows = await db.query(
        'transactions',
        where: where.toString(),
        whereArgs: args,
      );
      for (final row in rows) {
        final reference = row['reference']?.toString();
        if (reference == null || reference.isEmpty) continue;
        previousRowsByReference[reference] = Map<String, dynamic>.from(row);
      }
    }
    final updatesToApply = deduped.values.where((update) {
      final previous = previousRowsByReference[update.reference];
      final previousSource = previous?['ownerAssignmentSource']?.toString();
      return previousSource != Transaction.manualOwnerAssignment ||
          update.ownerAssignmentSource == Transaction.manualOwnerAssignment;
    }).toList(growable: false);
    if (updatesToApply.isEmpty) return 0;
    final batch = db.batch();
    for (final update in updatesToApply) {
      final where = <String>['reference = ?'];
      final args = <Object?>[update.reference];
      if (activeProfileId != null) {
        where.add('profileId = ?');
        args.add(activeProfileId);
      }
      batch.update(
        'transactions',
        <String, Object?>{
          'ownerAccountNumber': update.ownerAccountNumber,
          if (update.ownerAssignmentSource != null)
            'ownerAssignmentSource': update.ownerAssignmentSource,
          // Clearing a disproven owner must also clear its SIM shortcut;
          // otherwise read-time ownership would immediately assign it again.
          if (update.ownerAccountNumber == null)
            'sourceSubscriptionId': null
          else if (update.sourceSubscriptionId != null &&
              update.sourceSubscriptionId! >= 0)
            'sourceSubscriptionId': update.sourceSubscriptionId,
          if (update.sourceMessageId?.trim().isNotEmpty == true)
            'sourceMessageId': update.sourceMessageId!.trim(),
        },
        where: where.join(' AND '),
        whereArgs: args,
      );
    }
    await batch.commit(noResult: true);

    // A clear must remove a previously account-scoped remote copy. Queue the
    // delete against the old snapshot first; the current-row upsert below will
    // then recreate it only for broader rules that still match (for example,
    // the whole bank).
    for (final update in updatesToApply) {
      if (update.ownerAccountNumber != null) continue;
      final previous = previousRowsByReference[update.reference];
      if (previous == null) continue;
      await SyncEnqueuer.instance.onEntityWritten(
        entity: SyncEntity.transactions,
        entityRef: update.reference,
        op: SyncOp.delete,
        deleteSnapshot: Map<String, dynamic>.from(previous)
          ..remove('sourceSubscriptionId'),
      );
    }

    final syncRecords = <MapEntry<String, Map<String, dynamic>>>[];
    for (final update in updatesToApply) {
      final row = Map<String, dynamic>.from(
        previousRowsByReference[update.reference] ??
            <String, dynamic>{'reference': update.reference},
      );
      row['ownerAccountNumber'] = update.ownerAccountNumber;
      if (update.ownerAssignmentSource != null) {
        row['ownerAssignmentSource'] = update.ownerAssignmentSource;
      }
      if (update.ownerAccountNumber == null) {
        row['sourceSubscriptionId'] = null;
      } else if (update.sourceSubscriptionId != null &&
          update.sourceSubscriptionId! >= 0) {
        row['sourceSubscriptionId'] = update.sourceSubscriptionId;
      }
      if (update.sourceMessageId?.trim().isNotEmpty == true) {
        row['sourceMessageId'] = update.sourceMessageId!.trim();
      }
      row.remove('sourceSubscriptionId');
      syncRecords.add(MapEntry(update.reference, row));
    }
    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: syncRecords,
    );
    return updatesToApply.length;
  }

  Future<void> clearAll() async {
    final db = await DatabaseHelper.instance.database;
    await db.delete('transactions');
  }

  Future<void> clearBanks(Set<int> bankIds) async {
    if (bankIds.isEmpty) return;

    final db = await DatabaseHelper.instance.database;
    final ids = bankIds.toList(growable: false);
    final placeholders = List.filled(ids.length, '?').join(', ');
    await _deleteTransactionsMatching(
      db,
      where: 'bankId IN ($placeholders)',
      whereArgs: ids,
      enqueueSyncChanges: false,
    );
  }

  /// Get transactions by date range with optional filters
  /// Uses indexed date columns for fast queries
  Future<List<Transaction>> getTransactionsByDateRange(
    DateTime startDate,
    DateTime endDate, {
    int? bankId,
    String? type,
  }) async {
    final db = await DatabaseHelper.instance.database;

    final startYear = startDate.year;
    final startMonth = startDate.month;
    final startDay = startDate.day;
    final endYear = endDate.year;
    final endMonth = endDate.month;
    final endDay = endDate.day;

    // Build WHERE clause using date columns for fast indexed queries
    final whereParts = <String>[];
    final whereArgs = <dynamic>[];
    final activeProfileId = await _getActiveProfileId();

    // Filter by profile if active
    if (activeProfileId != null) {
      whereParts.add('profileId = ?');
      whereArgs.add(activeProfileId);
    }

    // Date range condition using indexed columns
    whereParts.add(
      '(year > ? OR (year = ? AND month > ?) OR (year = ? AND month = ? AND day >= ?)) '
      'AND (year < ? OR (year = ? AND month < ?) OR (year = ? AND month = ? AND day <= ?))',
    );
    whereArgs.addAll([
      startYear,
      startYear,
      startMonth,
      startYear,
      startMonth,
      startDay,
      endYear,
      endYear,
      endMonth,
      endYear,
      endMonth,
      endDay,
    ]);

    if (bankId != null) {
      whereParts.add('bankId = ?');
      whereArgs.add(bankId);
    }

    if (type != null) {
      whereParts.add('type = ?');
      whereArgs.add(type);
    }

    final where = whereParts.join(' AND ');

    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'time DESC, id DESC',
    );

    return maps.map<Transaction>(_transactionFromMap).toList();
  }

  /// Get transactions by month with optional bank filter
  /// Uses indexed date columns for fast queries
  Future<List<Transaction>> getTransactionsByMonth(
    int year,
    int month, {
    int? bankId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();

    final whereParts = <String>['year = ? AND month = ?'];
    final whereArgs = <dynamic>[year, month];

    if (activeProfileId != null) {
      whereParts.add('profileId = ?');
      whereArgs.add(activeProfileId);
    }

    if (bankId != null) {
      whereParts.add('bankId = ?');
      whereArgs.add(bankId);
    }

    final where = whereParts.join(' AND ');

    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'time DESC, id DESC',
    );

    return maps.map<Transaction>(_transactionFromMap).toList();
  }

  /// Get transactions by week with optional filters
  /// Uses indexed date columns for fast queries
  Future<List<Transaction>> getTransactionsByWeek(
    DateTime weekStart,
    DateTime weekEnd, {
    int? bankId,
    String? type,
  }) async {
    return getTransactionsByDateRange(weekStart, weekEnd,
        bankId: bankId, type: type);
  }

  /// Delete transactions associated with an account
  /// Uses the same matching logic as TransactionProvider to identify transactions
  /// Only deletes transactions within the current active profile
  Future<void> deleteTransactionsByAccount(
      String accountNumber, int bank) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    if (bank == CashConstants.bankId) {
      final whereParts = <String>[];
      final whereArgs = <dynamic>[];

      if (activeProfileId != null) {
        whereParts.add('profileId = ?');
        whereArgs.add(activeProfileId);
      }

      whereParts.add('bankId = ?');
      whereArgs.add(bank);

      if (accountNumber.isNotEmpty) {
        whereParts.add('accountNumber = ?');
        whereArgs.add(accountNumber);
      }

      await _deleteTransactionsAndEnqueue(
        db,
        where: whereParts.join(' AND '),
        whereArgs: whereArgs,
      );
      return;
    }

    final banks = await _bankConfigService.getBanks(allowRemoteFetch: false);
    // A bank can drop out of the list, e.g. one the user added and a restored
    // backup doesn't have. Deleting its account still has to work.
    final currentBank = banks.firstWhere(
      (b) => b.id == bank,
      orElse: () => BankConfigService.bankOrPlaceholder(bank),
    );
    final accountWhere = <String>['bank = ?'];
    final accountArgs = <Object?>[bank];
    if (activeProfileId != null) {
      accountWhere.add('profileId = ?');
      accountArgs.add(activeProfileId);
    }
    final accountRows = await db.query(
      'accounts',
      where: accountWhere.join(' AND '),
      whereArgs: accountArgs,
    );
    final bankAccounts = accountRows
        .map((row) => Account.fromJson(Map<String, dynamic>.from(row)))
        .toList(growable: false);
    final targetMatches = bankAccounts
        .where((account) => registeredAccountNumbersMatch(
              currentBank,
              account.accountNumber,
              accountNumber,
            ))
        .toList(growable: false);
    if (targetMatches.length != 1) return;
    final target = targetMatches.single;

    final transactionWhere = <String>['bankId = ?'];
    final transactionArgs = <Object?>[bank];
    if (activeProfileId != null) {
      transactionWhere.add('profileId = ?');
      transactionArgs.add(activeProfileId);
    }
    final rows = await db.query(
      'transactions',
      where: transactionWhere.join(' AND '),
      whereArgs: transactionArgs,
    );
    final references = rows
        .map(_transactionFromMap)
        .where((transaction) => transactionBelongsToAccount(
              transaction: transaction,
              account: target,
              bank: currentBank,
              accounts: bankAccounts,
            ))
        .map((transaction) => transaction.reference);
    await deleteTransactionsByReferences(references);
  }

  /// Deletes every transaction for [bank] in the active profile.
  ///
  /// This is used when the bank's final registered account is removed: once
  /// no account remains, retaining an orphaned Other-transactions bucket is
  /// surprising and leaves totals behind for a bank the user deleted.
  Future<void> deleteTransactionsByBank(int bank) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final where = <String>['bankId = ?'];
    final args = <dynamic>[bank];
    if (activeProfileId != null) {
      where.add('profileId = ?');
      args.add(activeProfileId);
    }
    await _deleteTransactionsAndEnqueue(
      db,
      where: where.join(' AND '),
      whereArgs: args,
    );
  }

  /// With [remember], no import brings these payments in again: the SMS they
  /// came from are remembered. That is for what the user deletes, not for an
  /// account that goes with all it has.
  Future<void> deleteTransactionsByReferences(
    Iterable<String> references, {
    bool remember = false,
  }) async {
    final refs = references
        .map((reference) => reference.trim())
        .where((reference) => reference.isNotEmpty)
        .toSet();
    if (refs.isEmpty) return;

    final refList = refs.toList(growable: false);
    final db = await DatabaseHelper.instance.database;
    final categorySyncRecords =
        await _deleteReferencesWithReimbursementCleanup(
      db,
      refList,
      remember: remember,
    );
    await _enqueueTransactionDeletionChanges(
      deletedReferences: refList,
      categorySyncRecords: categorySyncRecords,
    );
  }

  /// Removes one reimbursement link and, when it was the credit's final link,
  /// removes the built-in reimbursement category in the same transaction.
  Future<Transaction?> unlinkReimbursementAllocation(int allocationId) async {
    if (allocationId <= 0) return null;

    final db = await DatabaseHelper.instance.database;
    List<MapEntry<String, Map<String, dynamic>>> categorySyncRecords = const [];
    await db.transaction((txn) async {
      final rows = await txn.query(
        'reimbursement_allocations',
        columns: const ['reimbursementTransactionReference'],
        where: 'id = ?',
        whereArgs: [allocationId],
        limit: 1,
      );
      if (rows.isEmpty) return;

      final reimbursementReference =
          rows.single['reimbursementTransactionReference']?.toString().trim();
      await txn.delete(
        'reimbursement_allocations',
        where: 'id = ?',
        whereArgs: [allocationId],
      );
      if (reimbursementReference == null || reimbursementReference.isEmpty) {
        return;
      }
      categorySyncRecords = await _removeCategoryFromOrphanedReimbursements(
        txn,
        <String>{reimbursementReference},
      );
    });

    await _enqueueTransactionDeletionChanges(
      deletedReferences: const <String>[],
      categorySyncRecords: categorySyncRecords,
    );
    if (categorySyncRecords.isEmpty) return null;
    return _transactionFromMap(categorySyncRecords.single.value);
  }

  /// Puts back a link removed by [unlinkReimbursementAllocation], in its old
  /// place in the list. If that unlink took the built-in reimbursement
  /// category off the credit, the category comes back as it was in
  /// [creditBeforeUnlink]. Returns the credit when its categories changed.
  Future<Transaction?> restoreReimbursementAllocation(
    ReimbursementAllocation allocation, {
    Transaction? creditBeforeUnlink,
  }) async {
    const epsilon = 0.005;
    final reimbursementReference =
        allocation.reimbursementTransactionReference.trim();
    final expenseReference = allocation.expenseTransactionReference.trim();
    final amount = allocation.appliedAmount;
    if (reimbursementReference.isEmpty ||
        expenseReference.isEmpty ||
        !amount.isFinite ||
        amount <= epsilon) {
      throw ArgumentError.value(
        allocation,
        'allocation',
        'A link needs a reimbursement, an expense and an amount.',
      );
    }

    final db = await DatabaseHelper.instance.database;
    MapEntry<String, Map<String, dynamic>>? categorySyncRecord;
    await db.transaction((txn) async {
      final credit = await _transactionRowOfType(
        txn,
        reference: reimbursementReference,
        type: 'CREDIT',
      );
      if (credit == null) {
        throw StateError('The reimbursement no longer exists.');
      }
      final expense = await _transactionRowOfType(
        txn,
        reference: expenseReference,
        type: 'DEBIT',
      );
      if (expense == null) {
        throw StateError('The expense no longer exists.');
      }

      // Linked again in the meantime, e.g. from the link sheet: keep that.
      final relinked = await txn.query(
        'reimbursement_allocations',
        columns: const ['id'],
        where: 'reimbursementTransactionReference = ? '
            'AND expenseTransactionReference = ?',
        whereArgs: [reimbursementReference, expenseReference],
        limit: 1,
      );
      if (relinked.isNotEmpty) return;

      final received = ((credit['amount'] as num?)?.toDouble() ?? 0.0).abs();
      final paid = transactionDebitOutflowFromValues(
        amount: (expense['amount'] as num?)?.toDouble() ?? 0.0,
        serviceCharge: (expense['serviceCharge'] as num?)?.toDouble(),
        vat: (expense['vat'] as num?)?.toDouble(),
      );
      final appliedFromCredit = await _appliedAmountTotal(
        txn,
        referenceColumn: 'reimbursementTransactionReference',
        reference: reimbursementReference,
      );
      final appliedToExpense = await _appliedAmountTotal(
        txn,
        referenceColumn: 'expenseTransactionReference',
        reference: expenseReference,
      );
      if (appliedFromCredit + amount - received > epsilon ||
          appliedToExpense + amount - paid > epsilon) {
        throw StateError(
          'Other links now use this amount, so this link cannot come back.',
        );
      }

      final row = allocation.toDb()
        ..['reimbursementTransactionReference'] = reimbursementReference
        ..['expenseTransactionReference'] = expenseReference;
      // Links are listed in id order, so the old id puts it back in place.
      final id = allocation.id;
      final idInUse = id == null ||
          (await txn.query(
            'reimbursement_allocations',
            columns: const ['id'],
            where: 'id = ?',
            whereArgs: [id],
            limit: 1,
          ))
              .isNotEmpty;
      if (idInUse) row.remove('id');
      await txn.insert('reimbursement_allocations', row);

      categorySyncRecord = await _restoreReimbursementCategory(
        txn,
        creditRow: credit,
        creditBeforeUnlink: creditBeforeUnlink,
      );
    });

    final record = categorySyncRecord;
    if (record == null) return null;
    await _enqueueTransactionDeletionChanges(
      deletedReferences: const <String>[],
      categorySyncRecords: [record],
    );
    return _transactionFromMap(record.value);
  }

  Future<Map<String, Object?>?> _transactionRowOfType(
    DatabaseExecutor executor, {
    required String reference,
    required String type,
  }) async {
    final rows = await executor.query(
      'transactions',
      where: 'reference = ?',
      whereArgs: [reference],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final rowType = (rows.single['type'] as String?)?.trim().toUpperCase();
    return rowType == type ? rows.single : null;
  }

  Future<double> _appliedAmountTotal(
    DatabaseExecutor executor, {
    required String referenceColumn,
    required String reference,
  }) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(appliedAmount), 0) AS total '
      'FROM reimbursement_allocations WHERE $referenceColumn = ?',
      [reference],
    );
    return (rows.single['total'] as num?)?.toDouble() ?? 0.0;
  }

  /// Reverses [_removeCategoryFromOrphanedReimbursements] for one credit: puts
  /// the built-in reimbursement category back where it was in
  /// [creditBeforeUnlink], keeping any category chosen since.
  Future<MapEntry<String, Map<String, dynamic>>?> _restoreReimbursementCategory(
    DatabaseExecutor executor, {
    required Map<String, Object?> creditRow,
    required Transaction? creditBeforeUnlink,
  }) async {
    if (creditBeforeUnlink == null) return null;
    final categoryRows = await executor.query(
      'categories',
      columns: ['id'],
      where: 'builtInKey = ?',
      whereArgs: const [reimbursementBuiltInKey],
    );
    final reimbursementCategoryIds =
        categoryRows.map((row) => row['id']).whereType<int>().toSet();
    final previousIds = creditBeforeUnlink.selectedCategoryIds;
    if (!previousIds.any(reimbursementCategoryIds.contains)) return null;

    final credit = _transactionFromMap(creditRow);
    final currentIds = credit.selectedCategoryIds;
    // Nothing was taken off, or the credit was split since, and a split
    // can't hold the reimbursement category.
    if (currentIds.any(reimbursementCategoryIds.contains) ||
        credit.hasCategorySplit) {
      return null;
    }

    final restoredIds = <int>[
      for (final id in previousIds)
        if (reimbursementCategoryIds.contains(id) || currentIds.contains(id))
          id,
      for (final id in currentIds)
        if (!previousIds.contains(id)) id,
    ];
    final previousPrimary = creditBeforeUnlink.categoryId;
    final restoredPrimary =
        previousPrimary != null && restoredIds.contains(previousPrimary)
            ? previousPrimary
            : (credit.categoryId ?? restoredIds.first);
    final encodedCategoryIds = jsonEncode(restoredIds);
    await executor.update(
      'transactions',
      {
        'categoryId': restoredPrimary,
        'categoryIds': encodedCategoryIds,
      },
      where: 'reference = ?',
      whereArgs: [credit.reference],
    );

    final syncRow = Map<String, dynamic>.from(creditRow)
      ..['categoryId'] = restoredPrimary
      ..['categoryIds'] = encodedCategoryIds
      ..remove('sourceSubscriptionId');
    return MapEntry(credit.reference, syncRow);
  }

  /// Deletes transactions matching [where]/[whereArgs] and, when Data Sync is
  /// enabled, enqueues a delete for each removed reference.
  Future<void> _deleteTransactionsAndEnqueue(
    Database db, {
    required String where,
    required List<dynamic> whereArgs,
  }) async {
    await _deleteTransactionsMatching(
      db,
      where: where,
      whereArgs: whereArgs,
      enqueueSyncChanges: true,
    );
  }

  Future<void> _deleteTransactionsMatching(
    Database db, {
    required String where,
    required List<dynamic> whereArgs,
    required bool enqueueSyncChanges,
  }) async {
    List<String> refs = const [];
    List<MapEntry<String, Map<String, dynamic>>> categorySyncRecords = const [];
    await db.transaction((txn) async {
      final rows = await txn.query(
        'transactions',
        columns: ['reference'],
        where: where,
        whereArgs: whereArgs,
      );
      refs = rows
          .map((row) => row['reference'] as String?)
          .whereType<String>()
          .toList(growable: false);
      // Capture the credits before deleting their allocations so only
      // reimbursements orphaned by this specific deletion are repaired.
      final affectedReimbursements =
          await _findReimbursementsLinkedToExpenses(txn, refs);
      await txn.delete(
        'transactions',
        where: where,
        whereArgs: whereArgs,
      );
      await _deleteAllocationsForTransactionReferences(txn, refs);
      categorySyncRecords = await _removeCategoryFromOrphanedReimbursements(
        txn,
        affectedReimbursements,
      );
    });

    if (!enqueueSyncChanges) return;
    await _enqueueTransactionDeletionChanges(
      deletedReferences: refs,
      categorySyncRecords: categorySyncRecords,
    );
  }

  Future<List<MapEntry<String, Map<String, dynamic>>>>
      _deleteReferencesWithReimbursementCleanup(
    Database db,
    List<String> references, {
    required bool remember,
  }) {
    return db.transaction((txn) async {
      if (remember) {
        await LeftOutSmsRepository().rememberDeleted(txn, references);
      }
      final affectedReimbursements =
          await _findReimbursementsLinkedToExpenses(txn, references);
      for (var start = 0;
          start < references.length;
          start += _maxSqlVariables) {
        final end = math.min(start + _maxSqlVariables, references.length);
        final chunk = references.sublist(start, end);
        final placeholders = List.filled(chunk.length, '?').join(', ');
        await txn.delete(
          'transactions',
          where: 'reference IN ($placeholders)',
          whereArgs: chunk,
        );
      }
      await _deleteAllocationsForTransactionReferences(txn, references);
      return _removeCategoryFromOrphanedReimbursements(
        txn,
        affectedReimbursements,
      );
    });
  }

  static const int _maxSqlVariables = 900;

  Future<void> _deleteAllocationsForTransactionReferences(
    DatabaseExecutor executor,
    Iterable<String> transactionReferences,
  ) async {
    final references = transactionReferences
        .map((reference) => reference.trim())
        .where((reference) => reference.isNotEmpty)
        .toSet()
        .toList(growable: false);
    for (var start = 0; start < references.length; start += _maxSqlVariables) {
      final end = math.min(start + _maxSqlVariables, references.length);
      final chunk = references.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      await executor.delete(
        'reimbursement_allocations',
        where: 'reimbursementTransactionReference IN ($placeholders)',
        whereArgs: chunk,
      );
      await executor.delete(
        'reimbursement_allocations',
        where: 'expenseTransactionReference IN ($placeholders)',
        whereArgs: chunk,
      );
    }
  }

  Future<Set<String>> _findReimbursementsLinkedToExpenses(
    DatabaseExecutor executor,
    Iterable<String> expenseReferences,
  ) async {
    final references = expenseReferences
        .map((reference) => reference.trim())
        .where((reference) => reference.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (references.isEmpty) return <String>{};

    final reimbursements = <String>{};
    for (var start = 0; start < references.length; start += _maxSqlVariables) {
      final end = math.min(start + _maxSqlVariables, references.length);
      final chunk = references.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await executor.query(
        'reimbursement_allocations',
        columns: ['reimbursementTransactionReference'],
        where: 'expenseTransactionReference IN ($placeholders)',
        whereArgs: chunk,
        distinct: true,
      );
      for (final row in rows) {
        final reference =
            row['reimbursementTransactionReference']?.toString().trim();
        if (reference != null && reference.isNotEmpty) {
          reimbursements.add(reference);
        }
      }
    }
    return reimbursements;
  }

  Future<List<MapEntry<String, Map<String, dynamic>>>>
      _removeCategoryFromOrphanedReimbursements(
    DatabaseExecutor executor,
    Set<String> reimbursementReferences,
  ) async {
    if (reimbursementReferences.isEmpty) return const [];

    final stillLinked = <String>{};
    final references = reimbursementReferences.toList(growable: false);
    for (var start = 0; start < references.length; start += _maxSqlVariables) {
      final end = math.min(start + _maxSqlVariables, references.length);
      final chunk = references.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await executor.query(
        'reimbursement_allocations',
        columns: ['reimbursementTransactionReference'],
        where: 'reimbursementTransactionReference IN ($placeholders)',
        whereArgs: chunk,
        distinct: true,
      );
      for (final row in rows) {
        final reference =
            row['reimbursementTransactionReference']?.toString().trim();
        if (reference != null && reference.isNotEmpty) {
          stillLinked.add(reference);
        }
      }
    }

    final orphanedReferences = reimbursementReferences.difference(stillLinked);
    if (orphanedReferences.isEmpty) return const [];

    final categoryRows = await executor.query(
      'categories',
      columns: ['id'],
      where: 'builtInKey = ?',
      whereArgs: const [reimbursementBuiltInKey],
    );
    final reimbursementCategoryIds =
        categoryRows.map((row) => row['id']).whereType<int>().toSet();
    if (reimbursementCategoryIds.isEmpty) return const [];

    final syncRecords = <MapEntry<String, Map<String, dynamic>>>[];
    final orphaned = orphanedReferences.toList(growable: false);
    for (var start = 0; start < orphaned.length; start += _maxSqlVariables) {
      final end = math.min(start + _maxSqlVariables, orphaned.length);
      final chunk = orphaned.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await executor.query(
        'transactions',
        where: 'reference IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final row in rows) {
        final transaction = _transactionFromMap(row);
        if (transaction.type?.trim().toUpperCase() != 'CREDIT') continue;
        // A reimbursement can also carry another income category. Remove only
        // the stable built-in category and promote a surviving category.
        final remainingCategoryIds = transaction.selectedCategoryIds
            .where((id) => !reimbursementCategoryIds.contains(id))
            .toList(growable: false);
        if (remainingCategoryIds.length ==
            transaction.selectedCategoryIds.length) {
          continue;
        }

        final currentPrimary = transaction.categoryId;
        final nextPrimary = currentPrimary != null &&
                remainingCategoryIds.contains(currentPrimary)
            ? currentPrimary
            : (remainingCategoryIds.isEmpty
                ? null
                : remainingCategoryIds.first);
        final encodedCategoryIds = remainingCategoryIds.isEmpty
            ? null
            : jsonEncode(remainingCategoryIds);
        await executor.update(
          'transactions',
          {
            'categoryId': nextPrimary,
            'categoryIds': encodedCategoryIds,
          },
          where: 'reference = ?',
          whereArgs: [transaction.reference],
        );

        final syncRow = Map<String, dynamic>.from(row)
          ..['categoryId'] = nextPrimary
          ..['categoryIds'] = encodedCategoryIds
          ..remove('sourceSubscriptionId');
        syncRecords.add(MapEntry(transaction.reference, syncRow));
      }
    }
    return syncRecords;
  }

  Future<void> _enqueueTransactionDeletionChanges({
    required Iterable<String> deletedReferences,
    required List<MapEntry<String, Map<String, dynamic>>> categorySyncRecords,
  }) async {
    bool syncOn = false;
    try {
      syncOn = await DataSyncSettingsService.readEnabledFromPrefs();
    } catch (_) {}
    if (!syncOn) return;

    for (final ref in deletedReferences) {
      await SyncEnqueuer.instance.onEntityWritten(
        entity: SyncEntity.transactions,
        entityRef: ref,
        op: SyncOp.delete,
        deleteSnapshot: {'reference': ref},
      );
    }
    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: categorySyncRecords,
    );
  }
}
