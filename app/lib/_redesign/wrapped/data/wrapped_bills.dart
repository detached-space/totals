import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/shared_expense_group.dart';

import 'wrapped_year.dart';

/// Read only the device's existing cache. The repository's getGroups repairs
/// rows, and myPublicKey can create a new identity on a phone without one.
Future<List<WrappedBill>> readWrappedBills(DateTime first, DateTime today,
    {FlutterSecureStorage storage = const FlutterSecureStorage()}) async {
  final db = await DatabaseHelper.instance.database;
  // These rows are device-wide. There is no way to assign them to a profile.
  final rows = await db.rawQuery('''
    SELECT payload FROM shared_expense_groups
    WHERE (SELECT COUNT(*) FROM profiles) <= 1
  ''');
  if (rows.isEmpty) return const [];
  final me = await storage.read(key: 'shared_expense_device_public_key');
  if (me == null || me.isEmpty) return const [];
  final payloads = [for (final row in rows) row['payload'] as String];
  return compute(_bills, (payloads, me, first, today));
}

List<WrappedBill> _bills((List<String>, String, DateTime, DateTime) input) {
  final (payloads, me, first, today) = input;
  final start = DateTime.utc(first.year, first.month, first.day);
  final end = DateTime(today.year, today.month, today.day + 1);
  final friends = <String, String>{};
  final bills = <(int, WrappedBill)>[];
  for (final payload in payloads) {
    final group = SharedExpenseGroup.fromJson(jsonDecode(payload));
    if (group.id.isEmpty || !group.hasGroupKey) continue;
    final latest = <String, SharedExpense>{};
    for (final expense in group.expenses) {
      if (expense.id.isEmpty) continue;
      final old = latest[expense.id];
      if (old == null ||
          (expense.revisedAt ?? expense.timestamp) >
              (old.revisedAt ?? old.timestamp)) {
        latest[expense.id] = expense;
      }
    }
    for (final expense in latest.values) {
      if (expense.deleted ||
          expense.kind != 'expense' ||
          expense.currency.trim().toUpperCase() != 'ETB' ||
          !expense.amount.isFinite ||
          expense.amount <= 0 ||
          expense.paidBy.isEmpty ||
          !expense.splitAmong.contains(me)) {
        continue;
      }
      final date = DateTime.fromMillisecondsSinceEpoch(expense.timestamp);
      if (date.year != first.year || !date.isBefore(end)) {
        continue;
      }
      // The detail page counts the split, and balances divide by its size.
      final participants = expense.splitAmong.toSet();
      if (participants.length < 2 ||
          participants.contains('') ||
          participants.length != expense.splitAmong.length) {
        continue;
      }
      final day = DateTime.utc(date.year, date.month, date.day)
          .difference(start)
          .inDays;
      final bill = WrappedBill(
        day: day,
        birr: expense.amount,
        mine: expense.amount / participants.length,
        others: {
          for (final key in participants)
            if (key != me) friends.putIfAbsent(key, () => '${friends.length}'),
        },
      );
      bills.add((expense.timestamp, bill));
    }
  }
  if (bills.length < 3) return const [];
  bills.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final entry in bills) entry.$2];
}
