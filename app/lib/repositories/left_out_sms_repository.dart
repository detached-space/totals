import 'package:sqflite/sqflite.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/left_out_sms.dart';
import 'package:totals/utils/sms_transaction_source.dart';

/// The messages imports leave out, see [LeftOutSms]. The database forgets
/// them along with the account or the typed payment they belong to.
class LeftOutSmsRepository {
  static const String table = 'left_out_sms';
  static const int _queryChunkSize = 500;

  Future<List<LeftOutSms>> getForBank(
    int bankId, {
    required int? profileId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      table,
      where: profileId == null ? 'bankId = ?' : 'bankId = ? AND profileId = ?',
      whereArgs: <Object?>[bankId, if (profileId != null) profileId],
      orderBy: 'id ASC',
    );
    return rows.map(LeftOutSms.fromRow).toList(growable: false);
  }

  /// Everything, for a backup.
  Future<List<LeftOutSms>> getAll() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(table, orderBy: 'id ASC');
    return rows.map(LeftOutSms.fromRow).toList(growable: false);
  }

  /// Adds what a backup has to what is here, each message once.
  Future<void> restore(Iterable<LeftOutSms> messages) async {
    String key(LeftOutSms message) => (message.toRow()
          ..remove('id')
          ..remove('messageId'))
        .values
        .join('|');
    final known = {for (final message in await getAll()) key(message)};
    await insertAll([
      for (final message in messages)
        if (known.add(key(message))) message,
    ]);
  }

  Future<void> insertAll(Iterable<LeftOutSms> messages) async {
    if (messages.isEmpty) return;
    final batch = (await DatabaseHelper.instance.database).batch();
    for (final message in messages) {
      batch.insert(table, message.toRow());
    }
    await batch.commit(noResult: true);
  }

  Future<void> deleteAll(Iterable<LeftOutSms> messages) async {
    if (messages.isEmpty) return;
    final batch = (await DatabaseHelper.instance.database).batch();
    for (final message in messages) {
      batch.delete(table, where: 'id = ?', whereArgs: <Object?>[message.id]);
    }
    await batch.commit(noResult: true);
  }

  /// Remembers the SMS of the payments [references], which are about to be
  /// deleted in [txn]. A payment that didn't come from an SMS can't come back
  /// either.
  Future<void> rememberDeleted(
    DatabaseExecutor txn,
    List<String> references,
  ) async {
    for (var start = 0; start < references.length; start += _queryChunkSize) {
      final chunk = references.skip(start).take(_queryChunkSize).toList();
      final rows = await txn.rawQuery(
        '''
        SELECT t.profileId, t.bankId, t.ownerAccountNumber, t.time,
          t.sourceFingerprint, t.sourceMessageId, s.body, s.receivedAt
        FROM transactions t
        LEFT JOIN transaction_source_sms s
          ON s.transactionReference = t.reference
        WHERE t.sourceType = ? AND t.bankId IS NOT NULL
          AND t.reference IN (${List.filled(chunk.length, '?').join(', ')})
        ''',
        <Object?>[SmsTransactionSource.smsType, ...chunk],
      );
      final batch = txn.batch();
      for (final row in rows) {
        final bankId = row['bankId'] as int;
        batch.insert(
          table,
          LeftOutSms(
            profileId: row['profileId'] as int?,
            bankId: bankId,
            accountNumber: row['ownerAccountNumber'] as String?,
            fingerprint: row['sourceFingerprint'] as String?,
            messageId: row['sourceMessageId'] as String?,
            textKey: SmsTransactionSource.textKey(
              bankId: bankId,
              body: row['body'] as String?,
            ),
            receivedAt: DateTime.tryParse(
              (row['receivedAt'] ?? row['time']) as String? ?? '',
            ),
          ).toRow(),
        );
      }
      await batch.commit(noResult: true);
    }
  }
}
