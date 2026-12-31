import 'dart:convert';

import 'package:sqflite/sqflite.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/data_sync/sync_enqueuer.dart';
import 'package:totals/services/data_sync/sync_models.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/paired_sms.dart';

class AccountRepository {
  final ProfileRepository _profileRepo = ProfileRepository();

  Future<int?> _getActiveProfileId() async {
    return await _profileRepo.getActiveProfileId();
  }

  Future<void> _ensureCashAccount(Database db, int? profileId) async {
    final whereParts = <String>[
      'bank = ?',
      'accountNumber = ?',
    ];
    final whereArgs = <dynamic>[
      CashConstants.bankId,
      CashConstants.defaultAccountNumber,
    ];
    if (profileId != null) {
      whereParts.add('profileId = ?');
      whereArgs.add(profileId);
    }

    final existing = await db.query(
      'accounts',
      where: whereParts.join(' AND '),
      whereArgs: whereArgs,
      limit: 1,
    );
    if (existing.isNotEmpty) return;

    await db.insert(
      'accounts',
      {
        'accountNumber': CashConstants.defaultAccountNumber,
        'bank': CashConstants.bankId,
        'balance': 0.0,
        'accountHolderName': CashConstants.defaultAccountHolderName,
        'settledBalance': 0.0,
        'pendingCredit': 0.0,
        'includeInTotals': 0,
        'isDefault': 1,
        if (profileId != null) 'profileId': profileId,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Of the active profile, unless [profileId] is another one.
  Future<List<Account>> getAccounts({int? profileId}) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = profileId ?? await _getActiveProfileId();
    await _ensureCashAccount(db, activeProfileId);

    final List<Map<String, dynamic>> maps = activeProfileId != null
        ? await db.query(
            'accounts',
            where: 'profileId = ?',
            whereArgs: [activeProfileId],
          )
        : await db.query('accounts');

    return maps.map((map) {
      return Account.fromJson({
        'accountNumber': map['accountNumber'],
        'bank': map['bank'],
        'balance': map['balance'],
        'accountHolderName': map['accountHolderName'],
        'settledBalance': map['settledBalance'],
        'pendingCredit': map['pendingCredit'],
        'profileId': map['profileId'],
        'smsSubscriptionId': map['smsSubscriptionId'],
        'includeInTotals': map['includeInTotals'],
        'isDormant': map['isDormant'],
        'isDefault': map['isDefault'],
      });
    }).toList();
  }

  /// Deleting a profile leaves its accounts and payments in the database,
  /// where nobody sees them. They don't count.
  static const String _hasProfile =
      '(profileId IS NULL OR profileId IN (SELECT id FROM profiles))';

  /// Every bank any profile has an account at. What was taught is shared by
  /// all profiles, so it has to last as long as one of them needs it.
  Future<Set<int>> bankIdsOfAllProfiles() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT bank FROM accounts WHERE $_hasProfile',
    );
    return {for (final row in rows) (row['bank'] as num).toInt()};
  }

  /// The accounts at [bank] of every profile on this phone.
  Future<List<({String number, int? profileId})>> numbersAt(int bank) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'accounts',
      columns: const <String>['accountNumber', 'profileId'],
      where: 'bank = ? AND $_hasProfile',
      whereArgs: <Object?>[bank],
    );
    return [
      for (final row in rows)
        (
          number: row['accountNumber'] as String,
          profileId: (row['profileId'] as num?)?.toInt(),
        ),
    ];
  }

  /// Whether another profile has the account [accountNumber]. An account can
  /// only be in one: added here, it would be gone there, and its payments
  /// would have no account.
  Future<bool> isInAnotherProfile(String accountNumber, int bank) async {
    final activeProfileId = await _getActiveProfileId();
    if (activeProfileId == null) return false;
    final bankInfo = await _bank(bank);
    return (await numbersAt(bank)).any((account) =>
        account.profileId != null &&
        account.profileId != activeProfileId &&
        isSameAccount(bankInfo, account.number, accountNumber));
  }

  /// Before the account [accountNumber] is added: what a deleted profile left
  /// of it goes, since a number can be there only once. With [withPayments] its
  /// payments come along. Left behind, their transaction numbers would keep the
  /// same ones from coming in from the SMS.
  Future<void> takeOverFromDeletedProfile(
    String accountNumber,
    int bank, {
    required bool withPayments,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final bankInfo = await _bank(bank);
    final profileId = await _getActiveProfileId();
    await db.transaction((txn) async {
      for (final row in await txn.query(
        'accounts',
        columns: const <String>['id', 'accountNumber'],
        where: 'bank = ? AND NOT $_hasProfile',
        whereArgs: <Object?>[bank],
      )) {
        final number = row['accountNumber'] as String;
        if (!isSameAccount(bankInfo, number, accountNumber)) continue;
        await txn.delete(
          'accounts',
          where: 'id = ?',
          whereArgs: <Object?>[row['id']],
        );
      }
      if (!withPayments) return;

      Future<List<Map<String, Object?>>> paymentsOf(
        String whose, [
        int? profileId,
      ]) =>
          txn.query(
            'transactions',
            columns: const <String>[
              'id', 'profileId', 'ownerAccountNumber', 'sourceFingerprint', //
              'time',
            ],
            where: 'bankId = ? AND $whose',
            whereArgs: <Object?>[bank, if (profileId != null) profileId],
            orderBy: 'time, id',
          );
      final isIts = <String?, bool>{null: true};
      bool belongs(Map<String, Object?> row) {
        final number = row['ownerAccountNumber'] as String?;
        return isIts[number] ??=
            isSameAccount(bankInfo, number!, accountNumber);
      }

      final left = [
        for (final row in await paymentsOf('NOT $_hasProfile'))
          if (belongs(row)) row,
      ];
      final here = profileId == null || left.isEmpty
          ? const <Map<String, Object?>>[]
          : await paymentsOf('profileId = ?', profileId);
      final coming = _notHereYet(left, here);
      for (final hasNumber in const [true, false]) {
        final ids = [
          for (final row in coming)
            if ((row['ownerAccountNumber'] != null) == hasNumber) row['id'],
        ];
        // An older SQLite takes 999 at a time.
        for (var start = 0; start < ids.length; start += 500) {
          final some = ids.skip(start).take(500).toList();
          await txn.update(
            'transactions',
            <String, Object?>{
              'profileId': profileId,
              // Without one, it is on no account: the bank greets somebody with
              // another name than the one typed there. It shows up by its
              // account number, or under the bank, and that stays.
              if (hasNumber) 'ownerAccountNumber': accountNumber,
            },
            where: 'id IN (${List.filled(some.length, '?').join(', ')})',
            whereArgs: some,
          );
        }
      }
    });
  }

  /// Which of the payments that are [left] from deleted profiles aren't [here].
  /// One can be there twice: the import for another account of the bank brought
  /// it in again, here or in a profile that is gone as well. The same words
  /// twice in one profile are two payments.
  static List<Map<String, Object?>> _notHereYet(
    List<Map<String, Object?>> left,
    List<Map<String, Object?>> here,
  ) {
    DateTime? at(Map<String, Object?> row) =>
        DateTime.tryParse(row['time'] as String? ?? '');
    final byWords = <Object, List<Map<String, Object?>>>{};
    void add(Map<String, Object?> row) {
      if (row['sourceFingerprint'] case final words?) {
        byWords.putIfAbsent(words, () => []).add(row);
      }
    }

    here.forEach(add);
    // Each one stands for one of another profile, not for several.
    final taken = <(Object?, Object?)>{};
    final coming = <Map<String, Object?>>[];
    for (final row in left) {
      final profile = row['profileId'];
      final same = (byWords[row['sourceFingerprint']] ?? const []).where(
        (other) =>
            other['profileId'] != profile &&
            !taken.contains((other['id'], profile)) &&
            isSameSmsTime(at(other), at(row)),
      );
      if (same.isEmpty) {
        coming.add(row);
        add(row);
      } else {
        taken.add((same.first['id'], profile));
      }
    }
    return coming;
  }

  /// With [onlyIfThere] it only updates: for a balance that was worked out
  /// for an account that may be gone by now, or have its whole number.
  Future<void> saveAccount(Account account, {bool onlyIfThere = false}) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();

    // Use account's profileId if provided, otherwise use active profile
    final profileId = account.profileId ?? activeProfileId;

    final existing = await db.query(
      'accounts',
      where: 'accountNumber = ? AND bank = ?',
      whereArgs: [account.accountNumber, account.bank],
      limit: 1,
    );
    if (existing.isEmpty && onlyIfThere) return;
    final bankWhere = <String>['bank = ?'];
    final bankWhereArgs = <Object?>[account.bank];
    if (profileId != null) {
      bankWhere.add('profileId = ?');
      bankWhereArgs.add(profileId);
    } else {
      bankWhere.add('profileId IS NULL');
    }
    final existingBankAccounts = await db.query(
      'accounts',
      columns: const <String>['id'],
      where: bankWhere.join(' AND '),
      whereArgs: bankWhereArgs,
      limit: 1,
    );
    final data = <String, Object?>{
      'accountNumber': account.accountNumber,
      'bank': account.bank,
      'balance': account.balance,
      'accountHolderName': account.accountHolderName,
      'settledBalance': account.settledBalance,
      'pendingCredit': account.pendingCredit,
      'profileId': profileId,
      'smsSubscriptionId': account.smsSubscriptionId ??
          (existing.isEmpty ? null : existing.first['smsSubscriptionId']),
      // Balance refreshes and other legacy callers should never reset the
      // user's account preferences. Those are changed only through
      // updateAccountPreferences below.
      'includeInTotals': existing.isEmpty
          ? (account.includeInTotals ? 1 : 0)
          : existing.first['includeInTotals'],
      'isDormant': existing.isEmpty
          ? (account.isDormant ? 1 : 0)
          : existing.first['isDormant'],
      'isDefault': existing.isEmpty
          ? (existingBankAccounts.isEmpty ? 1 : 0)
          : existing.first['isDefault'],
    };

    if (existing.isEmpty) {
      await db.insert('accounts', data);
    } else {
      await db.update(
        'accounts',
        data,
        where: 'id = ?',
        whereArgs: [existing.first['id']],
      );
    }

    await SyncEnqueuer.instance.onEntityWritten(
      entity: SyncEntity.accounts,
      entityRef: '${account.accountNumber}|${account.bank}',
      op: SyncOp.upsert,
      row: {
        'accountNumber': account.accountNumber,
        'bank': account.bank,
        'profileId': profileId,
        'includeInTotals': data['includeInTotals'],
        'isDormant': data['isDormant'],
        'isDefault': data['isDefault'],
      },
    );
  }

  Future<void> saveAllAccounts(List<Account> accounts) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final batch = db.batch();
    final syncRecords = <MapEntry<String, Map<String, dynamic>>>[];
    final existingRows = await db.query(
      'accounts',
      columns: const <String>['bank', 'profileId', 'isDefault'],
    );
    String bankProfileKey(int bank, int? profileId) =>
        '$bank|${profileId ?? ''}';
    final banksWithAccounts = existingRows
        .map((row) => bankProfileKey(
              (row['bank'] as num).toInt(),
              (row['profileId'] as num?)?.toInt(),
            ))
        .toSet();
    final banksWithDefaults = existingRows
        .where((row) => row['isDefault'] == 1)
        .map((row) => bankProfileKey(
              (row['bank'] as num).toInt(),
              (row['profileId'] as num?)?.toInt(),
            ))
        .toSet();
    final preferredImportedDefaults = <String, String>{};
    for (final account in accounts) {
      final profileId = account.profileId ?? activeProfileId;
      final key = bankProfileKey(account.bank, profileId);
      final current = preferredImportedDefaults[key];
      if (current == null || account.isDefault) {
        preferredImportedDefaults[key] = account.accountNumber;
      }
    }

    for (var account in accounts) {
      // Use account's profileId if provided, otherwise use active profile
      final profileId = account.profileId ?? activeProfileId;
      final bankKey = bankProfileKey(account.bank, profileId);
      final canChooseImportedDefault = !banksWithAccounts.contains(bankKey) &&
          !banksWithDefaults.contains(bankKey);
      final isDefault = canChooseImportedDefault &&
          preferredImportedDefaults[bankKey] == account.accountNumber;
      if (isDefault) banksWithDefaults.add(bankKey);

      batch.insert(
        'accounts',
        {
          'accountNumber': account.accountNumber,
          'bank': account.bank,
          'balance': account.balance,
          'accountHolderName': account.accountHolderName,
          'settledBalance': account.settledBalance,
          'pendingCredit': account.pendingCredit,
          'profileId': profileId,
          'smsSubscriptionId': account.smsSubscriptionId,
          'includeInTotals': account.includeInTotals ? 1 : 0,
          'isDormant': account.isDormant ? 1 : 0,
          'isDefault': isDefault ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

      syncRecords.add(MapEntry('${account.accountNumber}|${account.bank}', {
        'accountNumber': account.accountNumber,
        'bank': account.bank,
        'profileId': profileId,
        'includeInTotals': account.includeInTotals ? 1 : 0,
        'isDormant': account.isDormant ? 1 : 0,
        'isDefault': isDefault ? 1 : 0,
      }));
    }

    await batch.commit(noResult: true);

    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.accounts,
      records: syncRecords,
    );
  }

  Future<bool> accountExists(String accountNumber, int bank) async =>
      await accountWithNumber(accountNumber, bank) != null;

  /// The user's account that [accountNumber] is a number of, also when one of
  /// the two is written the way an SMS shows it, see [isSameAccount].
  Future<Account?> accountWithNumber(String accountNumber, int bank) async {
    final accounts = [
      for (final account in await getAccounts())
        if (account.bank == bank) account,
    ];
    final bankInfo = await _bank(bank);
    // The very same number first: "5678" fits another account too.
    for (final account in accounts) {
      if (registeredAccountNumbersMatch(
        bankInfo,
        account.accountNumber,
        accountNumber,
      )) {
        return account;
      }
    }
    return accounts
        .where((account) =>
            isSameAccount(bankInfo, account.accountNumber, accountNumber))
        .firstOrNull;
  }

  /// Whether an account has this very number, in any profile. Only one can.
  Future<bool> isNumberTaken(String accountNumber, int bank) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'accounts',
      columns: const <String>['id'],
      where: 'bank = ? AND accountNumber = ? AND $_hasProfile',
      whereArgs: <Object?>[bank, accountNumber.trim()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<Bank> _bank(int id) async =>
      (await BankConfigService().getBanks(allowRemoteFetch: false))
          .where((bank) => bank.id == id)
          .firstOrNull ??
      BankConfigService.bankOrPlaceholder(id);

  /// Gives the account that is kept as [number] its [wholeNumber], everywhere
  /// the number is kept: the account itself, with its preferences and what
  /// follows it by a trigger, the payments on it and the Data Sync rules
  /// about it. One step, so the app can be closed at any moment. Returns
  /// false when there's no such account, or another one has [wholeNumber].
  Future<bool> completeAccountNumber({
    required int bank,
    required String number,
    required String wholeNumber,
    String? accountHolderName,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final bankInfo = await _bank(bank);
    final to = wholeNumber.trim();
    final isDone = await db.transaction((txn) async {
      await txn.delete(
        'accounts',
        where: 'bank = ? AND accountNumber = ? AND NOT $_hasProfile',
        whereArgs: <Object?>[bank, to],
      );
      final rows = await txn.query(
        'accounts',
        columns: const <String>['id', 'accountNumber'],
        where: 'bank = ? AND accountNumber IN (?, ?)',
        whereArgs: <Object?>[bank, number, to],
      );
      if (rows.length != 1 || rows.single['accountNumber'] != number) {
        return false;
      }
      await txn.update(
        'accounts',
        <String, Object?>{
          'accountNumber': to,
          if (accountHolderName != null) 'accountHolderName': accountHolderName,
        },
        where: 'id = ?',
        whereArgs: <Object?>[rows.single['id']],
      );
      await _movePayments(txn, bankInfo, from: number, to: to);
      await txn.rawUpdate(
        'UPDATE sync_rules SET filterJson = REPLACE(filterJson, ?, ?) '
        'WHERE filterJson IS NOT NULL',
        <Object?>[jsonEncode('$number|$bank'), jsonEncode('$to|$bank')],
      );
      return true;
    });
    if (isDone) await _syncCompletedAccount(db, bank, number, to);
    return isDone;
  }

  /// Once more for the payments: an import that was at work during
  /// [completeAccountNumber] still saved some under the old number.
  Future<void> movePaymentsToWholeNumber({
    required int bank,
    required String number,
    required String wholeNumber,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final bankInfo = await _bank(bank);
    await db.transaction(
      (txn) =>
          _movePayments(txn, bankInfo, from: number, to: wholeNumber.trim()),
    );
  }

  static Future<void> _movePayments(
    DatabaseExecutor txn,
    Bank bank, {
    required String from,
    required String to,
  }) async {
    final owners = await txn.query(
      'transactions',
      distinct: true,
      columns: const <String>['ownerAccountNumber'],
      where: 'bankId = ? AND ownerAccountNumber IS NOT NULL',
      whereArgs: <Object?>[bank.id],
    );
    for (final row in owners) {
      final owner = row['ownerAccountNumber'];
      if (owner is! String ||
          owner == to ||
          !registeredAccountNumbersMatch(bank, owner, from)) {
        continue;
      }
      await txn.update(
        'transactions',
        <String, Object?>{'ownerAccountNumber': to},
        where: 'bankId = ? AND ownerAccountNumber = ?',
        whereArgs: <Object?>[bank.id, owner],
      );
    }
    // What an SMS showed stays as it is. A payment typed in by hand got the
    // number of the account.
    await txn.update(
      'transactions',
      <String, Object?>{'accountNumber': to},
      where: 'bankId = ? AND accountNumber = ? AND sourceType IS NULL '
          'AND substr(reference, 1, ?) = ?',
      whereArgs: <Object?>[
        bank.id,
        from,
        manualBankReferencePrefix.length,
        manualBankReferencePrefix,
      ],
    );
  }

  /// For Data Sync the account under its old number is gone, and there's one
  /// under the new number with the same payments.
  Future<void> _syncCompletedAccount(
    Database db,
    int bank,
    String from,
    String to,
  ) async {
    if (!await DataSyncSettingsService.readEnabledFromPrefs()) return;
    await SyncEnqueuer.instance.onEntityWritten(
      entity: SyncEntity.accounts,
      entityRef: '$from|$bank',
      op: SyncOp.delete,
      deleteSnapshot: {'accountNumber': from, 'bank': bank},
    );
    final accounts = await db.query(
      'accounts',
      where: 'bank = ? AND accountNumber = ?',
      whereArgs: <Object?>[bank, to],
    );
    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.accounts,
      records: [for (final row in accounts) MapEntry('$to|$bank', row)],
    );
    final payments = await db.query(
      'transactions',
      where: 'bankId = ? AND ownerAccountNumber = ?',
      whereArgs: <Object?>[bank, to],
    );
    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.transactions,
      records: [
        for (final row in payments)
          MapEntry(
            row['reference'].toString(),
            Map<String, dynamic>.from(row)..remove('sourceSubscriptionId'),
          ),
      ],
    );
  }

  Future<bool> updateAccountPreferences({
    required String accountNumber,
    required int bank,
    bool? includeInTotals,
    bool? isDormant,
  }) async {
    if (includeInTotals == null && isDormant == null) return false;

    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final values = <String, Object?>{
      if (includeInTotals != null) 'includeInTotals': includeInTotals ? 1 : 0,
      if (isDormant != null) 'isDormant': isDormant ? 1 : 0,
    };
    if (isDormant == true) values['includeInTotals'] = 0;
    final where = <String>['accountNumber = ?', 'bank = ?'];
    final whereArgs = <Object?>[accountNumber, bank];
    if (activeProfileId != null) {
      where.add('profileId = ?');
      whereArgs.add(activeProfileId);
    }

    final changed = await db.update(
      'accounts',
      values,
      where: where.join(' AND '),
      whereArgs: whereArgs,
    );
    if (changed == 0) return false;

    await SyncEnqueuer.instance.onEntityWritten(
      entity: SyncEntity.accounts,
      entityRef: '$accountNumber|$bank',
      op: SyncOp.upsert,
      row: {
        'accountNumber': accountNumber,
        'bank': bank,
        if (activeProfileId != null) 'profileId': activeProfileId,
        ...values,
      },
    );
    return true;
  }

  Future<bool> setDefaultAccount({
    required String accountNumber,
    required int bank,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final where = <String>['bank = ?'];
    final whereArgs = <Object?>[bank];
    if (activeProfileId != null) {
      where.add('profileId = ?');
      whereArgs.add(activeProfileId);
    } else {
      where.add('profileId IS NULL');
    }

    final rows = await db.query(
      'accounts',
      columns: const <String>['accountNumber'],
      where: where.join(' AND '),
      whereArgs: whereArgs,
    );
    if (!rows.any((row) => row['accountNumber'] == accountNumber)) {
      return false;
    }

    await db.transaction((txn) async {
      await txn.update(
        'accounts',
        const <String, Object?>{'isDefault': 0},
        where: where.join(' AND '),
        whereArgs: whereArgs,
      );
      await txn.update(
        'accounts',
        const <String, Object?>{'isDefault': 1},
        where: '${where.join(' AND ')} AND accountNumber = ?',
        whereArgs: <Object?>[...whereArgs, accountNumber],
      );
    });

    await SyncEnqueuer.instance.onManyWritten(
      entity: SyncEntity.accounts,
      records: rows.map((row) {
        final number = row['accountNumber'].toString();
        return MapEntry('$number|$bank', <String, dynamic>{
          'accountNumber': number,
          'bank': bank,
          if (activeProfileId != null) 'profileId': activeProfileId,
          'isDefault': number == accountNumber ? 1 : 0,
        });
      }).toList(growable: false),
    );
    return true;
  }

  /// Stores a learned device-local SMS subscription mapping without replacing
  /// the account row or its user-entered name/number.
  Future<bool> bindSmsSubscription({
    required String accountNumber,
    required int bank,
    required int subscriptionId,
  }) async {
    if (subscriptionId < 0) return false;
    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final conflictWhere = <String>['bank = ?', 'smsSubscriptionId = ?'];
    final conflictArgs = <Object?>[bank, subscriptionId];
    if (activeProfileId != null) {
      conflictWhere.add('profileId = ?');
      conflictArgs.add(activeProfileId);
    }
    final conflicts = await db.query(
      'accounts',
      columns: ['accountNumber'],
      where: conflictWhere.join(' AND '),
      whereArgs: conflictArgs,
    );
    if (conflicts.any((row) => row['accountNumber'] != accountNumber)) {
      return false;
    }

    final where = <String>['accountNumber = ?', 'bank = ?'];
    final args = <Object?>[accountNumber, bank];
    if (activeProfileId != null) {
      where.add('profileId = ?');
      args.add(activeProfileId);
    }
    final changed = await db.update(
      'accounts',
      {'smsSubscriptionId': subscriptionId},
      where: where.join(' AND '),
      whereArgs: args,
    );
    return changed > 0;
  }

  Future<void> clearAll() async {
    final db = await DatabaseHelper.instance.database;
    await db.delete('accounts');
  }

  Future<void> clearBanks(Set<int> bankIds) async {
    if (bankIds.isEmpty) return;

    final db = await DatabaseHelper.instance.database;
    final ids = bankIds.toList(growable: false);
    final placeholders = List.filled(ids.length, '?').join(', ');
    await db.delete(
      'accounts',
      where: 'bank IN ($placeholders)',
      whereArgs: ids,
    );
  }

  Future<void> deleteAccount(String accountNumber, int bank) async {
    await SyncEnqueuer.instance.onEntityWritten(
      entity: SyncEntity.accounts,
      entityRef: '$accountNumber|$bank',
      op: SyncOp.delete,
      deleteSnapshot: {'accountNumber': accountNumber, 'bank': bank},
    );

    final db = await DatabaseHelper.instance.database;
    final activeProfileId = await _getActiveProfileId();
    final bankAccountWhere = <String>['bank = ?'];
    final bankAccountArgs = <Object?>[bank];
    if (activeProfileId != null) {
      bankAccountWhere.add('profileId = ?');
      bankAccountArgs.add(activeProfileId);
    } else {
      bankAccountWhere.add('profileId IS NULL');
    }
    final bankAccountRows = await db.query(
      'accounts',
      columns: const <String>['accountNumber'],
      where: bankAccountWhere.join(' AND '),
      whereArgs: bankAccountArgs,
    );
    final isDeletingFinalAccount = bankAccountRows.length == 1 &&
        bankAccountRows.single['accountNumber'] == accountNumber;
    final accountDeleteWhere = <String>[
      'accountNumber = ?',
      'bank = ?',
      if (activeProfileId != null) 'profileId = ?' else 'profileId IS NULL',
    ];
    final accountDeleteArgs = <Object?>[
      accountNumber,
      bank,
      if (activeProfileId != null) activeProfileId,
    ];

    if (bank == CashConstants.bankId) {
      final transactionRepo = TransactionRepository();
      await transactionRepo.deleteTransactionsByAccount(accountNumber, bank);
      await db.delete(
        'accounts',
        where: accountDeleteWhere.join(' AND '),
        whereArgs: accountDeleteArgs,
      );
      await _ensureDefaultAccountForBank(db, bank, activeProfileId);
      return;
    }

    final transactionRepo = TransactionRepository();
    if (isDeletingFinalAccount) {
      await transactionRepo.deleteTransactionsByBank(bank);
    } else {
      // With other accounts still registered, remove only rows belonging to
      // this owner and preserve the shared Other-transactions bucket.
      await transactionRepo.deleteTransactionsByAccount(accountNumber, bank);
    }

    // Finally, delete the account itself
    await db.delete(
      'accounts',
      where: accountDeleteWhere.join(' AND '),
      whereArgs: accountDeleteArgs,
    );
    await _ensureDefaultAccountForBank(db, bank, activeProfileId);
  }

  Future<void> _ensureDefaultAccountForBank(
    Database db,
    int bank,
    int? profileId,
  ) async {
    final where = <String>['bank = ?'];
    final args = <Object?>[bank];
    if (profileId != null) {
      where.add('profileId = ?');
      args.add(profileId);
    } else {
      where.add('profileId IS NULL');
    }
    final rows = await db.query(
      'accounts',
      columns: const <String>['id', 'accountNumber', 'isDefault'],
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'id ASC',
    );
    if (rows.isEmpty || rows.any((row) => row['isDefault'] == 1)) return;
    await db.update(
      'accounts',
      const <String, Object?>{'isDefault': 1},
      where: 'id = ?',
      whereArgs: <Object?>[rows.first['id']],
    );
    final promotedNumber = rows.first['accountNumber']?.toString();
    if (promotedNumber != null && promotedNumber.isNotEmpty) {
      await SyncEnqueuer.instance.onEntityWritten(
        entity: SyncEntity.accounts,
        entityRef: '$promotedNumber|$bank',
        op: SyncOp.upsert,
        row: <String, dynamic>{
          'accountNumber': promotedNumber,
          'bank': bank,
          if (profileId != null) 'profileId': profileId,
          'isDefault': 1,
        },
      );
    }
  }
}
