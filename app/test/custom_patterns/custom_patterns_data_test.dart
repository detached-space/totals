import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/data/all_banks_from_assets.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/utils/bank_sender_matcher.dart';

CustomSmsPattern _taughtPattern({int bankId = 28}) {
  return CustomSmsPattern(
    bankId: bankId,
    senderId: 'SIINQEE',
    regex: r'debited\s+ETB\s*(?<amount>\d[\d,]*(?:\.\d+)?)',
    type: 'DEBIT',
    skeleton: 'debited ETB {amount}',
    hasAccount: false,
    exampleBody: 'Your account was debited ETB 10.00',
    createdAt: DateTime(2026, 10, 28),
  );
}

Future<void> _insertBuiltInPattern(Database db) async {
  await db.insert('sms_patterns', <String, Object?>{
    'bankId': 1,
    'senderId': 'CBE',
    'regex': r'debited\s+with\s+ETB\s*(?<amount>[\d,.]+)',
    'type': 'DEBIT',
    'description': 'CBE debit',
    'refRequired': 0,
    'hasAccount': 0,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late String databasePath;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    databasePath = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(databasePath);
    db = await DatabaseHelper.instance.database;
  });

  tearDown(() async {
    if (db.isOpen) await DatabaseHelper.instance.close();
    await databaseFactoryFfi.deleteDatabase(databasePath);
  });

  test('taught patterns run after the built-in ones', () async {
    await db.delete('sms_patterns');
    await _insertBuiltInPattern(db);
    await CustomSmsPatternRepository().insertPattern(_taughtPattern());

    final patterns =
        await SmsConfigService().getPatterns(allowRemoteFetch: false);

    expect(patterns.first.bankId, 1);
    expect(patterns.last.bankId, 28);
    expect(patterns.where((pattern) => pattern.bankId == 28), hasLength(1));
    expect(patterns.last.description, 'Custom: debited ETB {amount}');
    expect(patterns.last.refRequired, isFalse);
  });

  test('a taught sender joins its bank, or adds a bank of its own', () async {
    final repository = CustomSmsPatternRepository();
    await repository.upsertBank(
      Bank(
        id: 1,
        name: 'CBE',
        shortName: 'CBE',
        codes: const ['8994'],
        image: 'assets/images/cbe.png',
      ),
    );
    await repository.upsertBank(
      Bank(
        id: CustomPatternConstants.firstCustomBankId,
        name: 'Kacha',
        shortName: 'Kacha',
        codes: const ['KACHA'],
        image: CustomPatternConstants.customBankImage,
      ),
    );

    final banks = await BankConfigService().getBanks(allowRemoteFetch: false);

    final cbe = banks.singleWhere((bank) => bank.id == 1);
    expect(cbe.codes, containsAll(<String>['CBE', '8994']));
    expect(cbe.name, 'Commercial Bank Of Ethiopia');
    expect(
      banks.where((bank) => bank.id == CustomPatternConstants.firstCustomBankId),
      hasLength(1),
    );
    expect(findBestBankForSenderAddress('8994', banks)?.id, 1);
    expect(
      findBestBankForSenderAddress('KACHA', banks)?.id,
      CustomPatternConstants.firstCustomBankId,
    );
    expect(
      await repository.nextCustomBankId(),
      CustomPatternConstants.firstCustomBankId + 1,
    );

    // The official bank list stored for remote refreshes stays untouched.
    final stored = await db.query('banks', where: 'id = ?', whereArgs: [1]);
    expect(stored.single['codes'], isNot(contains('8994')));
  });

  test('recognizes catalog banks by sender name, and which way money went',
      () {
    final catalog = AllBanksFromAssets.getAllBanks();
    expect(
      CustomPatternService.strongGuessBank('SIINQEE', catalog)?.shortName,
      'Siinqee',
    );
    expect(
      CustomPatternService.strongGuessBank('SiinqeeBank', catalog)?.shortName,
      'Siinqee',
    );
    expect(CustomPatternService.strongGuessBank('8994', catalog), isNull);

    expect(
      CustomPatternService.guessCredit(
        'Your account has been credited with ETB 50.00',
      ),
      isTrue,
    );
    expect(
      CustomPatternService.guessCredit('You have transfered ETB 50.00 to X'),
      isFalse,
    );
    expect(CustomPatternService.guessCredit('Your code is 482913'), isNull);
  });

  test('a bank the user added keeps its sender if an official one shares it',
      () {
    final official = Bank(
      id: 40,
      name: 'Kacha',
      shortName: 'Kacha',
      codes: const ['KACHA'],
      image: '',
    );
    final custom = Bank(
      id: CustomPatternConstants.firstCustomBankId,
      name: 'Kacha',
      shortName: 'Kacha',
      codes: const ['KACHA'],
      image: '',
    );

    expect(
      findBestBankForSenderAddress('KACHA', [official, custom])?.id,
      custom.id,
    );
    expect(
      findBestBankForSenderAddress('KACHA', [custom, official])?.id,
      custom.id,
    );
  });
}
