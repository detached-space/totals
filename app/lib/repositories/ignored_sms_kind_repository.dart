import 'package:totals/database/database_helper.dart';
import 'package:totals/models/ignored_sms_kind.dart';

/// Kinds of messages the user said aren't payments.
class IgnoredSmsKindRepository {
  static const String table = 'ignored_sms_kinds';

  Future<List<IgnoredSmsKind>> getAll() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(table, orderBy: 'id ASC');
    return rows.map(IgnoredSmsKind.fromRow).toList(growable: false);
  }

  Future<int> insert(IgnoredSmsKind kind) async {
    final db = await DatabaseHelper.instance.database;
    return db.insert(table, kind.toRow()..remove('id'));
  }

  Future<void> delete(int id) async {
    final db = await DatabaseHelper.instance.database;
    await db.delete(table, where: 'id = ?', whereArgs: <Object?>[id]);
  }

  Future<void> clearAll() async {
    final db = await DatabaseHelper.instance.database;
    await db.delete(table);
  }
}
