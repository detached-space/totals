import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/utils/transaction_link_utils.dart';

import 'paired_sms_samples.dart';

const _salary = 'Dear Abebe, your salary of ETB 9,000.00 is in. Download our '
    'app from Google Play to see all your transactions.';

CustomSmsPattern _taught(String regex, {bool credit = false, String? words}) =>
    CustomSmsPattern(
      bankId: lakeside.id,
      senderId: 'LAKESIDE',
      regex: regex,
      type: credit ? 'CREDIT' : 'DEBIT',
      // What a taught pattern is called: the words of its message.
      skeleton: words ?? regex,
      hasAccount: false,
      exampleBody: '',
      createdAt: DateTime(2026, 8, 1),
    );

/// Totals adds things to the payments its own patterns read: cash for a
/// withdrawal from an ATM, and a name it finds in the words. What somebody
/// taught says it all.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // A folder of its own: other test files open totals.db at the same time.
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_taught_guesses_test',
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;
    final banks = BankConfigService();
    await banks.saveBanks([
      ...await banks.getBanks(allowRemoteFetch: false),
      lakeside,
    ]);
    SmsService.invalidateBankCache();
    await AccountRepository().saveAccount(lakesideAccount);
  });

  // Withdrawals from before the profile was made don't count as cash.
  final soon = DateTime.now().add(const Duration(days: 1));
  Future<Transaction?> receive(String body, [int minute = 0]) =>
      SmsService.processMessage(
        body,
        'LAKESIDE',
        messageDate: soon.add(Duration(minutes: minute)),
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      );
  Future<List<double>> cash() async => [
        for (final item in await TransactionRepository().getTransactions())
          if (item.bankId == CashConstants.bankId) item.amount,
      ];

  test('only a withdrawal from an ATM is cash', () async {
    for (final (regex, words) in const [
      (r'debited with ETB (?<amount>[\d.]+) for ATM card', null),
      (r'ATM card was used to pay ETB (?<amount>[\d.]+)', null),
      (r'you paid ETB (?<amount>[\d.]+) at', 'Dear Fatma, you paid'),
      (r'withdrawn ETB (?<amount>[\d.]+) at the counter', 'Dear Fatma'),
      (r'withdrawn ETB (?<amount>[\d.]+) from', null),
    ]) {
      await CustomSmsPatternRepository()
          .insertPattern(_taught(regex, words: words));
    }
    const noCash = [
      'Dear Abebe, debited with ETB 115.00 for ATM card annual fee.',
      'Your ATM card was used to pay ETB 116.00 at Selam Cafe.',
      'Dear Fatma, you paid ETB 117.00 at Selam Cafe.',
      'Dear Fatma, you have withdrawn ETB 118.00 at the counter.',
    ];
    for (final (index, body) in noCash.indexed) {
      expect(await receive(body, index * 20), isNotNull, reason: body);
      expect(await cash(), isEmpty, reason: body);
    }

    await receive('You have withdrawn ETB 500.00 from Bole ATM.', 200);
    expect(await cash(), [500]);
  });

  test('a link to the app is no transaction number', () async {
    await CustomSmsPatternRepository().insertPattern(
      _taught(r'you sent (?<amount>[\d.]+) Birr to (?<receiver>[A-Z ]+)\.'),
    );
    // The same link in every message. As the payment's number it would make
    // the second payment look like the first one read again.
    const link =
        'https://play.google.com/store/apps/details?id=et.lakeside.mobile2';
    for (final (index, name) in ['HANA GIRMA', 'SARA ALI'].indexed) {
      final payment = await receive(
        'Dear customer, you sent 50.00 Birr to $name. Get our app: $link',
        index * 60,
      );
      expect(payment?.receiver, name);
      expect(payment?.reference, startsWith('98_'));
    }
    expect(
      TransactionLinkUtils.extractReferenceFromLink(
        'https://lakeside.et/slip?id=FT26224XK9Q',
      ),
      'FT26224XK9Q',
    );
  });

  test('money in without a name stays without a name', () async {
    const regex = r'your salary of ETB (?<amount>[\d,.]+) is in';
    await CustomSmsPatternRepository()
        .insertPattern(_taught(regex, credit: true));
    final payment = await receive(_salary);
    expect(payment, isNotNull);
    expect(payment!.amount, 9000);
    expect(payment.creditor, isNull);
    expect(payment.receiver, isNull);

    // A pattern of Totals' own still looks for one, and says it's a guess.
    Future<Map<String, dynamic>?> read(String description, String body) =>
        PatternParser.extractTransactionDetails(
          body,
          'LAKESIDE',
          soon,
          [
            SmsPattern(
              bankId: lakeside.id,
              senderId: 'LAKESIDE',
              regex: r'ETB (?<amount>\d[\d,]*\.\d+)',
              type: 'CREDIT',
              description: description,
              refRequired: false,
            ),
          ],
          banks: [lakeside],
        );
    const body =
        'Dear Customer, you received ETB 40.00 from HANA GIRMA on 3/12.';
    final own = await read('Lakeside Credit', body);
    expect(own!['creditor'], 'HANA GIRMA');
    expect(own[PatternParser.nameIsGuessDetail], isTrue);
    final taught = await read('${CustomSmsPattern.descriptionPrefix}x', body);
    expect(taught!['creditor'], isNull);
  });
}
