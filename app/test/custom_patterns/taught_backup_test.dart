import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_export_import_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';

String _debit(String amount, String name, String balance, String reference) =>
    'Dear Customer, your account 1000****5678 has been debited with ETB '
    '$amount to $name on 27/10/2026. Balance: ETB $balance. Ref: $reference';

final _taught = _debit('1,250.00', 'ABEBE KEBEDE', '8,420.15', 'FT25301XK9');
final _sibling = _debit('300.00', 'SELAM CAFE PLC', '9,670.15', 'FT25300AB12');
final _incoming = _debit('75.50', 'TOMOCA COFFEE', '9,594.65', 'FT25302ZZ7');

const _reminder = 'Dear Customer, your loan payment of ETB 1,250.40 is due '
    'TODAY. Your available balance is ETB 20.00. Please deposit on time.';

SmsTemplateBuildResult _pattern() {
  final tokens = SmsTokenizer.tokenize(_taught);
  int at(String text) => tokens.indexWhere((token) => token.text == text);
  SmsTokenRange word(String text) => SmsTokenRange(at(text), at(text));
  return SmsTemplateBuilder.build(
    tokens: tokens,
    fields: {
      SmsTemplateField.account: word('1000****5678'),
      SmsTemplateField.amount: word('1,250.00'),
      SmsTemplateField.counterparty: SmsTokenRange(at('ABEBE'), at('KEBEDE')),
      SmsTemplateField.balance: word('8,420.15'),
      SmsTemplateField.reference: word('FT25301XK9'),
    },
    isCredit: false,
    variableTokens: SmsTemplateAligner.variableTokenIndices(tokens, [_sibling]),
  );
}

TeachSource _source(String address, Bank? bank) => TeachSource(
      key: bank == null ? 'sender:${address.toLowerCase()}' : 'bank:${bank.id}',
      bank: bank,
      address: address,
      messages: [
        InboxSms(address: address, body: _taught),
        InboxSms(address: address, body: _sibling),
      ],
      transactionLikeCount: 2,
      patternCount: 0,
    );

/// Teaches a bank that isn't in Totals' list, sent from [address].
Future<Bank> _teachNewBank(String name, String address) async {
  final service = CustomPatternService.instance;
  final bank = await service.newCustomBank(name: name, address: address);
  await service.savePattern(
    source: _source(address, null),
    bank: bank,
    result: _pattern(),
    isCredit: false,
    exampleBody: _taught,
  );
  return bank;
}

Future<void> _freshDatabase() async {
  await DatabaseHelper.instance.close();
  final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
  await databaseFactoryFfi.deleteDatabase(path);
  await DatabaseHelper.instance.database;
  // Every phone has the same bank list.
  await seedListedBank();
  SmsService.invalidateBankCache();
  SmsService.invalidateIgnoredKinds();
  await CustomPatternService.instance.refreshAfterRestore();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_taught_backup_test',
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await _freshDatabase();
  });

  test(
      'what was taught survives a backup: a restored phone still reads the '
      'bank, and knows what is not a payment', () async {
    final service = CustomPatternService.instance;
    final qxPay = await _teachNewBank('Qx Pay', 'QXPAY');
    expect(qxPay.id, 10000);
    // A bank Totals lists but can't read, and a kind that isn't a payment.
    final coop = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == 14);
    await service.savePattern(
      source: _source('COOPayEBIRR', coop),
      bank: coop,
      result: _pattern(),
      isCredit: false,
      exampleBody: _taught,
    );
    await service.ignoreKind(
      source: _source('COOPayEBIRR', coop),
      example: const InboxSms(address: 'COOPayEBIRR', body: _reminder),
    );
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455678',
        bank: qxPay.id,
        balance: 8420.15,
        accountHolderName: 'Abebe Kebede',
      ),
    );

    final exported = await DataExportImportService().exportAllData();
    final payload = jsonDecode(exported) as Map<String, dynamic>;
    expect(payload['schemaVersion'], 15);
    // Coop is in Totals' list already: only the added bank needs saving.
    expect(
      [for (final bank in payload['customBanks'] as List) (bank as Map)['id']],
      [10000],
    );
    expect(payload['customSmsPatterns'], hasLength(2));
    expect(payload['ignoredSmsKinds'], hasLength(1));
    // Ids are this phone's business.
    expect((payload['customSmsPatterns'] as List).first, isNot(contains('id')));

    // A new phone.
    await _freshDatabase();
    expect(await service.customPatterns(), isEmpty);
    expect(
      await SmsService.getRelevantBank('QXPAY', allowRemoteFetch: false),
      isNull,
    );

    await DataExportImportService().importAllData(exported);

    final banks = await BankConfigService().getBanks(allowRemoteFetch: false);
    final restored = banks.singleWhere((bank) => bank.id == 10000);
    expect(restored.name, 'Qx Pay');
    expect(restored.codes, ['QXPAY']);
    expect(restored.maskPattern, 4);
    expect(
      [for (final pattern in await service.customPatterns()) pattern.bankId],
      unorderedEquals([10000, 14]),
    );
    expect((await service.ignoredKinds(force: true)).kinds.single.scope,
        'bank:14');

    // The restored phone reads the next message from the bank.
    final transaction = await SmsService.processMessage(
      _incoming,
      'QXPAY',
      messageDate: DateTime(2026, 10, 29, 9, 30),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(transaction?.bankId, 10000);
    expect(transaction?.amount, 75.5);

    // Restoring it again adds nothing twice.
    await DataExportImportService().importAllData(exported);
    expect(await service.customPatterns(), hasLength(2));
    expect((await service.ignoredKinds(force: true)).kinds, hasLength(1));
    expect(await CustomSmsPatternRepository().getBanks(), hasLength(1));
  });

  test(
      "a backup's added bank doesn't take over a different bank that has "
      'the same number here', () async {
    // This phone's first added bank is Zed Bank: number 10000.
    final zed = await _teachNewBank('Zed Bank', 'ZEDBANK');
    expect(zed.id, 10000);
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '5550001112222',
        bank: zed.id,
        balance: 10,
        accountHolderName: 'Abebe Kebede',
      ),
    );

    // The backup's first added bank was Qx Pay: also 10000.
    final backup = jsonEncode({
      'schemaVersion': 15,
      'customBanks': [
        {
          'id': 10000,
          'name': 'Qx Pay',
          'shortName': 'Qx Pay',
          'codes': ['QXPAY'],
          'image': CustomPatternConstants.customBankImage,
          'maskPattern': 4,
          'uniformMasking': true,
          'simBased': false,
          'colors': null,
        },
      ],
      'customSmsPatterns': [
        {
          'bankId': 10000,
          'senderId': 'QXPAY',
          'regex': _pattern().regex,
          'type': 'DEBIT',
          'skeleton': 'debited with ETB {amount}',
          'hasAccount': true,
          'exampleBody': _taught,
          'createdAt': '2026-11-01T10:00:00.000',
        },
      ],
      'ignoredSmsKinds': [
        {
          'scope': 'bank:10000',
          'sender': 'qxpay',
          'exampleBody': _reminder,
          'createdAt': '2026-11-01T10:00:00.000',
        },
      ],
      'accounts': [
        {
          'accountNumber': '1000123455678',
          'bank': 10000,
          'balance': 8420.15,
          'accountHolderName': 'Abebe Kebede',
        },
      ],
      'transactions': [
        {
          'amount': 300.0,
          'reference': 'FT25300AB12',
          'bankId': 10000,
          'type': 'DEBIT',
          'time': '2026-10-26T09:00:00.000',
          'accountNumber': '5678',
        },
      ],
    });
    await DataExportImportService().importAllData(backup);

    final banks = {
      for (final bank in await CustomSmsPatternRepository().getBanks())
        bank.id: bank,
    };
    expect(banks[10000]?.name, 'Zed Bank');
    expect(banks[10000]?.codes, ['ZEDBANK']);
    expect(banks[10001]?.name, 'Qx Pay');
    expect(banks[10001]?.codes, ['QXPAY']);

    final service = CustomPatternService.instance;
    expect(
      {
        for (final pattern in await service.customPatterns())
          pattern.senderId: pattern.bankId,
      },
      {'ZEDBANK': 10000, 'QXPAY': 10001},
    );
    expect((await service.ignoredKinds(force: true)).kinds.single.scope,
        'bank:10001');
    final accounts = {
      for (final account in await AccountRepository().getAccounts())
        account.accountNumber: account.bank,
    };
    expect(accounts['5550001112222'], 10000);
    expect(accounts['1000123455678'], 10001);
    final moved =
        await TransactionRepository().getTransactionByReference('FT25300AB12');
    expect(moved?.bankId, 10001);
    expect(
      (await SmsService.getRelevantBank('QXPAY', allowRemoteFetch: false))?.id,
      10001,
    );

    // The same backup again finds Qx Pay where it now is.
    await DataExportImportService().importAllData(backup);
    expect(await CustomSmsPatternRepository().getBanks(), hasLength(2));
    expect(await service.customPatterns(), hasLength(2));
  });
}
