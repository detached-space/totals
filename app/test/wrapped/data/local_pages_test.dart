import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/_redesign/screens/home_page.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_season.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year_source.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_covers.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_entry.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_payments.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_preview.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/shared_expense_group.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';

import '../player/fixture.dart' show phone, host;
import 'memory_database.dart';

const _publicKey = 'shared_expense_device_public_key';

class _NoDisk extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => null;
}

class _Locked implements FlutterSecureStorage {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('Locked');
}

class _StalledStorage implements FlutterSecureStorage {
  final response = Completer<String?>();
  bool requested = false;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #read) {
      requested = true;
      return response.future;
    }
    throw StateError('Only read is supported');
  }
}

class _MissingMap extends CachingAssetBundle {
  int reads = 0;
  @override
  Future<ByteData> load(String key) async {
    reads++;
    throw StateError('No map');
  }
}

SharedExpense _bill(int id, int day,
        {double amount = 120,
        String paidBy = 'one',
        List<String> split = const ['me', 'one']}) =>
    SharedExpense(
      id: 'bill$id',
      amount: amount,
      currency: 'ETB',
      reason: '',
      paidBy: paidBy,
      splitAmong: split,
      timestamp: DateTime(2026, 1, 1 + day, 12).millisecondsSinceEpoch,
    );

Map<String, Object> _spot(int i, int area, {String? name}) {
  final (latitude, longitude) = const [
    (8.997, 38.787),
    (9.033, 38.842),
    (7.0493053, 38.4762902),
  ][area];
  return {
    'transactionReference': 'p$i',
    'profileId': 1,
    'latitude': latitude,
    'longitude': longitude,
    'capturedAt': DateTime(2027).toIso8601String(),
    if (name != null) 'placeName': name,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late TransactionProvider provider;
  late WrappedYearSource source;
  late Map<String, int> ids;

  setUpAll(() {
    dotenv.loadFromString(
        envString: 'SHARED_EXPENSES_URL=https://example.invalid');
    sqfliteFfiInit();
    databaseFactory = WrappedMemoryFactory();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'active_profile_id': 1});
    FlutterSecureStorage.setMockInitialValues({_publicKey: 'me'});
    DataSyncSettingsService.cachedEnabled = false;
    db = await DatabaseHelper.instance.database;
    addTearDown(DatabaseHelper.instance.close);
    ids = {
      for (final c in await db.query('categories'))
        if (c['builtInKey'] is String)
          c['builtInKey'] as String: c['id'] as int,
    };
    await db.insert('banks', {
      'id': 1,
      'name': 'Example',
      'shortName': 'Ex',
      'codes': '["Ex"]',
      'image': '',
    });
    for (final number in ['11112345', '22228765']) {
      await db.insert('accounts', {
        'accountNumber': number,
        'bank': 1,
        'profileId': 1,
        'accountHolderName': 'Liya Selam',
      });
    }
    provider = TransactionProvider();
    addTearDown(provider.dispose);
    source = WrappedYearSource(provider,
        now: () => DateTime(2027), config: const WrappedSwitch());
  });

  Future<void> saveGroup(List<SharedExpense> bills,
      {String id = 'group',
      SharedExpenseGroupStatus status = SharedExpenseGroupStatus.ready}) async {
    final group = SharedExpenseGroup(
        id: id,
        name: '',
        myDisplayName: '',
        createdAt: DateTime(2025),
        status: status,
        members: const [],
        approvedMemberKeys: const {},
        expenses: bills);
    await db.insert(
        'shared_expense_groups',
        {
          'id': id,
          'payload': jsonEncode(group.toJson()),
          'createdAt': '2025-01-01',
          'updatedAt': '2026-01-01',
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> seed(
      {int start = 0, bool large = false, int year = 2026}) async {
    final count = large ? 5986 : 60;
    final batch = db.batch();
    final date = DateTime(2026, 1, 1 + start).toIso8601String();
    for (var i = 0; i < count; i++) {
      final day = i % 365;
      final number = i.isEven ? '11112345' : '22228765';
      final category = large && (i == 1 || i == 2)
          ? 'expense_loan'
          : ['expense_rent', 'expense_utilities', 'expense_groceries'][i % 3];
      final person = [
        'Hana Tesfaye',
        'Bini Girma',
        'Marta Tadesse',
        'Sara Bekele',
        'Dawit Gebre'
      ][i % 5];
      batch.insert('transactions', {
        'reference': 'p$i',
        'profileId': 1,
        'bankId': 1,
        'accountNumber': number,
        'ownerAccountNumber': number,
        'ownerAssignmentSource': 'manual',
        'time': DateTime(year, 1, 1 + start + day, 7 + i ~/ 365, i % 60)
            .toIso8601String(),
        'type': 'DEBIT',
        'amount': large && i == 0 ? 90000 : 100 + i % 5,
        'serviceCharge': 1,
        'vat': .15,
        'categoryId': ids[category],
        'receiver': person,
        'sourceType': 'sms',
      });
      if (large) {
        batch.insert(
            'transaction_locations', _spot(i, i % 3, name: 'Spot ${i % 40}'));
        batch.insert('transaction_source_sms', {
          'transactionReference': 'p$i',
          'body': 'Transfer sent to $person',
        });
      }
    }
    if (large) {
      for (var month = 1; month <= 12; month++) {
        batch.insert('transactions', {
          'reference': 'pay$month',
          'profileId': 1,
          'bankId': 1,
          'accountNumber': '11112345',
          'type': 'CREDIT',
          'amount': 65000,
          'time': DateTime(2026, month, 1, 7).toIso8601String(),
          'categoryId': ids['income_salary'],
        });
      }
      for (final i in [1, 2]) {
        batch.insert('loan_debt_entries', {
          'transactionReference': 'p$i',
          'personName': 'Friend',
          'direction': 'lent',
          'createdAt': date,
          'updatedAt': date,
        });
        batch.insert('transactions', {
          'reference': 'paid$i',
          'profileId': 1,
          'bankId': 1,
          'type': 'CREDIT',
          'amount': 100 + i,
          'time': DateTime(2026, 6, i, 12).toIso8601String(),
          'categoryId': ids['income_repayment'],
        });
        batch.insert('loan_debt_repayments', {
          'loanDebtTransactionReference': 'p$i',
          'repaymentTransactionReference': 'paid$i',
          'appliedAmount': 100 + i,
          'createdAt': date,
          'updatedAt': date,
        });
      }
    }
    await batch.commit(noResult: true);
    // Home loads the provider before Wrapped reads the local group cache.
    await provider.ensureDataLoaded();
  }

  Future<void> spots(int count, {int areas = 3, bool named = false}) async {
    final batch = db.batch();
    for (var i = 0; i < count; i++) {
      batch.insert('transaction_locations',
          _spot(i, i % areas, name: named ? 'Shop $i' : null),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  testWidgets('Home shows the seasonal entry on the first loaded frame',
      (tester) async {
    phone(tester);
    final now = DateTime.now();
    final season = WrappedSeason(today: now, preview: wrappedPreview());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_language', 'en');
    await prefs.setString(
        'wrapped.checked', now.toIso8601String().split('T').first);
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _NoDisk();
    addTearDown(() => PathProviderPlatform.instance = paths);
    final warming = WrappedEntry.preload(provider);
    await tester.runAsync(() => seed(year: season.year));
    await warming;
    expect(provider.hasCompleteTotals, isTrue);
    expect(provider.wrappedHome?.eligible, season.showOnHome ? true : null);
    await tester.pumpWidget(ChangeNotifierProvider<TransactionProvider>.value(
        value: provider, child: host(const RedesignHomePage(), zoom: .9)));
    final label = find.text('Your ${season.year} is ready');
    expect(label, season.showOnHome ? findsOneWidget : findsNothing);
    if (season.showOnHome) {
      final first = tester.getRect(find.byType(WrappedDoor));
      expect(first.height, greaterThan(0));
      final slot = WrappedCovers.shared.slot(1, season.year);
      Future<void> expectArtwork() async {
        // A pending zero-delay thumbnail slice need not schedule a frame.
        for (var frame = 0; slot.value == null && frame < 40; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(slot.value, isNotNull);
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byType(WrappedDoor)), first);
      }

      await expectArtwork();
      // A 10-digit Unix timestamp can also parse as a six-digit ISO year.
      final original = provider.wrappedHome!.stamp;
      await tester.runAsync(() async {
        final seconds =
            DateTime(season.year, 1, 60, 12).millisecondsSinceEpoch ~/ 1000;
        await db.update('transactions', {'time': '$seconds'},
            where: 'reference = ?', whereArgs: ['p59']);
        await provider.loadData();
      });
      expect(provider.wrappedHome!.stamp, original,
          reason: 'Moving a payment within the same day keeps the same cover');
      await tester.pump();
      expect(label, findsOneWidget);
      await tester.runAsync(() async {
        await db.delete('transactions');
        await provider.loadData();
      });
      await tester.pump();
      expect(provider.wrappedHome?.available, isFalse);
      expect(label, findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(slot.value, isNull);
      await tester.runAsync(() async {
        await seed(year: season.year);
        await provider.loadData();
      });
      await tester.pump();
      expect(label, findsOneWidget);
      await expectArtwork();
    }
    await tester.pumpWidget(const SizedBox());
    await WrappedCovers.shared.clear(1);
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('a cold provider never starts a group repair or a load from Wrapped',
      () async {
    expect(await source.load(2026), isNull);
    expect(provider.dataVersion, 0);
    expect(provider.isLoading, isFalse);
  });

  test('local places need three names and twenty different leaves', () async {
    await seed(start: 154);
    final missing = _MissingMap();
    final reader = WrappedYearSource(provider,
        now: () => DateTime(2027),
        config: const WrappedSwitch(),
        mapBundle: missing);
    expect((await reader.load(2026))!.places, isEmpty);
    expect(missing.reads, 0);
    await spots(19);
    expect((await source.load(2026))!.places, isEmpty);
    await spots(20, areas: 2);
    expect((await source.load(2026))!.places, isEmpty);
    await spots(20);
    final version = provider.dataVersion;
    final y = (await source.load(2026))!;
    expect(y.places.map((p) => p.name), ['Bole', 'Yeka', 'Hawassa']);
    expect(y.places.first.paid.keys, [0, 3, 6, 9, 12, 15, 18]);
    expect(y.places.first.paid[0], 100);
    expect(y.days.first.spent, closeTo(101.15, 1e-8));
    await db.update('transaction_locations', {'placeName': ' Tea '},
        where: 'transactionReference = ?', whereArgs: ['p0']);
    await db.update('transaction_locations', {'placeName': 'tea'},
        where: 'transactionReference = ?', whereArgs: ['p3']);
    final renamed = (await source.load(2026))!;
    expect(provider.dataVersion, version);
    expect(
        renamed.places.map((p) => p.name), ['Tea', 'Yeka', 'Hawassa', 'Bole']);
    expect(renamed.places.first.paid, {0: 100, 3: 103});
    expect(renamed.withoutNames().places.first.paid, y.places.first.paid);
    expect(renamed.withoutNames().places.map((p) => p.name),
        ['Bole', 'Yeka', 'Hawassa']);
    expect(renamed.withoutNames().people, isEmpty);
  });

  test('one name in different towns retains each visit after hiding names',
      () async {
    await seed();
    for (var i = 0; i < 20; i++) {
      await db.insert(
          'transaction_locations',
          _spot(
              i,
              i == 0
                  ? 0
                  : i < 18
                      ? 2
                      : 1,
              name: i < 18 ? 'Home' : 'Market'));
    }
    final y = (await source.load(2026))!;
    expect(y.places.map((p) => p.name), ['Home', 'Home', 'Market']);
    final hidden = y.withoutNames();
    expect(hidden.places.map((p) => p.name), ['Bole', 'Hawassa', 'Yeka']);
    expect(hidden.places.map((p) => p.paid.length), [1, 17, 2]);
    await db.update(
        'transaction_locations', {'latitude': 8.997, 'longitude': 38.787});
    for (var i = 0; i < 20; i++) {
      await db.update('transaction_locations', {'placeName': 'Shop ${i % 3}'},
          where: 'transactionReference = ?', whereArgs: ['p$i']);
    }
    final singleArea = (await source.load(2026))!;
    expect(singleArea.places, hasLength(3));
    expect(singleArea.withoutNames().places, isEmpty);
  });

  test('the date of the first mapped debit survives a late start and renames',
      () async {
    await seed(start: 254);
    await spots(20);
    final year = (await source.load(2026))!;
    expect(year.mappedSince, DateTime(2026, 9, 12));
    expect(year.withoutNames().mappedSince, year.mappedSince);
  });

  test('the mapped face value survives a full reimbursement', () async {
    await seed();
    await spots(20);
    final date = DateTime(2026, 1, 4).toIso8601String();
    await db.insert('transactions', {
      'reference': 'refund',
      'profileId': 1,
      'bankId': 1,
      'type': 'CREDIT',
      'time': date,
      'amount': 101.15,
    });
    await db.insert('reimbursement_allocations', {
      'expenseTransactionReference': 'p0',
      'reimbursementTransactionReference': 'refund',
      'appliedAmount': 101.15,
      'createdAt': date,
      'updatedAt': date,
    });
    await provider.loadData();
    final y = (await source.load(2026))!;
    expect(y.days.first.spent, 0);
    expect(y.places.first.paid[0], 100);
  });

  test('hours prefer the bank clock, then arrival, then the stored SMS time',
      () async {
    await seed();
    for (var i = 0; i < 60; i++) {
      final body = switch (i) {
        0 => 'Payment made on 1/1/26 at 11:59:57 PM.',
        1 => 'Transfer on 01-01-2026 at 12:00 AM.',
        2 => 'Payment dated 2026/01/03 00:01:12',
        3 => 'Transfer at 12:05 PM.',
        4 => 'Payment sent at 25:61.',
        5 => 'Payment sent.',
        _ => 'Payment sent at 8:07 PM.',
      };
      await db.insert('transaction_source_sms', {
        'transactionReference': 'p$i',
        'body': body,
        if (i != 5)
          'receivedAt':
              DateTime(2026, 1, i + 1, 0, 4).toUtc().toIso8601String(),
      });
    }
    final y = (await source.load(2026))!;
    expect([for (var i = 0; i < 7; i++) y.openedAt[i]],
        [1439, 0, 1, 725, 4, 425, 1207]);
    expect(y.peakLeaves, 54);
    expect(y.days.first.date, DateTime(2026));
  });

  test(
      'only one profile may see device bills, including before the first payment',
      () async {
    await seed(start: 154);
    await saveGroup([_bill(1, 0), _bill(2, 153), _bill(3, 154)]);
    for (var i = 1; i <= 2; i++) {
      await db.insert('profiles',
          {'id': i, 'name': 'Account $i', 'createdAt': '2025-01-01'},
          conflictAlgorithm: ConflictAlgorithm.ignore);
      final y = (await source.load(2026))!;
      if (i == 1) {
        expect(y.bills.map((b) => b.day), [-154, -1, 0]);
      } else {
        expect(y.bills, isEmpty);
      }
      expect(y.accounts, hasLength(2));
    }
    await db.delete('profiles', where: 'id = 2');
    expect((await source.load(2026))!.bills, hasLength(3));
  });

  test('currency filtering precedes the three-bill gate and follows edits',
      () async {
    await seed();
    final etb = [for (var i = 0; i < 3; i++) _bill(i, i)];
    final usd = _bill(4, 4).copyWith(currency: 'USD');
    await saveGroup([...etb.take(2), usd]);
    expect((await source.load(2026))!.bills, isEmpty);
    await saveGroup([...etb, usd]);
    final y = (await source.load(2026))!;
    expect(y.bills.map((b) => b.mine), [60, 60, 60]);
    await saveGroup([
      ...etb,
      etb.last.copyWith(currency: 'USD', revisedAt: etb.last.timestamp + 1)
    ]);
    expect((await source.load(2026))!.bills, isEmpty);
  });

  test('24 map names stay distinct and 25 merge by the English area', () async {
    await seed();
    await spots(24, named: true);
    expect((await source.load(2026))!.places, hasLength(24));
    await spots(25, named: true);
    final y = (await source.load(2026))!;
    expect(y.places.map((p) => p.name), ['Bole', 'Yeka', 'Hawassa']);
    expect(y.places.expand((p) => p.paid.keys), hasLength(25));
    await spots(25, areas: 2, named: true);
    expect((await source.load(2026))!.places, isEmpty);
  });

  test(
      'bills use current splits and timestamps, with no repair or key creation',
      () async {
    await seed(start: 154);
    final live = WrappedYearSource(provider,
        preview: true,
        now: () => DateTime(2026, 1, 214),
        config: const WrappedSwitch());
    final old = _bill(8, 156);
    final edited = old.copyWith(
        amount: 195,
        splitAmong: ['one', 'two', 'me'],
        revisedAt: old.timestamp + 1);
    final entries = [
      _bill(1, 154, paidBy: 'me'),
      _bill(2, 213),
      _bill(3, 158).copyWith(deleted: true),
      _bill(4, 159).copyWith(kind: 'settlement'),
      _bill(5, 160, paidBy: 'me', split: ['one', 'two']),
      _bill(6, 161, split: ['me']),
      _bill(7, 214),
      _bill(9, -1),
      _bill(10, 365),
      _bill(11, 153).copyWith(currency: 'USD'),
      _bill(12, 160, amount: 0),
    ];
    await saveGroup(entries);
    expect((await live.load(2026))!.bills, isEmpty);
    await saveGroup([edited, old], id: 'second');
    await saveGroup([_bill(14, 192)],
        id: 'ghost', status: SharedExpenseGroupStatus.localOnly);
    final rows = await db.query('shared_expense_groups');
    final version = provider.dataVersion;
    final y = (await live.load(2026))!;
    expect(y.bills.map((b) => b.day), [0, 2, 59]);
    expect(y.bills.map((b) => b.mine), [60, 65, 60]);
    expect(y.bills[1].people, 3);
    expect(y.billFriends, 2);
    expect(y.bills.expand((b) => b.others), isNot(contains('one')));
    expect(await db.query('shared_expense_groups'), rows);
    expect(await const FlutterSecureStorage().readAll(), {_publicKey: 'me'});
    expect(
        (await SharedPreferences.getInstance())
            .containsKey('shared_expense_groups_v1'),
        isFalse);
    await saveGroup([edited.copyWith(amount: 300)], id: 'second');
    expect((await live.load(2026))!.bills[1].mine, 100);
    expect(provider.dataVersion, version);
    await saveGroup([
      edited.copyWith(deleted: true, revisedAt: edited.revisedAt! + 1),
      edited
    ], id: 'second');
    expect((await live.load(2026))!.bills, isEmpty);
    FlutterSecureStorage.setMockInitialValues({});
    expect((await live.load(2026))!.bills, isEmpty);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  test(
      'a bad asset, locked storage, invalid group or missing table is isolated',
      () async {
    await seed();
    await spots(25);
    await saveGroup([for (var i = 0; i < 3; i++) _bill(i, i)]);
    final complete = (await source.load(2026))!;
    expect(complete.bills, hasLength(3));
    expect(complete.places, hasLength(3));
    final locked = (await WrappedYearSource(provider,
            storage: _Locked(),
            now: () => DateTime(2027),
            config: const WrappedSwitch())
        .load(2026))!;
    expect(locked.bills, isEmpty);
    expect(locked.places, hasLength(3));
    final broken = (await WrappedYearSource(provider,
            mapBundle: _MissingMap(),
            now: () => DateTime(2027),
            config: const WrappedSwitch())
        .load(2026))!;
    expect(broken.places, isEmpty);
    expect(broken.bills, hasLength(3));
    await db.update('shared_expense_groups', {'payload': '{'});
    final bad = (await source.load(2026))!;
    expect(bad.bills, isEmpty);
    expect(bad.places, hasLength(3));
    await saveGroup([for (var i = 0; i < 3; i++) _bill(i, i)]);
    await db.execute('DROP TABLE transaction_locations');
    final noSpots = (await source.load(2026))!;
    expect(noSpots.places, isEmpty);
    expect(noSpots.bills, hasLength(3));
    await db.execute('DROP TABLE transaction_source_sms');
    final noSms = (await source.load(2026))!;
    expect(complete.people, hasLength(5));
    expect(noSms.people, isEmpty);
    expect(noSms.person, isNull);
    expect(noSms.biggestDayTo, isNull);
    expect(noSms.bills, hasLength(3));
    await db.execute('DROP TABLE shared_expense_groups');
    await db.execute('DROP TABLE loan_debt_entries');
    final missing = (await source.load(2026))!;
    expect(missing.bills, isEmpty);
    expect(missing.spent, complete.spent);
    expect(missing.categories, hasLength(3));
    expect(missing.openedAt, hasLength(60));
    expect(missing.accounts, hasLength(2));
    expect(missing.fees, closeTo(69, 1e-8));
  });

  test('a stalled shared identity cannot hold up the year', () async {
    await seed();
    await saveGroup([for (var i = 0; i < 3; i++) _bill(i, i)]);
    final storage = _StalledStorage();
    final slow = WrappedYearSource(provider,
        storage: storage,
        optionalReadLimit: const Duration(milliseconds: 150),
        now: () => DateTime(2027),
        config: const WrappedSwitch());
    final year = (await slow.load(2026).timeout(const Duration(seconds: 3)))!;
    expect(storage.requested, isTrue);
    expect(year.leaves, 60);
    expect(year.bills, isEmpty);
    storage.response.complete('me');
    expect((await source.load(2026))!.bills, hasLength(3));
    expect(year.bills, isEmpty);
  });

  test('a failed refresh cannot give Wrapped stale or unreconciled totals',
      () async {
    await seed();
    final first = (await source.load(2026))!;
    for (final table in ['accounts', 'reimbursement_allocations']) {
      await db.update('transactions', {'amount': 93000},
          where: 'reference = ?', whereArgs: ['p0']);
      await db.execute('ALTER TABLE $table RENAME TO unavailable');
      await provider.loadData();
      expect(provider.hasCompleteTotals, isFalse);
      expect(provider.wrappedHome, isNull);
      await expectLater(source.load(2026), throwsStateError);
      await db.execute('ALTER TABLE unavailable RENAME TO $table');
      await provider.loadData();
      final refreshed = (await source.load(2026))!;
      expect(refreshed.spent, greaterThan(first.spent));
      expect(refreshed.days.first.spent, closeTo(93001.15, .001));
    }
  });

  test('Money allocations include net splits and only the fee on Self',
      () async {
    await seed();
    await provider.createCategory(name: 'Self', essential: false);
    final self = provider.categories.firstWhere((c) => c.name == 'Self');
    await db.update('transactions', {'categoryId': self.id},
        where: 'reference = ?', whereArgs: ['p1']);
    final split = [
      {'categoryId': ids['expense_rent'], 'amountMinor': 7000},
      {'categoryId': ids['expense_utilities'], 'amountMinor': 3000},
    ];
    await db.update('transactions', {'categorySplits': jsonEncode(split)},
        where: 'reference = ?', whereArgs: ['p0']);
    final time = DateTime(2026, 1, 5).toIso8601String();
    await db.insert('transactions', {
      'reference': 'refund',
      'profileId': 1,
      'bankId': 1,
      'type': 'CREDIT',
      'time': time,
      'amount': 20,
    });
    await db.insert('reimbursement_allocations', {
      'expenseTransactionReference': 'p0',
      'reimbursementTransactionReference': 'refund',
      'appliedAmount': 20,
      'createdAt': time,
      'updatedAt': time,
    });
    await provider.loadData();
    final y = (await source.load(2026))!;
    final paid = {for (final c in y.categories) c.name: c.paid};
    final tx = provider.allTransactions.firstWhere((t) => t.reference == 'p0');
    final amounts = provider.categoryAmountsForSelection(tx, const []);
    expect(amounts, hasLength(2));
    for (final entry in amounts.entries) {
      expect(paid[provider.getCategoryById(entry.key)!.name]![0],
          closeTo(entry.value, 1e-8));
    }
    expect(paid['Fees & VAT'], {1: 1.15});
    expect(y.days.first.spent, closeTo(81.15, 1e-8));
    expect(y.cameIn, 0);
    expect(y.categories.fold<double>(0, (s, c) => s + c.total),
        closeTo(y.spent, 1e-8));
  });

  test('a changed category and owner follow Money after a reload', () async {
    await seed();
    final y = (await source.load(2026))!;
    expect(y.accounts.map((a) => a.ending).toSet(), {'2345', '8765'});
    expect(y.accounts.map((a) => a.days.length), [30, 30]);
    final category = provider.getCategoryById(ids['expense_rent'])!;
    expect(y.categories.firstWhere((c) => c.name == category.name).paid[0],
        closeTo(101.15, 1e-8));
    await db.update(
        'transactions',
        {
          'categoryId': ids['expense_utilities'],
          'ownerAccountNumber': '22228765',
        },
        where: 'reference = ?',
        whereArgs: ['p0']);
    await provider.loadData();
    final changed = (await source.load(2026))!;
    expect(
        changed.categories.firstWhere((c) => c.name == category.name).paid[0],
        isNull);
    expect(changed.accounts.first.ending, '8765');
    expect(changed.accounts.first.days, hasLength(31));
    expect(changed.accounts.first.fees[0], closeTo(1.15, 1e-8));
    expect(changed.spent, y.spent);
  });

  test('6000 payments through the loaded provider, SQLite and the offline map',
      () async {
    await seed(large: true);
    await saveGroup([for (var i = 0; i < 60; i++) _bill(i, i * 6)]);
    expect(provider.allTransactions, hasLength(6000));
    final summary = provider.wrappedHome;
    if (summary != null && summary.year == 2026) {
      final fallback = await wrappedPayments(provider, 1, 2026, summary.today);
      expect(summary.eligible, isTrue);
      expect(summary.stamp, fallback.stamp);
      final cover = summary.cover!;
      final actual = (await WrappedYearSource(provider,
              preview: wrappedPreview(),
              now: () => summary.today,
              config: const WrappedSwitch())
          .load(2026))!;
      expect(cover.days.map((d) => d.spent), actual.days.map((d) => d.spent));
      expect(cover.days.map((d) => d.cameIn), actual.days.map((d) => d.cameIn));
      expect(cover.paydays, actual.paydays);
      expect(cover.people, isEmpty);
      expect(cover.places, isEmpty);
      expect(cover.bills, isEmpty);
    }
    final timer = Stopwatch()..start();
    final y = (await source.load(2026))!;
    timer.stop();
    stdout.writeln('RESULT Wrapped load ${timer.elapsedMilliseconds} ms');
    expect(y.leaves, 365);
    expect(y.openedAt, hasLength(365));
    expect(y.categories.length, greaterThanOrEqualTo(3));
    expect(y.categories.fold<double>(0, (s, c) => s + c.total),
        closeTo(y.spent, 1e-6));
    expect(y.accounts, hasLength(2));
    expect(y.fees, closeTo(5986 * 1.15, 1e-6));
    expect(y.places, hasLength(3));
    expect(y.people, hasLength(5));
    expect(y.person, same(y.people.first));
    expect(y.bills, hasLength(60));
    expect(y.paydays, hasLength(12));
    expect(y.payGone, hasLength(4));
    expect(y.loansBack, 2);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
