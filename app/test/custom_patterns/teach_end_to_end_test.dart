import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';

const _taught = 'Dear Customer, your account 1000****5678 has been debited '
    'with ETB 1,250.00 to ABEBE KEBEDE on 27/10/2026. Balance: ETB 8,420.15. '
    'Ref: FT25301XK9\nThank you for banking with us.';

const _sibling = 'Dear Customer, your account 1000****5678 has been debited '
    'with ETB 300.00 to SELAM CAFE PLC on 26/10/2026. Balance: ETB 9,670.15. '
    'Ref: FT25300AB12\nThank you for banking with us.';

/// A message that arrives after teaching, with a new name, amount and date.
const _incoming = 'Dear Customer, your account 1000****5678 has been debited '
    'with ETB 75.50 to TOMOCA COFFEE on 29/10/2026. Balance: ETB 9,594.65. '
    'Ref: FT25302ZZ7\nThank you for banking with us.';

/// A template built the way the teach screen builds it, from the words the
/// user tapped.
SmsTemplateBuildResult _teach({required bool isCredit}) {
  final tokens = SmsTokenizer.tokenize(_taught.trim());
  int indexOf(String text, [int from = 0]) {
    for (var i = from; i < tokens.length; i++) {
      if (tokens[i].text == text) return i;
    }
    throw StateError('No word "$text"');
  }

  SmsTokenRange word(String text) =>
      SmsTokenRange(indexOf(text), indexOf(text));
  return SmsTemplateBuilder.build(
    tokens: tokens,
    fields: {
      SmsTemplateField.account: word('1000****5678'),
      SmsTemplateField.amount: word('1,250.00'),
      SmsTemplateField.counterparty:
          SmsTokenRange(indexOf('ABEBE'), indexOf('KEBEDE')),
      SmsTemplateField.balance: word('8,420.15'),
      SmsTemplateField.reference: word('FT25301XK9'),
    },
    isCredit: isCredit,
    variableTokens: SmsTemplateAligner.variableTokenIndices(tokens, [_sibling]),
  );
}

TeachSource _source(String address, Bank? bank) {
  return TeachSource(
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
}

Future<Account> _onlyAccount(int bankId) async {
  final accounts = await AccountRepository().getAccounts();
  return accounts.singleWhere((account) => account.bank == bankId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // A folder of its own: other test files open totals.db at the same time.
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_teach_end_to_end_test',
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;
    await seedListedBank();
    SmsService.invalidateBankCache();
  });

  test(
      'a bank that is new in banks.json, with no patterns and no mask '
      'settings, reads new SMS once taught', () async {
    final bankConfig = BankConfigService();
    final newBank = Bank(
      id: 99,
      name: 'Lion International Bank',
      shortName: 'Lion',
      codes: const ['LIONBANK'],
      image: 'assets/images/lion.png',
    );
    // The bank list as it would be after banks.json gains the bank.
    await bankConfig.saveBanks([
      ...await bankConfig.getBanks(allowRemoteFetch: false),
      newBank,
    ]);
    final patterns =
        await SmsConfigService().getPatterns(allowRemoteFetch: false);
    expect(patterns.where((pattern) => pattern.bankId == 99), isEmpty);

    // Before teaching, its SMS reach the parser and fail.
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455678',
        bank: 99,
        balance: 8420.15,
        accountHolderName: 'Eyosias Tamirat',
      ),
    );
    expect(
      await SmsService.processMessage(
        _incoming,
        'LIONBANK',
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      ),
      isNull,
    );

    await CustomPatternService.instance.savePattern(
      source: _source('LIONBANK', newBank),
      bank: newBank,
      result: _teach(isCredit: false),
      isCredit: false,
      exampleBody: _taught,
    );

    final transaction = await SmsService.processMessage(
      _incoming,
      'LIONBANK',
      messageDate: DateTime(2026, 10, 29, 9, 30),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(transaction, isNotNull);
    expect(transaction!.bankId, 99);
    expect(transaction.amount, 75.5);
    expect(transaction.type, 'DEBIT');
    expect(transaction.receiver, isNotNull);
    expect(transaction.receiver!.toUpperCase(), 'TOMOCA COFFEE');
    expect(transaction.ownerAccountNumber, '1000123455678');
    expect((await _onlyAccount(99)).balance, 9594.65);
  });

  test(
      "a bank that isn't in banks.json at all gets added, and reads new SMS "
      'once taught', () async {
    final service = CustomPatternService.instance;
    expect(
      await SmsService.getRelevantBank('QXPAY', allowRemoteFetch: false),
      isNull,
      reason: 'Totals has never heard of this sender',
    );

    // "Not in the list": the user names the bank.
    final bank = await service.newCustomBank(name: 'Qx Pay', address: 'QXPAY');
    expect(bank.id, greaterThanOrEqualTo(10000));
    await service.savePattern(
      source: _source('QXPAY', null),
      bank: bank,
      result: _teach(isCredit: false),
      isCredit: false,
      exampleBody: _taught,
    );

    final known =
        await SmsService.getRelevantBank('QXPAY', allowRemoteFetch: false);
    expect(known?.id, bank.id);
    final banks = await BankConfigService().getBanks(allowRemoteFetch: false);
    final saved = banks.singleWhere((item) => item.id == bank.id);
    expect(saved.name, 'Qx Pay');
    // Learned from the account number the user tapped: 1000****5678.
    expect(saved.maskPattern, 4);
    expect(saved.uniformMasking, isTrue);

    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455678',
        bank: bank.id,
        balance: 8420.15,
        accountHolderName: 'Eyosias Tamirat',
      ),
    );
    final transaction = await SmsService.processMessage(
      _incoming,
      'QXPAY',
      messageDate: DateTime(2026, 10, 29, 9, 30),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(transaction, isNotNull);
    expect(transaction!.bankId, bank.id);
    expect(transaction.amount, 75.5);
    expect(transaction.ownerAccountNumber, '1000123455678');
    expect((await _onlyAccount(bank.id)).balance, 9594.65);
  });

  test(
      '"not a payment" is remembered: messages like it stop showing as '
      'failed parsings and payments still do, until "ask me again"', () async {
    final service = CustomPatternService.instance;
    String reminder(String amount, String balance) =>
        'Dear Customer, your loan payment of ETB $amount is due TODAY. Your '
        'available balance is ETB $balance. Please deposit on time.';
    const payment = 'Dear Customer your Account ****5157 has been Credited '
        'with ETB 10.00 Ref: FT23345LPM5W. Your Current Balance is ETB 60.00.';
    // Cooperative Bank of Oromia: in the bank list, with no patterns yet.
    final coop = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == 14);
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455157',
        bank: 14,
        balance: 50,
        accountHolderName: 'Abebe Kebede',
      ),
    );
    Future<List<String>> failedBodies() async => [
          for (final failed in await FailedParseRepository().getAll())
            failed.body,
        ];
    Future<void> receive(String body, int minute) => SmsService.processMessage(
          body,
          'COOPayEBIRR',
          messageDate: DateTime(2026, 12, 1, 9, minute),
          allowRemoteBankFetch: false,
          skipAutoCategorization: true,
        );

    await receive(reminder('1,250.40', '20.00'), 0);
    expect(await failedBodies(), [reminder('1,250.40', '20.00')]);

    // The user says reminders like it aren't payments.
    final kind = await service.ignoreKind(
      source: TeachSource(
        key: 'bank:14',
        bank: coop,
        address: 'COOPayEBIRR',
        messages: [
          InboxSms(address: 'COOPayEBIRR', body: reminder('1,250.40', '20.00')),
        ],
        transactionLikeCount: 1,
        patternCount: 0,
      ),
      example: InboxSms(
        address: 'COOPayEBIRR',
        body: reminder('1,250.40', '20.00'),
      ),
    );
    expect(kind.id, isNotNull);
    expect((await service.ignoredKinds()).kinds, hasLength(1));

    await receive(reminder('310.00', '5.50'), 1);
    await receive(payment, 2);
    final bodies = await failedBodies();
    expect(bodies, contains(payment), reason: 'payments still show');
    expect(bodies, isNot(contains(reminder('310.00', '5.50'))));

    // Ask me again.
    await service.forgetIgnoredKind(kind);
    expect((await service.ignoredKinds()).isEmpty, isTrue);
    await receive(reminder('99.00', '1.00'), 3);
    expect(await failedBodies(), contains(reminder('99.00', '1.00')));
  });

  test(
      '"No" on the "Was this a transaction?" notification is remembered, and '
      'Undo takes it back', () async {
    final service = CustomPatternService.instance;
    final review = FailedParseReviewService.instance;
    String reminder(String amount, String balance) =>
        'Dear Customer, your loan payment of ETB $amount is due TODAY. Your '
        'available balance is ETB $balance. Please deposit on time.';
    const payment = 'Dear Customer your Account ****5157 has been Credited '
        'with ETB 10.00 Ref: FT23345LPM5W. Your Current Balance is ETB 60.00.';
    final coop = await seedListedBank();
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455157',
        bank: listedBankId,
        balance: 50,
        accountHolderName: 'Abebe Kebede',
      ),
    );
    Future<List<String>> failedBodies() async => [
          for (final failed in await FailedParseRepository().getAll())
            failed.body,
        ];
    Future<void> receive(String body, int minute) => SmsService.processMessage(
          body,
          'COOPayEBIRR',
          messageDate: DateTime(2026, 12, 1, 9, minute),
          allowRemoteBankFetch: false,
          skipAutoCategorization: true,
        );
    // Recent messages: a question is dropped after two weeks.
    final hourAgo = DateTime.now().subtract(const Duration(hours: 1));
    Future<String> ask(String body, int minute) => review.storeCandidate(
          bank: coop,
          address: 'COOPayEBIRR',
          body: body,
          messageDate: hourAgo.add(Duration(minutes: minute)),
        );

    // Totals asks about a reminder, and the user taps No.
    final first = await ask(reminder('1,250.40', '20.00'), 0);
    final answered = await review.rejectCandidate(first);
    expect(answered?.bankName, coop.shortName);
    expect((await service.ignoredKinds()).kinds.single.scope, 'bank:14');

    // The next reminder goes by quietly. A payment is still reported.
    await receive(reminder('310.00', '5.50'), 1);
    await receive(payment, 2);
    expect(await failedBodies(), [payment]);

    // "No" to another one of the kind doesn't remember it twice, and taking
    // that one back leaves the first answer standing.
    final second = await ask(reminder('77.00', '3.00'), 3);
    await review.rejectCandidate(second);
    expect((await service.ignoredKinds()).kinds, hasLength(1));
    await review.undoReject(second);
    expect((await service.ignoredKinds()).kinds, hasLength(1));

    // Undo on the first: the question is back, and so is the asking.
    final back = await review.undoReject(first);
    expect(back?.body, reminder('1,250.40', '20.00'));
    expect((await service.ignoredKinds()).isEmpty, isTrue);
    await receive(reminder('99.00', '1.00'), 4);
    expect(await failedBodies(), contains(reminder('99.00', '1.00')));

    // The question can still be answered "Yes" after that.
    await review.confirmCandidate(first);
    expect(await failedBodies(), contains(reminder('1,250.40', '20.00')));

    // A question Totals no longer has can't be answered either way.
    expect(await review.rejectCandidate('gone'), isNull);
    expect(await review.undoReject('gone'), isNull);
    expect((await service.ignoredKinds()).isEmpty, isTrue);
  });

  test(
      'a message on its way through while something is taught is still read',
      () async {
    final service = CustomPatternService.instance;
    final bank = await service.newCustomBank(name: 'Qx Pay', address: 'QXPAY');
    await service.savePattern(
      source: _source('QXPAY', null),
      bank: bank,
      result: _teach(isCredit: false),
      isCredit: false,
      exampleBody: _taught,
    );
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455678',
        bank: bank.id,
        balance: 8420.15,
        accountHolderName: 'Abebe Kebede',
      ),
    );

    // Teaching drops the list of banks Totals keeps at hand. Do that again
    // and again while a message is being read: it has to keep its own.
    var done = false;
    final reading = SmsService.processMessage(
      _incoming,
      'QXPAY',
      messageDate: DateTime(2026, 10, 29, 9, 30),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    ).whenComplete(() => done = true);
    while (!done) {
      SmsService.invalidateBankCache();
      await Future<void>.delayed(Duration.zero);
    }
    final transaction = await reading;
    expect(transaction?.amount, 75.5);
    expect(transaction?.bankId, bank.id);
  });

  test(
      'the Money tab gets its banks to teach from what was remembered, '
      'without reading the inbox, for a day', () async {
    String remembered(DateTime at) => jsonEncode({
          'at': at.toIso8601String(),
          'banks': [
            {
              'bankId': 14,
              'address': 'COOPayEBIRR',
              'count': 6,
              'guessed': false,
            },
            // Has built-in patterns by now: not one to teach any more.
            {'bankId': 1, 'address': 'CBE', 'count': 40, 'guessed': false},
          ],
        });
    final service = CustomPatternService.instance;

    SharedPreferences.setMockInitialValues({
      'teachable_banks_cache':
          remembered(DateTime.now().subtract(const Duration(hours: 3))),
    });
    final found = await service.detectTeachableBanks();
    expect([for (final item in found) item.bank.id], [14]);
    expect(found.single.transactionCount, 6);
    expect(found.single.source, isNull, reason: 'read when it is opened');

    // Saying a kind isn't a payment changes the counts: look again next time.
    await service.ignoreKind(
      source: TeachSource(
        key: 'bank:14',
        bank: found.single.bank,
        address: 'COOPayEBIRR',
        messages: const [],
        transactionLikeCount: 0,
        patternCount: 0,
      ),
      example: const InboxSms(
        address: 'COOPayEBIRR',
        body: 'Your loan payment of ETB 10.00 is due TODAY.',
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('teachable_banks_cache'), isNull);

    // With an account, there's nothing left to offer.
    SharedPreferences.setMockInitialValues({
      'teachable_banks_cache': remembered(DateTime.now()),
    });
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455157',
        bank: 14,
        balance: 50,
        accountHolderName: 'Abebe Kebede',
      ),
    );
    expect(await service.detectTeachableBanks(), isEmpty);

    // A day on, the inbox is read again. There's none in a test: the SMS
    // plugin only runs on Android and says so.
    SharedPreferences.setMockInitialValues({
      'teachable_banks_cache':
          remembered(DateTime.now().subtract(const Duration(hours: 25))),
    });
    await expectLater(
      service.detectTeachableBanks(),
      throwsA(isA<AssertionError>()),
    );
  });

  test(
      'a bank Totals already reads stays quiet about messages with no '
      'payment word; a bank it only reads through teaching speaks up',
      () async {
    Future<List<String>> failedBodies() async => [
          for (final failed in await FailedParseRepository().getAll())
            failed.body,
        ];
    for (final bankId in [1, 14]) {
      await AccountRepository().saveAccount(
        Account(
          accountNumber: '1000123455678',
          bank: bankId,
          balance: 100,
          accountHolderName: 'Abebe Kebede',
        ),
      );
    }

    // CBE has built-in patterns: a balance reply isn't an unread payment.
    const balanceReply = 'Your account 1000****5678 balance is ETB 5,000.00';
    expect(
      await SmsService.processMessage(
        balanceReply,
        'CBE',
        messageDate: DateTime(2026, 12, 1, 9),
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      ),
      isNull,
    );
    expect(await failedBodies(), isEmpty);

    // Coop has none: a payment-shaped message in Amharic is worth showing,
    // so the user can teach it.
    const amharic = 'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 1,250.00 ለአበበ ከበደ '
        'ተልኳል። ቀሪ ሂሳብዎ ብር 8,420.15 ነው።';
    await SmsService.processMessage(
      amharic,
      'COOPayEBIRR',
      messageDate: DateTime(2026, 12, 1, 9, 1),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(await failedBodies(), [amharic]);
  });

  test(
      "a new sender of a bank Totals knows (a bank's new app) joins that "
      'bank, and its built-in patterns still come first', () async {
    // Dashen's super app sends from a name Totals doesn't know, worded
    // unlike Dashen's own messages, with fees after a line break.
    String superApp(String amount, String name, String ref, String fee,
            String vat, String levy, String balance) =>
        'Dear Abebe, you have successfully transferred ETB $amount from your '
        'account  5107******011 to $name tele birr account +251900000000 on '
        '2026-11-19 at 10:49:56 with transaction reference $ref.  The '
        'service charge is \nETB $fee, VAT (15%) ETB $vat and DRRF (5%) ETB '
        '$levy. Your current balance is ETB $balance.\n\nDownload receipt:  = '
        'https://receipts.example.et/receipt/$ref.\nThank you for using '
        'Dashen Super app';
    final taught = superApp('2,800.00', 'Abebe Kebede Alemu',
        '107LTWS26323000P', '5', '0.75', '0.25', '85.43');
    final sibling = superApp('6,000.00', 'Selam Tesfaye', '107LTWS26246000n',
        '10', '1.5', '0.5', '4,048.89');
    final incoming = superApp('1,400.00', 'Hana Girma Bekele',
        '107LTWS26243013F', '5', '0.75', '0.25', '2,654.89');

    expect(
      await SmsService.getRelevantBank('DB SuperApp', allowRemoteFetch: false),
      isNull,
    );
    final dashen = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == 4);

    final tokens = SmsTokenizer.tokenize(taught.trim());
    var seen = 0;
    int at(String text, [int nth = 1]) {
      seen = 0;
      return tokens.indexWhere((token) => token.text == text && ++seen == nth);
    }

    SmsTokenRange word(String text) => SmsTokenRange(at(text), at(text));
    final result = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        SmsTemplateField.amount: word('2,800.00'),
        SmsTemplateField.account: word('5107******011'),
        SmsTemplateField.counterparty:
            SmsTokenRange(at('Abebe', 2), at('Alemu')),
        SmsTemplateField.reference: word('107LTWS26323000P'),
        SmsTemplateField.fee: word('5'),
        SmsTemplateField.vat: word('0.75'),
        SmsTemplateField.otherFee: word('0.25'),
        SmsTemplateField.balance: word('85.43'),
      },
      isCredit: false,
      variableTokens:
          SmsTemplateAligner.variableTokenIndices(tokens, [sibling]),
    );
    // "This is Dashen": the user picks the bank for the unknown sender.
    await CustomPatternService.instance.savePattern(
      source: TeachSource(
        key: 'sender:dbsuperapp',
        bank: null,
        address: 'DB SuperApp',
        messages: [
          InboxSms(address: 'DB SuperApp', body: taught),
          InboxSms(address: 'DB SuperApp', body: sibling),
        ],
        transactionLikeCount: 2,
        patternCount: 0,
      ),
      bank: dashen,
      result: result,
      isCredit: false,
      exampleBody: taught,
    );

    final joined =
        await SmsService.getRelevantBank('DB SuperApp', allowRemoteFetch: false);
    expect(joined?.id, 4);
    final banks = await BankConfigService().getBanks(allowRemoteFetch: false);
    final merged = banks.singleWhere((bank) => bank.id == 4);
    expect(merged.name, 'Dashen Bank', reason: 'still the same bank');
    expect(merged.codes, containsAll(['DashenBank', 'DB SuperApp']));
    expect(merged.maskPattern, 3, reason: "Dashen's own settings stay");
    // Dashen's built-in patterns are still there, ahead of the taught one.
    final patterns =
        await SmsConfigService().getPatterns(allowRemoteFetch: false);
    final dashenPatterns = patterns.where((pattern) => pattern.bankId == 4);
    expect(dashenPatterns.length, greaterThan(1));
    expect(dashenPatterns.last.regex, result.regex);

    await AccountRepository().saveAccount(
      Account(
        accountNumber: '5107123456011',
        bank: 4,
        balance: 4054.89,
        accountHolderName: 'Abebe Kebede',
      ),
    );
    final transaction = await SmsService.processMessage(
      incoming,
      'DB SuperApp',
      messageDate: DateTime(2026, 11, 19, 10, 49),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(transaction, isNotNull);
    expect(transaction!.bankId, 4);
    expect(transaction.type, 'DEBIT');
    expect(transaction.amount, 1400.0);
    expect(transaction.receiver?.toUpperCase(), 'HANA GIRMA BEKELE');
    expect(transaction.serviceCharge, 5.25, reason: 'fee and levy');
    expect(transaction.vat, 0.75);
    expect(transaction.ownerAccountNumber, '5107123456011');
    expect((await _onlyAccount(4)).balance, 2654.89);
  });

  test('taught as money in, "Cash Deposit" never saves a "Bill Payment"',
      () async {
    String message(String kind, String amount, String balance) =>
        'Dear Customer, your $kind of ETB $amount was successful on '
        '28/10/2026. Your balance is ETB $balance.';
    final taught = message('Cash Deposit', '500.00', '9,000.15');
    final others = [
      message('Bill Payment', '120.00', '8,880.15'),
      message('Transfer', '80.00', '8,800.15'),
      message('Cash Deposit', '200.00', '9,000.10'),
      message('Bill Payment', '45.00', '8,955.10'),
    ];
    final tokens = SmsTokenizer.tokenize(taught);
    SmsTokenRange word(String text) {
      final index = tokens.indexWhere((token) => token.text == text);
      return SmsTokenRange(index, index);
    }

    final coop = await seedListedBank();
    await CustomPatternService.instance.savePattern(
      source: TeachSource(
        key: 'bank:$listedBankId',
        bank: coop,
        address: 'COOPayEBIRR',
        messages: [
          for (final body in [taught, ...others])
            InboxSms(address: 'COOPayEBIRR', body: body),
        ],
        transactionLikeCount: 5,
        patternCount: 0,
      ),
      bank: coop,
      result: SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: word('500.00'),
          SmsTemplateField.balance: word('9,000.15'),
        },
        isCredit: true,
        others: others,
      ),
      isCredit: true,
      exampleBody: taught,
    );
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123455157',
        bank: listedBankId,
        balance: 50,
        accountHolderName: 'Abebe Kebede',
      ),
    );

    final income = await SmsService.processMessage(
      message('Cash Deposit', '75.50', '9,075.65'),
      'COOPayEBIRR',
      messageDate: DateTime(2026, 10, 29, 9, 30),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(income?.type, 'CREDIT');
    expect(income?.amount, 75.5);

    // Money out isn't saved as money in. It shows up as not read.
    final payment = message('Bill Payment', '750.00', '8,325.65');
    expect(
      await SmsService.processMessage(
        payment,
        'COOPayEBIRR',
        messageDate: DateTime(2026, 10, 29, 9, 40),
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      ),
      isNull,
    );
    expect(
      [for (final sms in await FailedParseRepository().getAll()) sms.body],
      [payment],
    );
  });
}
