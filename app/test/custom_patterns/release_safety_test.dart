import 'dart:convert';

import 'package:totals/constants/custom_patterns.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_source_sms.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_export_import_service.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/utils/sms_transaction_source.dart';

import 'made_up_inbox.dart';
import 'paired_sms_samples.dart';

final _time = DateTime(2026, 11, 5, 10);
final _bank = Bank(
    id: 801, name: 'North', shortName: 'North', codes: ['North'], image: '');
const _receipt = 'Received ETB 45.00 balance 660.00 ref A123';
final _rule = SmsPattern(
    bankId: _bank.id,
    senderId: 'North',
    type: 'CREDIT',
    regex:
        r'Received ETB (?<amount>[\d.]+) balance (?<balance>[\d.]+) ref (?<reference>\w+)',
    refRequired: true);
Future<void> _setupBank() async {
  await BankConfigService().saveBanks([_bank]);
  await SmsConfigService().savePatterns([_rule]);
  SmsService.invalidateBankCache();
  await addAccount(_bank.id, '1234567890123');
}

Future<Transaction?> _receive(String body,
        {int id = 7, String address = 'North'}) =>
    SmsService.processMessage(body, address,
        messageDate: _time.add(Duration(minutes: id)),
        sourceMessageId: id,
        sourceSubscriptionId: 1,
        allowRemoteBankFetch: false,
        skipAutoCategorization: true);

Future<void> _oldPayment(
    {String? fingerprint,
    String? note,
    int? category,
    bool manual = false,
    String ref = 'OLD123'}) async {
  await addAccount(6, '1234567890');
  await TransactionRepository().saveTransaction(
      Transaction(
        reference: ref,
        type: 'DEBIT',
        amount: 630,
        bankId: 6,
        ownerAccountNumber: '1234567890',
        ownerAssignmentSource: manual ? 'manual' : 'automatic',
        note: note,
        categoryId: category,
        sourceMessageId: ref.startsWith('manual_') ? null : '777',
        sourceType: ref.startsWith('manual_') ? null : 'sms',
        sourceFingerprint: fingerprint,
        time: _time.toIso8601String(),
      ),
      skipAutoCategorization: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => preparePhone('totals_release_safety'));
  late MadeUpInbox inbox;
  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    inbox = await freshPhone();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  const code = 'ATM withdrawal secret code is 000000 for ETB 630.00';
  String? fingerprint(String body) => SmsTransactionSource.fromParts(
          bankId: 6, messageId: 777, senderAddress: '127', body: body)
      .sourceFingerprint;
  Future<void> reconcile(String body) async {
    inbox.messages = [
      InboxSms(id: 777, address: '127', body: body, date: _time)
    ];
    await AccountOwnershipService.instance.reconcile(bankId: 6);
  }

  test('a reused inbox id cannot delete a different fingerprint', () async {
    await _oldPayment(fingerprint: fingerprint('Debit ETB 630 ref OLD123'));
    await reconcile(code);
    expect(await payments(), hasLength(1));
  });
  test(
      'a verification code matching a genuine payment reference cannot replace its source',
      () async {
    const actual = 'Debit ETB 630.00 ref 000000';
    await _oldPayment(fingerprint: fingerprint(actual), ref: '000000');
    inbox.messages = [
      InboxSms(address: '127', body: actual, date: _time, id: 778),
      InboxSms(address: '127', body: code, date: _time, id: 777)
    ];
    await AccountOwnershipService.instance.reconcile();
    expect(await payments(), hasLength(1));
  });
  test('old inbox id needs the exact amount, including grouping and decimals',
      () async {
    await _oldPayment();
    await reconcile(code.replaceFirst('630.00', '6,630.00'));
    expect(await payments(), hasLength(1));
    await reconcile(code);
    expect(await payments(), isEmpty);
  });
  for (final field in ['owner', 'category', 'note']) {
    test('even a matching obsolete SMS cannot discard a manual $field',
        () async {
      await _oldPayment(
          fingerprint: fingerprint(code),
          manual: field == 'owner',
          category: field == 'category' ? 8 : null,
          note: field == 'note' ? 'keep' : null);
      await reconcile(code);
      expect(await payments(), hasLength(1));
    });
  }
  test('several identical messages need the matching inbox id', () async {
    await _oldPayment(fingerprint: fingerprint(code));
    InboxSms copy(int id) =>
        InboxSms(address: '127', body: code, date: _time, id: id);
    inbox.messages = [copy(776), copy(778)];
    await AccountOwnershipService.instance.reconcile(bankId: 6);
    expect(await payments(), hasLength(1));
    inbox.messages = [copy(776), copy(777)];
    await AccountOwnershipService.instance.reconcile(bankId: 6);
    expect(await payments(), isEmpty);
  });

  test('an old double payment is still merged, with its category', () async {
    const actual = 'Debit ETB 630.00 ref OLD123';
    final source = SmsTransactionSource.fromParts(
        bankId: 6, messageId: 777, senderAddress: '127', body: actual);
    await _oldPayment(category: 8);
    await _oldPayment(
        fingerprint: source.sourceFingerprint,
        ref: source.scopeReference(
            bankId: 6, reference: 'OLD123', transactionType: 'DEBIT')!);
    expect(await payments(), hasLength(2));
    await reconcile(actual);
    expect((await payments()).single.selectedCategoryIds, [8]);
  });

  test('a typed payment is safe when its amount appears in a code', () async {
    await _oldPayment(ref: 'manual_6_123456');
    await reconcile(code);
    expect(await payments(), hasLength(1));
  });

  test('backup from another installation loses local SMS ids, keeps evidence',
      () async {
    await _setupBank();
    await _receive(_receipt);
    final service = DataExportImportService();
    final json = await service.exportAllData();
    final before = (await payments()).single;
    await TransactionRepository().clearAll();
    SharedPreferences.setMockInitialValues({});
    await service.importAllData(json);
    final after = (await payments()).single;
    expect(after.sourceFingerprint, before.sourceFingerprint);
    expect(after.sourceMessageId, isNull);
    final db = await DatabaseHelper.instance.database;
    expect(
        (await db.query('transaction_source_sms')).single['messageId'], isNull);
  });
  test(
      'replay of the very SMS deleted before catch-up stays out, next one comes in',
      () async {
    await _setupBank();
    await _receive(_receipt);
    await deleteLikeTheUser(await payments());
    await SmsService.retryFailedParse(_receipt, 'North',
        messageDate: _time.add(const Duration(minutes: 7)),
        sourceMessageId: 7,
        sourceSubscriptionId: 1,
        skipAutoCategorization: true);
    expect(await payments(), isEmpty);
    await _receive(_receipt.replaceFirst('A123', 'A124'), id: 8);
    expect((await payments()).single.reference, 'A124');
  });
  test(
      'the candidate query excludes unrelated history but keeps old exact evidence',
      () async {
    await _setupBank();
    final db = await DatabaseHelper.instance.database;
    final batch = db.batch();
    for (var i = 0; i < 20000; i++) {
      batch.insert('transactions', {
        'bankId': i == 3 ? 99 : 801,
        'sourceType': 'sms',
        'amount': i == 1 ? 999 : 45,
        'reference': 'R$i',
        'sourceFingerprint': 'fp$i',
        'type': i == 2 ? 'DEBIT' : 'CREDIT',
        'time':
            _time.subtract(Duration(days: i < 4 ? 0 : 30)).toIso8601String(),
      });
    }
    await batch.commit(noResult: true);
    final incoming = Transaction(
        bankId: 801,
        amount: 45,
        type: 'CREDIT',
        sourceType: 'sms',
        reference: 'R998',
        sourceFingerprint: 'fp999',
        time: _time.toIso8601String());
    final candidates = await TransactionRepository().smsCandidates(
        SmsReading(payment: incoming, pattern: '', hasNumber: true),
        atm: false);
    expect(candidates.map((t) => t.reference),
        unorderedEquals(['R0', 'R998', 'R999']));
  });
  test('same time, amount and inbox id cannot overrule different fingerprints',
      () async {
    final first = await readSms(plainNotice('500', 'SHOP A'), _time, id: 17);
    final other = await readSms(plainNotice('500', 'SHOP B'), _time, id: 17);
    Transaction? saved(String reference) =>
        first.payment.reference == reference ? first.payment : null;
    expect(paymentOfItsOwn(first, saved).reference, first.payment.reference);
    expect(paymentOfItsOwn(other, saved).reference,
        isNot(first.payment.reference));
  });

  test(
      'three different payments survive a generated reference crossing a second',
      () async {
    await _setupBank();
    await SmsConfigService().savePatterns([
      SmsPattern(
        bankId: _bank.id,
        senderId: 'North',
        type: 'CREDIT',
        refRequired: false,
        regex: r'Received ETB (?<amount>[\d.]+) balance (?<balance>[\d.]+)',
      )
    ]);
    final at = _time.add(const Duration(milliseconds: 999));
    Future<Transaction?> receive(int id, int amount, DateTime date) =>
        SmsService.processMessage(
            'Received ETB $amount.00 balance ${amount + 100}.00', 'North',
            messageDate: date,
            sourceMessageId: id,
            sourceSubscriptionId: 1,
            allowRemoteBankFetch: false,
            skipAutoCategorization: true);
    await receive(1, 11, at);
    await receive(2, 22, at.add(const Duration(milliseconds: 1)));
    await receive(3, 33, at);
    expect(
        (await payments()).map((p) => p.amount), unorderedEquals([11, 22, 33]));
    expect(await receive(3, 33, at), isNull);
    expect(await payments(), hasLength(3));
  });
  test('a late SMS cannot overwrite the balance of a newer payment', () async {
    await _setupBank();
    await _receive(_receipt, id: 8);
    await _receive(
        _receipt.replaceFirst('A123', 'A125').replaceFirst('660.00', '99.00'),
        id: 7);
    expect(await payments(), hasLength(2));
    expect(
        (await AccountRepository().getAccounts())
            .singleWhere((a) => a.bank == 801)
            .balance,
        660);
  });
  test(
      'a reused id without a fingerprint needs the right amount for live messages too',
      () async {
    await _setupBank();
    await TransactionRepository().saveTransaction(
        Transaction(
            bankId: 801,
            reference: 'A110',
            amount: 450,
            sourceType: 'sms',
            sourceMessageId: '7',
            type: 'CREDIT',
            time: _time.toIso8601String()),
        skipAutoCategorization: true);
    await _receive(_receipt);
    expect(await payments(), hasLength(2));
  });
  test('an SMS that is read twice at once is saved once', () async {
    await _setupBank();
    Future<Transaction?> save({String? note}) =>
        TransactionRepository().saveTransaction(
          Transaction(
              bankId: 801,
              reference: 'A123',
              amount: 45,
              type: 'CREDIT',
              note: note,
              time: _time.toIso8601String()),
          skipAutoCategorization: true,
          sourceSms: const TransactionSourceSms(
              transactionReference: 'A123', body: _receipt),
        );
    expect(await save(note: 'Rent from Abebe'), isNotNull);
    expect(await save(), isNull);
    expect((await payments()).single.note, 'Rent from Abebe');
  });
  test('a payment read again in the other profile moves there', () async {
    final profiles = ProfileRepository();
    final home =
        await profiles.saveProfile(Profile(name: 'Home', createdAt: _time));
    final shop =
        await profiles.saveProfile(Profile(name: 'Shop', createdAt: _time));
    await profiles.setActiveProfile(home);
    await _setupBank();
    await _receive(_receipt);
    expect(await payments(), hasLength(1));
    await profiles.setActiveProfile(shop);
    await addAccount(_bank.id, '9876543210987');
    expect(await _receive(_receipt), isNotNull);
    expect(await payments(), hasLength(1));
    await profiles.setActiveProfile(home);
    expect(await payments(), isEmpty);
  });
  test('failure writing a balance rolls back payment and source', () async {
    await _setupBank();
    final db = await DatabaseHelper.instance.database;
    await db.execute(
        "CREATE TRIGGER bad_balance BEFORE UPDATE OF balance ON accounts BEGIN SELECT RAISE(ABORT,'test'); END");
    await expectLater(_receive(_receipt), throwsA(anything));
    expect(await payments(), isEmpty);
    expect(await db.query('transaction_source_sms'), isEmpty);
    await db.execute('DROP TRIGGER bad_balance');
    expect(await _receive(_receipt), isNotNull);
  });

  test('failed payment insert also rolls back the account balance', () async {
    await _setupBank();
    final db = await DatabaseHelper.instance.database;
    await db.execute(
        "CREATE TRIGGER reject_payment BEFORE INSERT ON transactions BEGIN SELECT RAISE(ABORT,'test'); END");
    await expectLater(_receive(_receipt), throwsA(anything));
    expect(
        (await AccountRepository().getAccounts())
            .singleWhere((a) => a.bank == 801)
            .balance,
        0);
    await db.execute('DROP TRIGGER reject_payment');
    await _receive(_receipt);
    expect(
        (await AccountRepository().getAccounts())
            .singleWhere((a) => a.bank == 801)
            .balance,
        660);
  });
  test('a failure in the second list also rolls the first one back', () async {
    await _setupBank();
    final db = await DatabaseHelper.instance.database;
    final before = await db.query('banks');
    final patterns = await db.query('sms_patterns');
    final body = jsonEncode({
      'banks': [
        {..._bank.toJson(), 'name': 'New Name'}
      ],
      'teachEnabled': false
    });
    Future<List<Bank>> replace() =>
        BankConfigService().applyRemoteBanks(body, patterns: [_rule]);
    await db.execute(
        "CREATE TRIGGER bad_rule BEFORE INSERT ON sms_patterns BEGIN SELECT RAISE(ABORT,'test'); END");
    await expectLater(replace(), throwsA(anything));
    expect(await db.query('banks'), before);
    expect(await db.query('sms_patterns'), patterns);
    expect(await CustomPatternConstants.load(), isTrue);
    await db.execute('DROP TRIGGER bad_rule');
    await replace();
    expect((await db.query('banks')).single['name'], 'New Name');
    expect(CustomPatternConstants.enabled, isFalse);
  });
  test('a rule that does not work holds none of the others back', () async {
    await _setupBank();
    SmsPattern rule(int bankId, String regex) => SmsPattern(
        bankId: bankId, senderId: 'North', type: 'DEBIT', regex: regex);
    await BankConfigService().applyRemoteBanks(jsonEncode([_bank.toJson()]),
        patterns: [rule(801, '(broken'), rule(4321, 'No such bank'), _rule]);
    expect(await _receive(_receipt), isNotNull);
  });
  for (final table in ['sms_patterns', 'banks']) {
    test('interrupted replacement keeps $table', () async {
      await _setupBank();
      final db = await DatabaseHelper.instance.database;
      final before = await db.query(table);
      await db.execute(
          "CREATE TRIGGER bad_insert BEFORE INSERT ON $table BEGIN SELECT RAISE(ABORT,'test'); END");
      await expectLater(
          table == 'banks'
              ? BankConfigService().saveBanks([_bank])
              : SmsConfigService().savePatterns([_rule]),
          throwsA(anything));
      expect(await db.query(table), before);
    });
  }
  for (final body in [
    'Your code for payment of ETB 50 is 874392',
    'Payment of ETB 50. Your verification code is 874392',
    'የክፍያ ማረጋገጫ ኮድዎ 874392 ነው። Payment ETB 50',
    'የአንድ ጊዜ የይለፍ ቃልዎ፦874392 ነው። ለክፍያ 50 ብር',
    '874392 is your one-time password to pay ETB 50',
    'OTP code: 874392 for ETB 50'
  ]) {
    test(
        'verification message stays out of payments, questions and teaching $body',
        () async {
      expect(
          SmsService.looksLikeUnreadPayment(body,
              bankHasBuiltInPatterns: false),
          isFalse);
      await _setupBank();
      inbox.messages = [sms('North', body, _time)];
      await _receive(body);
      expect(await payments(), isEmpty);
      expect(await FailedParseRepository().getAll(), isEmpty);
      expect(await CustomPatternService.instance.loadSources(), isEmpty);
      expect(await DataExportImportService().exportAllData(),
          isNot(contains('874392')));
    });
  }
  test('what Totals reads by itself is a payment, also when it names a code',
      () async {
    // The way telebirr tells that money came out of an ATM.
    const body = 'Dear ABEBE\n'
        'The request to withdraw ETB 1,000.00 from your telebirr account '
        '251900000000  via secret code 874392 on  2026-11-05 10:00:00 using '
        'Bank of Abyssinia ATM with transaction number CFS00A0AAA is '
        'successfully completed. The service fee (including 15% VAT) is ETB '
        '5.75. Your current Account balance is ETB 90.82.';
    await addAccount(6, '0900000000');
    expect((await _receive(body, address: '127'))?.amount, 1000);
    final saved = (await payments()).singleWhere((p) => p.bankId == 6);
    expect(saved.currentBalance, '90.82');
    final source = await TransactionSourceSmsRepository()
        .getForTransaction(saved.reference);
    expect(source?.body, body);
    expect(await DataExportImportService().exportAllData(),
        contains('via secret code'));
  });
  test('no lesson makes a payment of a code, live or from the old messages',
      () async {
    await _setupBank();
    const code = 'Your OTP to pay ETB 50.00 is 874392';
    const loose = r'ETB (?<amount>[\d.]+)';
    final lessons = CustomSmsPatternRepository();
    await lessons.insertPattern(CustomSmsPattern(
        bankId: 801,
        senderId: 'North',
        regex: loose,
        type: 'DEBIT',
        skeleton: 'Paid ETB',
        hasAccount: false,
        exampleBody: 'Paid ETB 20.00',
        createdAt: _time));
    SmsService.invalidateBankCache();
    expect(await _receive('Paid ETB 20.00'), isNotNull);
    expect(await _receive(code, id: 8), isNull);
    inbox.messages = [
      sms('North', 'Paid ETB 30.00', _time.add(const Duration(days: 1))),
      sms('North', code, _time.add(const Duration(days: 2))),
    ];
    final came = await TaughtHistoryService.instance
        .bringIn(bankId: 801, saved: await lessons.getPatterns(bankId: 801));
    expect(came.added, 1);
    expect((await payments()).map((p) => p.amount), unorderedEquals([20, 30]));
  });
  test('"No" remembers the words of a message, not its numbers', () async {
    await _setupBank();
    const body = 'Dear Abebe your loan payment of ETB 7,231.40 is due';
    await FailedParseRepository().add(FailedParse(
        address: 'North',
        body: body,
        reason: FailedParse.noMatchingPatternReason,
        timestamp: _time.toIso8601String()));
    final review = FailedParseReviewService.instance;
    final id =
        await review.storeCandidate(bank: _bank, address: 'North', body: body);
    await review.rejectCandidate(id);
    expect(await FailedParseRepository().getAll(), isEmpty);
    expect(await DataExportImportService().exportAllData(),
        isNot(contains('7,231.40')));
    final db = await DatabaseHelper.instance.database;
    expect(
        '${await db.query('ignored_sms_kinds')}', isNot(contains('7,231.40')));
    final kinds = await CustomPatternService.instance.ignoredKinds();
    expect(kinds.kinds.single.label,
        'Dear Abebe your loan payment of ETB … is due');
    expect(
        kinds.match(
            scope: 'bank:801',
            address: 'North',
            body: body.replaceFirst('7,231.40', '60.00')),
        isNotNull);
    expect(kinds.match(scope: 'bank:801', address: 'North', body: _receipt),
        isNull);
  });
  Future<Map<String, dynamic>> parse(String body, String rule,
          {int id = 1}) async =>
      (await PatternParser.extractTransactionDetails(body, 'North', _time, [
        SmsPattern(
            bankId: id,
            senderId: 'North',
            type: 'DEBIT',
            regex: rule,
            refRequired: true)
      ], banks: [
        Bank(id: id, name: 'N', shortName: 'N', codes: ['North'], image: '')
      ]))!;
  test('ignore a word captured as a bank number, keep a following real number',
      () async {
    const pattern =
        r'Paid ETB (?<amount>\d+) transaction number\s+(?<reference>[A-Z0-9@.\-]+)';
    for (final id in [6, 8]) {
      Future<Map<String, dynamic>> read(String part) =>
          parse('Paid ETB 40 transaction number $part', pattern, id: id);
      expect((await read('is AB234.'))['reference'], 'AB234');
      expect((await read('IS 778899.'))['reference'], '778899');
      expect((await read('is your balance 500'))[PatternParser.hasNumberDetail],
          false);
      expect((await read('AZ91'))['reference'], 'AZ91');
    }
  });
  test(
      'CBE fees included in the gross come out once, exclusive fees stay separate',
      () async {
    const pattern =
        r'Debit (?<amount>[\d.]+).*?Service charge (?<serviceCharge>[\d.]+) levy (?<disasterRecovery>[\d.]+) VAT (?<vat>[\d.]+) ref (?<reference>\w+)';
    Future<Map<String, dynamic>> read(String gross, int bank) => parse(
        'Debit $gross Service charge 7.00 levy 0.35 VAT 1.05 ref ABC9', pattern,
        id: bank);
    final incl = await read('2008.40 including', 1);
    expect(incl['amount'], 2000);
    expect(incl['serviceCharge'], 7.35);
    expect(incl['vat'], 1.05);
    expect((await read('2000.00', 1))['amount'], 2000);
    expect((await read('2008.40 including', 2))['amount'], 2008.40);
  });

  test(
      'server config remembers false across reloads, ignores failed downloads, defaults to on',
      () async {
    final service = BankConfigService();
    final list = [_bank.toJson()];
    await service
        .applyRemoteBanks(jsonEncode({'banks': list, 'teachEnabled': false}));
    expect(CustomPatternConstants.enabled, isFalse);
    await service.applyRemoteBanks('[]');
    expect(await CustomPatternConstants.load(reload: true), isFalse);
    await expectLater(
        service.applyRemoteBanks('invalid'), throwsFormatException);
    expect(await CustomPatternConstants.load(reload: true), isFalse);
    await service.applyRemoteBanks(jsonEncode({'banks': list}));
    expect(CustomPatternConstants.enabled, isTrue);
    await service
        .applyRemoteBanks(jsonEncode({'banks': list, 'teachEnabled': false}));
    await service.applyRemoteBanks(jsonEncode(list));
    expect(CustomPatternConstants.enabled, isTrue);
    await service
        .applyRemoteBanks(jsonEncode({'banks': list, 'teachEnabled': 'false'}));
    expect(CustomPatternConstants.enabled, isFalse);
  });

  test('regular payment with an OTP warning is still read', () async {
    await _setupBank();
    expect(await _receive('$_receipt. Never share your OTP.'), isNotNull);
  });

  Future<void> lesson() async {
    final custom = CustomSmsPatternRepository();
    await custom.upsertBank(Bank(
        id: 10000,
        name: 'Lake',
        shortName: 'Lake',
        codes: ['Lake'],
        image: ''));
    await custom.insertPattern(CustomSmsPattern(
        bankId: 10000,
        senderId: 'Lake',
        regex: _rule.regex,
        type: 'CREDIT',
        skeleton: 'Received',
        hasAccount: false,
        exampleBody: _receipt,
        createdAt: _time));
    await addAccount(10000, '222233334444');
    SmsService.invalidateBankCache();
  }

  test(
      'server pause stops applying lessons, scanning and asking, keeps records',
      () async {
    await _setupBank();
    await lesson();
    await _receive(_receipt, address: 'Lake');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('teachEnabled', false);
    SmsService.invalidateBankCache();
    expect(
        await _receive(_receipt.replaceFirst('A123', 'A124'),
            id: 8, address: 'Lake'),
        isNull);
    expect(await _receive(_receipt.replaceFirst('A123', 'A125'), id: 9),
        isNotNull);
    expect(await payments(), hasLength(2));
    expect(await CustomSmsPatternRepository().getPatterns(), hasLength(1));
    inbox.messages = [sms('Lake', _receipt, _time)];
    expect(await CustomPatternService.instance.loadSources(), isEmpty);
    await prefs.remove('teachEnabled');
    SmsService.invalidateBankCache();
    expect(
        await _receive(_receipt.replaceFirst('A123', 'A126'),
            id: 10, address: 'Lake'),
        isNotNull);
  });
  for (final enabled in [true, false]) {
    test('built-in SMS are joined only while teaching is on ($enabled)',
        () async {
      await BankConfigService().saveBanks([lakeside]);
      await SmsConfigService().savePatterns([
        for (final p in lakesidePatterns)
          SmsPattern.fromJson({...p.toJson(), 'description': 'Built in'}),
      ]);
      await AccountRepository().saveAccount(lakesideAccount);
      await CustomPatternConstants.remember(enabled);
      await _receive(noticeOut('400', 'MERCHANT', 'AB123'),
          address: 'LAKESIDE');
      await _receive(alertOut('400', '20.00'), id: 8, address: 'LAKESIDE');
      final db = await DatabaseHelper.instance.database;
      expect(await db.query('joined_sms'), hasLength(enabled ? 1 : 0));
      expect(await payments(), hasLength(enabled ? 1 : 2));
    });
  }

  test(
      'keep only observed aliases on the taught bank when a longer code arrives',
      () async {
    await _setupBank();
    await lesson();
    expect((await _receive(_receipt, address: 'LakeMobile'))?.bankId, 10000);
    await BankConfigService().saveBanks([
      Bank(
          id: 802,
          name: 'Lake',
          shortName: 'Lake',
          codes: ['LakeMobile', 'LakeNew'],
          image: '')
    ]);
    SmsService.invalidateBankCache();
    Future<int?> bank(String s) async =>
        (await SmsService.getRelevantBank(s, allowRemoteFetch: false))?.id;
    expect(await bank('LakeMobile'), 10000);
    expect(await bank('LakeNew'), 802);
    expect(await _receive(_receipt, address: 'LakeMobile'), isNull);
    expect(
        (await _receive(_receipt.replaceFirst('A123', 'A124'),
                id: 8, address: 'LakeMobile'))
            ?.bankId,
        10000);
    expect(
        jsonDecode(
            await DataExportImportService().exportAllData())['transactions'],
        hasLength(2));
  });
}
