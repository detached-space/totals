import 'dart:convert';

import 'package:sqflite/sqflite.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/joined_sms.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/auto_categorization_service.dart';
import 'package:totals/services/data_sync/sync_enqueuer.dart';
import 'package:totals/services/data_sync/sync_models.dart';
import 'package:totals/services/older_answers.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/utils/sms_transaction_source.dart';

/// A payment that turned out to be about the same money as another one, for
/// [JoinedSmsRepository.giveWay].
class GivesWay {
  const GivesWay(
    this.payment, {
    required this.to,
    required this.completed,
    required this.reading,
  });

  final Transaction payment;

  /// The one that was there to begin with. It stays, with all that hangs on it.
  final Transaction to;

  /// [to] with what the SMS of [payment] adds.
  final Transaction completed;
  final SmsReading reading;
}

/// The second messages about a payment, see [JoinedSms].
class JoinedSmsRepository {
  static const String table = 'joined_sms';
  static const int _queryChunkSize = 500;

  Future<List<JoinedSms>> getForBank(int bankId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      table,
      where: 'bankId = ?',
      whereArgs: <Object?>[bankId],
      orderBy: 'id ASC',
    );
    return rows.map(JoinedSms.fromRow).toList(growable: false);
  }

  /// Everything that is remembered, for a backup.
  Future<List<JoinedSms>> getAll() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(table, orderBy: 'id ASC');
    return rows.map(JoinedSms.fromRow).toList(growable: false);
  }

  /// Adds what a backup remembers to what is here.
  Future<void> restore(Iterable<JoinedSms> messages) async {
    final db = await DatabaseHelper.instance.database;
    final batch = db.batch();
    for (final message in messages) {
      _insert(batch, message);
    }
    await batch.commit(noResult: true);
  }

  static void _insert(Batch batch, JoinedSms message) => batch.insert(
        table,
        message.toRow()..remove('id'),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

  /// What is remembered about the message [reading], also when it lost a space
  /// on arrival.
  Future<List<JoinedSms>> find(SmsReading reading) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      table,
      where: 'bankId = ? AND (fingerprint = ? OR textKey = ?)',
      whereArgs: <Object?>[
        reading.payment.bankId,
        reading.payment.sourceFingerprint ?? '',
        reading.textKey ?? '',
      ],
      orderBy: 'id ASC',
    );
    return rememberedAbout(reading, rows.map(JoinedSms.fromRow));
  }

  /// The references of those [payments] that have a second SMS already. A
  /// payment that was deleted and came back from the inbox still has its own.
  Future<Set<String>> joinedReferences(Iterable<Transaction> payments) async {
    final byKey = <String, List<Transaction>>{};
    for (final payment in payments) {
      byKey.putIfAbsent(payment.reference, () => []).add(payment);
      final fingerprint = payment.sourceFingerprint?.trim() ?? '';
      if (fingerprint.isNotEmpty) {
        byKey.putIfAbsent(fingerprint, () => []).add(payment);
      }
    }
    final references = <String>{};
    for (final column in const ['transactionReference', 'paymentFingerprint']) {
      final rows = await _queryIn(table, column: column, values: byKey.keys);
      for (final row in rows) {
        final joined = JoinedSms.fromRow(row);
        for (final payment in byKey[row[column]] ?? const <Transaction>[]) {
          if (belongsToJoinedSms(payment, joined)) {
            references.add(payment.reference);
          }
        }
      }
    }
    return references;
  }

  /// Whether [own] is the message of a payment that has a second SMS: it was
  /// deleted, and comes back from the inbox.
  Future<bool> hadSecondSms(SmsReading own) async =>
      (await joinedReferences(<Transaction>[own.payment])).isNotEmpty;

  /// The one of [payments] with the transaction number that [reading] shows,
  /// also when only its second SMS showed it.
  Future<Transaction?> paymentWithNumber(
    SmsReading reading,
    Iterable<Transaction> payments,
  ) async {
    if (reading.number == null) return null;
    final reference = reading.payment.reference;
    final ofBank = payments
        .where((payment) => payment.bankId == reading.payment.bankId)
        .toList(growable: false);
    for (final payment in ofBank) {
      if (payment.reference == reference) return payment;
    }
    final rows = await _queryIn(
      table,
      column: 'number',
      values: <String>[reference],
    );
    for (final joined in rows.map(JoinedSms.fromRow)) {
      for (final payment in ofBank) {
        if (belongsToJoinedSms(payment, joined)) return payment;
      }
    }
    return null;
  }

  /// The transaction number of [payment] when only its second SMS shows it:
  /// the payment itself has a reference made from the date then.
  Future<String?> numberOf(Transaction payment) async {
    if (!SmsTransactionSource.isMadeFromDate(payment.reference)) return null;
    for (final joined in await _joinedTo(payment)) {
      if (joined.number != null) {
        return SmsTransactionSource.displayReference(
          bankId: payment.bankId,
          storedReference: joined.number,
        );
      }
    }
    return null;
  }

  /// The reference of the payment that [gone] was joined to: it came from the
  /// second SMS about that one, and was a payment of its own by mistake.
  Future<String?> joinedTo(Transaction gone) async {
    final fingerprint = gone.sourceFingerprint?.trim() ?? '';
    if (fingerprint.isEmpty) return null;
    final rows = await _queryIn(
      table,
      column: 'fingerprint',
      values: <String>[fingerprint],
    );
    final time = DateTime.tryParse(gone.time ?? '');
    return rows
        .map(JoinedSms.fromRow)
        .where((joined) =>
            joined.bankId == gone.bankId &&
            isSameSmsTime(time, joined.receivedAt))
        .lastOrNull
        ?.transactionReference;
  }

  /// What is remembered of the second SMS about [payment], if there was one.
  Future<JoinedSms?> secondSmsOf(Transaction payment) async =>
      (await _joinedTo(payment)).lastOrNull;

  Future<List<JoinedSms>> _joinedTo(Transaction payment) async {
    final rows = await _queryIn(
      table,
      column: 'transactionReference',
      values: <String>[payment.reference],
    );
    return [
      for (final joined in rows.map(JoinedSms.fromRow))
        if (belongsToJoinedSms(payment, joined)) joined,
    ];
  }

  /// Joins [message] to [payment], which already holds what the message added.
  /// Both are written or neither, so nothing gets lost in between.
  Future<void> join(
    Transaction payment,
    JoinedSms message, {
    bool skipAutoCategorization = false,
  }) {
    return _write(
      <Transaction>[payment],
      <JoinedSms>[message],
      skipAutoCategorization: skipAutoCategorization,
    );
  }

  /// What the own messages of [payments] say, read from the copies Totals kept,
  /// with the bank's [patterns] as they are now. When none of them reads one,
  /// because what was taught is deleted, the answers from before do, or else
  /// the payment itself says it. A payment whose message isn't there is left
  /// out: nothing can tell whether another one is about it too.
  Future<List<SavedSmsPayment>> withOwnMessages(
    Iterable<Transaction> payments, {
    required Bank bank,
    required Iterable<Account> accounts,
    required List<SmsPattern> patterns,
  }) async {
    final byReference = <String, Transaction>{
      for (final payment in payments) payment.reference.trim(): payment,
    };
    final texts = await TransactionSourceSmsRepository()
        .getForTransactionReferences(byReference.keys);
    final read = <SavedSmsPayment>[];
    // The last ones first: they're more likely to be the ones it came from.
    final older = (await OlderAnswers.of(bank.id)).reversed.toList();
    for (final (index, text) in texts.indexed) {
      // Lets the app draw a frame now and then when there are many.
      if (index % 50 == 49) await Future<void>.delayed(Duration.zero);
      final payment = byReference[text.transactionReference]!;
      Future<Map<String, dynamic>?> readWith(List<SmsPattern> some) async =>
          some.isEmpty
              ? null
              : PatternParser.extractTransactionDetails(
                  text.body,
                  // Its sender may not be the bank's any more either.
                  bank.codes.firstOrNull ?? text.senderAddress ?? '',
                  text.receivedAt,
                  some,
                  banks: <Bank>[bank],
                );
      Future<Map<String, dynamic>?> readAsSaved() async {
        for (final pattern in older) {
          final details = await readWith(<SmsPattern>[pattern]);
          if (details != null &&
              details['type'] == payment.type &&
              details['amount'] is num &&
              ((details['amount'] as num) - payment.amount).abs() < 0.005) {
            return details;
          }
        }
        return null;
      }

      final details = await readWith(patterns) ??
          await readAsSaved() ??
          <String, dynamic>{
            ...payment.toJson(),
            PatternParser.patternDetail: 'saved as ${payment.type}',
            PatternParser.hasNumberDetail:
                !SmsTransactionSource.isMadeFromDate(payment.reference),
          };
      details['time'] = payment.time;
      details['sourceSubscriptionId'] = payment.sourceSubscriptionId;
      read.add(SavedSmsPayment(
        payment: payment,
        own: SmsReading.fromDetails(
          details,
          body: text.body,
          bank: bank,
          accounts: accounts,
        ),
      ));
    }
    return read;
  }

  /// What a batch of the bank's messages brings, see [planPairedSms].
  /// [savedPayments] are the payments in Totals.
  ///
  /// The batch can hold just one type of message, the one that was taught a
  /// moment ago: what the saved payments' own messages say is looked up here,
  /// for those that may be about the same payment.
  ///
  /// Hand the result to [apply], then save its [PairedSmsPlan.toSave].
  Future<PairedSmsPlan> plan({
    required Bank bank,
    required Iterable<Account> accounts,
    required List<SmsPattern> patterns,
    required Iterable<SmsReading> readings,
    Iterable<SmsReading> onlyToJoin = const <SmsReading>[],
    required Iterable<Transaction> savedPayments,
  }) async {
    final batch = <SmsReading>[...readings, ...onlyToJoin];
    final saved = savedPayments
        .where((payment) => payment.bankId == bank.id)
        .toList(growable: false);
    final own = await withOwnMessages(
      possiblePartners(saved, batch),
      bank: bank,
      accounts: accounts,
      patterns: patterns,
    );
    final texts = await TransactionSourceSmsRepository()
        .getForTransactionReferences(saved.map((payment) => payment.reference));
    // Of all banks and profiles: a reference can be there only once.
    final taken = await _queryIn(
      'transactions',
      column: 'reference',
      values: batch.map((reading) => reading.payment.reference),
      columns: const <String>['reference'],
    );
    return planPairedSms(
      bank: bank,
      readings: readings,
      onlyToJoin: onlyToJoin,
      savedPayments: saved,
      savedReadings: <String, SmsReading>{
        for (final entry in own) entry.payment.reference: entry.own,
      },
      savedTexts: <String, String>{
        for (final text in texts) text.transactionReference: text.body,
      },
      takenElsewhere: <String>{for (final row in taken) '${row['reference']}'}
        ..removeAll(saved.map((payment) => payment.reference)),
      remembered: await getForBank(bank.id),
    );
  }

  /// Remembers the joined messages of [plan] and gives the saved payments what
  /// they brought, in one step. The new payments come after this: if the app
  /// is closed in between, the next run saves them with all that belongs to
  /// them.
  Future<void> apply(
    PairedSmsPlan plan, {
    bool skipAutoCategorization = false,
  }) {
    return _write(
      plan.toUpdate,
      plan.toRemember,
      skipAutoCategorization: skipAutoCategorization,
    );
  }

  Future<void> _write(
    List<Transaction> payments,
    List<JoinedSms> messages, {
    required bool skipAutoCategorization,
  }) async {
    if (payments.isEmpty && messages.isEmpty) return;
    final categories = skipAutoCategorization
        ? const <String, Map<String, Object?>>{}
        : await _categoriesForNewNames(payments);

    final db = await DatabaseHelper.instance.database;
    final written = <MapEntry<String, Map<String, dynamic>>>[];
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final message in messages) {
        if (message.fingerprint.isNotEmpty) _insert(batch, message);
      }
      await batch.commit(noResult: true);
      for (final payment in payments) {
        final where = <Object?>[payment.reference];
        await txn.update(
          'transactions',
          <String, Object?>{
            ..._columnsFromSecondSms(payment),
            ...?categories[payment.reference],
          },
          where: 'reference = ?',
          whereArgs: where,
        );
        final rows = await txn.query(
          'transactions',
          where: 'reference = ?',
          whereArgs: where,
          limit: 1,
        );
        if (rows.isEmpty) continue;
        written.add(MapEntry(
          payment.reference,
          Map<String, dynamic>.from(rows.single)
            ..remove('sourceSubscriptionId'),
        ));
      }
    });
    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: written,
    );
  }

  /// Each of [payments] goes, and the other one gets what only it has: what its
  /// SMS says, and what the user typed or picked there. The SMS is remembered as
  /// that one's second, and "Fix it" finds the way from here to there by that.
  ///
  /// All in one step, so that closing the app in the middle loses nothing.
  /// Returns the references of those that went.
  Future<Set<String>> giveWay(Iterable<GivesWay> payments) async {
    if (payments.isEmpty) return const <String>{};
    final categories = await _categoriesForNewNames([
      for (final one in payments) one.completed,
    ]);
    final went = <String>{};
    final written = <MapEntry<String, Map<String, dynamic>>>[];
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      Future<Map<String, Object?>?> rowOf(String reference) async =>
          (await txn.query(
            'transactions',
            where: 'reference = ?',
            whereArgs: <Object?>[reference],
            limit: 1,
          ))
              .firstOrNull;

      for (final GivesWay(:payment, :to, :completed, :reading) in payments) {
        // As they are by now. The user can have changed or deleted one while
        // the messages were read.
        final row = await rowOf(payment.reference);
        final other = await rowOf(to.reference);
        if (row == null || other == null) continue;

        final before = _columnsFromSecondSms(to);
        final now = <String, Object?>{
          ...other,
          for (final MapEntry(key: column, :value)
              in _columnsFromSecondSms(completed).entries)
            if (value != before[column]) column: value,
        };
        // The user can have typed another name than the one in the SMS.
        for (final column in const <String>['creditor', 'receiver']) {
          if (_isNothing(other[column]) && !_isNothing(row[column])) {
            now[column] = row[column];
          }
        }
        for (final column in const <String>[
          'transactionLink',
          'serviceCharge',
          'vat',
          'note',
        ]) {
          if (_isNothing(now[column])) now[column] = row[column];
        }
        if (now['categoryId'] == null) {
          now.addAll(
            row['categoryId'] == null
                ? categories[to.reference] ?? const <String, Object?>{}
                : <String, Object?>{
                    'categoryId': row['categoryId'],
                    'categoryIds': row['categoryIds'],
                  },
          );
        }
        final changes = <String, Object?>{
          for (final MapEntry(key: column, :value) in now.entries)
            if (value != other[column]) column: value,
        };
        if (changes.isNotEmpty) {
          await txn.update(
            'transactions',
            changes,
            where: 'reference = ?',
            whereArgs: <Object?>[to.reference],
          );
        }
        // Where it was paid. The other one can have a place of its own.
        await txn.update(
          'transaction_locations',
          <String, Object?>{'transactionReference': to.reference},
          where: 'transactionReference = ?',
          whereArgs: <Object?>[payment.reference],
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        final message = joinedSmsFor(reading, to);
        if (message.fingerprint.isNotEmpty) {
          await txn.insert(
            table,
            message.toRow()..remove('id'),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await txn.delete(
          'transactions',
          where: 'reference = ?',
          whereArgs: <Object?>[payment.reference],
        );
        went.add(payment.reference);
        written.add(
          MapEntry(to.reference, {...now}..remove('sourceSubscriptionId')),
        );
      }
    });

    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: written,
    );
    for (final reference in went) {
      await SyncEnqueuer.instance.onEntityWritten(
        entity: SyncEntity.transactions,
        entityRef: reference,
        op: SyncOp.delete,
        deleteSnapshot: {'reference': reference},
      );
    }
    return went;
  }

  static bool _isNothing(Object? value) => switch (value) {
        null => true,
        final num amount => amount.abs() < 0.005,
        _ => '$value'.trim().isEmpty,
      };

  /// What a second SMS can add to a payment. Its amount, direction and
  /// reference are never written here.
  Map<String, Object?> _columnsFromSecondSms(Transaction payment) {
    final time = DateTime.tryParse(payment.time ?? '');
    return <String, Object?>{
      'creditor': payment.creditor,
      'receiver': payment.receiver,
      'currentBalance': payment.currentBalance,
      'serviceCharge': payment.serviceCharge,
      'vat': payment.vat,
      'accountNumber': payment.accountNumber,
      'ownerAccountNumber': payment.ownerAccountNumber,
      'ownerAssignmentSource': payment.ownerAssignmentSource,
      'transactionLink': payment.transactionLink,
      'sourceSubscriptionId': payment.sourceSubscriptionId,
      if (time != null) ...<String, Object?>{
        'time': payment.time,
        'year': time.year,
        'month': time.month,
        'day': time.day,
        'week': ((time.day - 1) ~/ 7) + 1,
      },
    };
  }

  /// A payment that gets its name now also gets the category that belongs to
  /// the name, as if the name had been there from the start.
  Future<Map<String, Map<String, Object?>>> _categoriesForNewNames(
    List<Transaction> payments,
  ) async {
    final rows = await _queryIn(
      'transactions',
      column: 'reference',
      values: payments.map((payment) => payment.reference),
      columns: const ['reference', 'creditor', 'receiver', 'categoryId'],
    );
    final current = {for (final row in rows) row['reference']: row};
    final categories = <String, Map<String, Object?>>{};
    for (final payment in payments) {
      final row = current[payment.reference];
      if (row == null || row['categoryId'] != null) continue;
      if (_hasText(row['creditor']) || _hasText(row['receiver'])) continue;
      final selection = await AutoCategorizationService.instance
          .getCategorySelectionForTransaction(
        type: payment.type,
        receiver: payment.receiver,
        creditor: payment.creditor,
      );
      if (selection == null || selection.isEmpty) continue;
      final categorized = payment.copyWith(
        categoryId: selection.primaryCategoryId,
        categoryIds: selection.categoryIds,
      );
      categories[payment.reference] = <String, Object?>{
        'categoryId': categorized.categoryId,
        'categoryIds': jsonEncode(categorized.selectedCategoryIds),
      };
    }
    return categories;
  }

  Future<List<Map<String, Object?>>> _queryIn(
    String from, {
    required String column,
    required Iterable<String> values,
    List<String>? columns,
  }) async {
    final all = values.toSet().toList(growable: false);
    if (all.isEmpty) return const <Map<String, Object?>>[];
    final db = await DatabaseHelper.instance.database;
    final rows = <Map<String, Object?>>[];
    for (var start = 0; start < all.length; start += _queryChunkSize) {
      final end = (start + _queryChunkSize).clamp(0, all.length);
      final chunk = all.sublist(start, end);
      final marks = List.filled(chunk.length, '?').join(',');
      rows.addAll(await db.query(
        from,
        columns: columns,
        where: '$column IN ($marks)',
        whereArgs: chunk,
      ));
    }
    return rows;
  }

  static bool _hasText(Object? value) =>
      value != null && value.toString().trim().isNotEmpty;
}
