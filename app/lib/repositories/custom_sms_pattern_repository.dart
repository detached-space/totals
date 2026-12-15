import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';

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

  Future<Bank?> getBank(int id) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      banksTable,
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : _bankFromRow(rows.first);
  }

  /// Saves [bank], or adds its sender codes to the one already saved.
  Future<void> upsertBank(Bank bank) async {
    final existing = await getBank(bank.id);
    final codes = <String>[...?existing?.codes];
    for (final code in bank.codes) {
      final trimmed = code.trim();
      if (trimmed.isEmpty) continue;
      if (codes.any((item) => item.toLowerCase() == trimmed.toLowerCase())) {
        continue;
      }
      codes.add(trimmed);
    }

    final db = await DatabaseHelper.instance.database;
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

  Future<void> deleteBank(int id) async {
    final db = await DatabaseHelper.instance.database;
    await db.delete(banksTable, where: 'id = ?', whereArgs: <Object?>[id]);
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
