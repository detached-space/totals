import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/utils/bank_sender_matcher.dart';

/// Patterns and banks users created. They live apart from `sms_patterns` and
/// `banks`, which are replaced wholesale on every remote refresh.
class CustomSmsPatternRepository {
  static const String patternsTable = 'custom_sms_patterns';
  static const String banksTable = 'custom_banks';

  /// Banks from the last [getBanks] call, for screens that look up a bank's
  /// name or logo synchronously. Filled at startup through
  /// `BankConfigService.getBanks`.
  static List<Bank> cachedBanks = const <Bank>[];

  static Bank? cachedBank(int id) {
    for (final bank in cachedBanks) {
      if (bank.id == id) return bank;
    }
    return null;
  }

  Future<List<CustomSmsPattern>> getPatterns({int? bankId}) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      patternsTable,
      where: bankId == null ? null : 'bankId = ?',
      whereArgs: bankId == null ? null : <Object?>[bankId],
      orderBy: 'id ASC',
    );
    return rows.map(CustomSmsPattern.fromRow).toList(growable: false);
  }

  Future<int> insertPattern(CustomSmsPattern pattern) async {
    final db = await DatabaseHelper.instance.database;
    return db.insert(patternsTable, pattern.toRow()..remove('id'));
  }

  /// Saves a pattern just taught, and gives the older ones their place, all
  /// in one step: closing the app halfway can't lose what was there.
  ///
  /// [replaced] go. [behind] stay, but are tried after the new one: patterns
  /// are tried by id, so they get a new one. A [bank] is saved along with it
  /// when its sender is new; the bank and its senders stay whatever happens
  /// to its older patterns.
  Future<CustomSmsPattern> saveTaughtPattern(
    CustomSmsPattern pattern, {
    Bank? bank,
    Iterable<CustomSmsPattern> replaced = const <CustomSmsPattern>[],
    Iterable<CustomSmsPattern> behind = const <CustomSmsPattern>[],
  }) async {
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      if (bank != null) await _upsertBank(txn, bank);
      Future<int> insert(CustomSmsPattern row) =>
          txn.insert(patternsTable, row.toRow()..remove('id'));
      Future<int> delete(CustomSmsPattern row) => txn.delete(
            patternsTable,
            where: 'id = ?',
            whereArgs: <Object?>[row.id],
          );

      final id = await insert(pattern);
      for (final older in replaced) {
        await delete(older);
      }
      for (final older in behind) {
        if (await delete(older) > 0) await insert(older);
      }
      return CustomSmsPattern.fromRow(pattern.toRow()..['id'] = id);
    });
  }

  Future<void> deletePattern(int id) async {
    final db = await DatabaseHelper.instance.database;
    await db.delete(patternsTable, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<List<Bank>> getBanks() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(banksTable, orderBy: 'id ASC');
    final banks = rows.map(_bankFromRow).toList(growable: false);
    cachedBanks = banks;
    return banks;
  }

  Future<Bank?> getBank(int id) async =>
      _getBank(await DatabaseHelper.instance.database, id);

  Future<Bank?> _getBank(DatabaseExecutor db, int id) async {
    final rows = await db.query(
      banksTable,
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : _bankFromRow(rows.first);
  }

  /// Saves [bank], or adds its sender codes to the one already saved.
  Future<void> upsertBank(Bank bank) async =>
      _upsertBank(await DatabaseHelper.instance.database, bank);

  Future<void> _upsertBank(DatabaseExecutor db, Bank bank) async {
    final existing = await _getBank(db, bank.id);
    final codes = <String>[...?existing?.codes];
    for (final code in bank.codes) {
      final trimmed = code.trim();
      if (trimmed.isEmpty) continue;
      if (codes.any((item) => item.toLowerCase() == trimmed.toLowerCase())) {
        continue;
      }
      codes.add(trimmed);
    }

    await db.insert(
      banksTable,
      <String, Object?>{
        'id': bank.id,
        'name': bank.name,
        'shortName': bank.shortName,
        'codes': jsonEncode(codes),
        'image': bank.image,
        'maskPattern': bank.maskPattern ?? existing?.maskPattern,
        'uniformMasking': _boolToInt(
          bank.uniformMasking ?? existing?.uniformMasking,
        ),
        'simBased': _boolToInt(bank.simBased ?? existing?.simBased),
        'colors': bank.colors == null ? null : jsonEncode(bank.colors),
        'createdAt': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Takes the senders off a bank that nothing speaks for any more, so they can
  /// be taught under another one: it may have been the wrong bank. Those that
  /// belong to one of [inUse] stay, also when only a part of its name is
  /// written down: "LAKE" for "MyLakeApp".
  Future<void> freeSenders(
    int bankId, {
    required Iterable<String> inUse,
  }) async {
    final bank = await getBank(bankId);
    if (bank == null) return;
    // A name in Amharic has no letter left in the token.
    String keyOf(String sender) {
      final token = normalizeBankSenderToken(sender);
      return token.isEmpty ? sender.trim().toLowerCase() : token;
    }

    final senders = {for (final sender in inUse) keyOf(sender)};
    final codes = [
      for (final code in bank.codes)
        if (senders.any((sender) => sender.contains(keyOf(code)))) code,
    ];
    if (codes.length == bank.codes.length) return;
    final db = await DatabaseHelper.instance.database;
    await db.update(
      banksTable,
      <String, Object?>{'codes': jsonEncode(codes)},
      where: 'id = ?',
      whereArgs: <Object?>[bankId],
    );
  }

  Future<void> deleteBank(int id) async {
    final db = await DatabaseHelper.instance.database;
    await db.delete(banksTable, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// Deletes every pattern, and the banks saved with them. Banks in
  /// [keepBankIds], the ones that still have an account, stay: the account
  /// needs their name and logo. Their senders are free again, as in
  /// [freeSenders].
  Future<void> clearAll({required Set<int> keepBankIds}) async {
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      await txn.delete(patternsTable);
      final rows = await txn.query(banksTable, columns: const ['id']);
      for (final row in rows) {
        final id = row['id'] as int;
        if (keepBankIds.contains(id)) {
          await txn.update(
            banksTable,
            <String, Object?>{'codes': jsonEncode(const <String>[])},
            where: 'id = ?',
            whereArgs: <Object?>[id],
          );
          continue;
        }
        await txn.delete(banksTable, where: 'id = ?', whereArgs: <Object?>[id]);
      }
    });
  }

  /// Next free id for a bank that isn't in the catalog.
  Future<int> nextCustomBankId() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      'SELECT MAX(id) AS maxId FROM $banksTable WHERE id >= ?',
      <Object?>[CustomPatternConstants.firstCustomBankId],
    );
    final maxId = rows.isEmpty ? null : rows.first['maxId'] as int?;
    return maxId == null
        ? CustomPatternConstants.firstCustomBankId
        : maxId + 1;
  }

  static int? _boolToInt(bool? value) =>
      value == null ? null : (value ? 1 : 0);

  static Bank _bankFromRow(Map<String, Object?> row) {
    List<String> decodeList(Object? raw) {
      if (raw is! String || raw.isEmpty) return const <String>[];
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded.map((item) => item.toString()).toList();
        }
      } catch (_) {}
      return const <String>[];
    }

    final colors = decodeList(row['colors']);
    return Bank(
      id: row['id'] as int,
      name: (row['name'] as String?) ?? '',
      shortName: (row['shortName'] as String?) ?? '',
      codes: decodeList(row['codes']),
      image: (row['image'] as String?) ?? CustomPatternConstants.customBankImage,
      maskPattern: row['maskPattern'] as int?,
      uniformMasking:
          row['uniformMasking'] == null ? null : row['uniformMasking'] == 1,
      simBased: row['simBased'] == null ? null : row['simBased'] == 1,
      colors: colors.isEmpty ? null : colors,
    );
  }
}
