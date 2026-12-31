import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_category_split.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/category_repository.dart';
import 'package:totals/repositories/loan_debt_repository.dart';
import 'package:totals/models/loan_debt_entry.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_sync/data_sync_repository.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/data_sync/sync_models.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _sender = 'COOPayEBIRR';
const _names = ['ABEBE KEBEDE', 'SELAM CAFE PLC', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _day(int day) => DateTime(2026, 11, day, 9);
String _amount(int day) => '${100 + day}.50';
String _balance(int day) => '${9000 - day * 10}.15';

InboxSms _debit(int day) => sms(
      _sender,
      'Dear Customer, your account 1000****5678 has been debited with ETB '
      '${_amount(day)} to ${_names[day % 4]} on $day/11/2026. Service charge '
      'ETB 5.75. Balance: ETB ${_balance(day)}. Ref: FT26${300 + day}X9',
      _day(day),
    );

late Bank _coop;

/// Six payments out, the newest first, on a bank with an account.
Future<List<InboxSms>> _begin() async {
  final type = [for (var day = 6; day >= 1; day--) _debit(day)];
  await freshPhone(type);
  _coop = (await BankConfigService().getBanks(allowRemoteFetch: false))
      .singleWhere((bank) => bank.id == listedBankId);
  await addAccount(listedBankId, '1000123455678');
  return type;
}

/// Teaches the type from its newest message, brings the payments in line,
/// and returns what that did.
Future<PaymentsImportResult> _teach(
  List<InboxSms> type,
  Map<SmsTemplateField, String> taps, {
  bool isCredit = false,
}) async {
  final saved = await teach(
    _coop,
    type.first,
    taps,
    isCredit: isCredit,
    type: type,
  );
  return TaughtHistoryService.instance.bringIn(
    bankId: _coop.id,
    saved: [saved.pattern],
    replaced: saved.replaced,
  );
}

/// The right answers about the newest message.
final Map<SmsTemplateField, String> _right = {
  SmsTemplateField.account: '1000****5678',
  SmsTemplateField.amount: _amount(6),
  SmsTemplateField.counterparty: _names[2],
  SmsTemplateField.fee: '5.75',
  SmsTemplateField.balance: _balance(6),
  SmsTemplateField.reference: 'FT26306X9',
};

/// The slip people make: the balance tapped as the amount.
final Map<SmsTemplateField, String> _swapped = {
  ..._right,
  SmsTemplateField.amount: _balance(6),
  SmsTemplateField.balance: _amount(6),
};

Future<void> _save(Transaction transaction) => TransactionRepository()
    .saveTransaction(transaction, skipAutoCategorization: true);

Future<int> _category(String flow) async {
  final repository = CategoryRepository();
  await repository.ensureSeeded();
  return (await repository.getCategories())
      .firstWhere((category) => category.flow == flow)
      .id!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_taught_corrections_test'));

  test(
      'the right answers put saved payments right; the category, the note and '
      'a name the person typed stay', () async {
    final type = await _begin();
    expect((await _teach(type, _swapped)).added, 6);
    var all = await payments();
    expect(all.last.amount, 8940.15, reason: 'the slip');
    final account = (await AccountRepository().getAccounts())
        .singleWhere((account) => account.bank == listedBankId);
    expect(account.balance, 106.5, reason: 'the slip');

    final food = await _category('expense');
    await _save(all[0].copyWith(note: 'Rent', categoryId: food));
    await _save(all[1].copyWith(receiver: 'My landlord'));

    final result = await _teach(type, _right);
    expect(result.fixed, 6);
    expect(result.added, 0);
    expect(result.leftAlone, 0);
    all = await payments();
    expect(all, hasLength(6));
    expect([for (final p in all) p.amount],
        [101.5, 102.5, 103.5, 104.5, 105.5, 106.5]);
    expect(all.last.currentBalance, '8940.15');
    expect(all[0].note, 'Rent');
    expect(all[0].categoryId, food);
    expect(all[0].receiver, 'SELAM CAFE PLC');
    expect(all[1].receiver, 'My landlord');
    final after = (await AccountRepository().getAccounts())
        .singleWhere((account) => account.bank == listedBankId);
    expect(after.balance, 8940.15);

    // Nothing left to do.
    expect((await _teach(type, _right)).isEmpty, isTrue);
  });

  test('a payment that turns around: its name moves along, its category goes',
      () async {
    final type = await _begin();
    await _teach(type, _right, isCredit: true);
    var all = await payments();
    expect(all.first.type, 'CREDIT');
    expect(all.first.creditor, 'SELAM CAFE PLC');
    final salary = await _category('income');
    await _save(all[0].copyWith(categoryId: salary, note: 'For the office'));
    await _save(all[1].copyWith(creditor: 'My landlord'));

    expect((await _teach(type, _right)).fixed, 6);
    all = await payments();
    expect({for (final p in all) p.type}, {'DEBIT'});
    expect(all[0].receiver, 'SELAM CAFE PLC');
    expect(all[0].creditor, isNull);
    expect(all[0].categoryId, isNull, reason: 'it was one for money in');
    expect(all[0].note, 'For the office');
    expect(all[1].receiver, 'My landlord');
    expect(all[1].creditor, isNull);

    // Money in by a slip, and back: the categories are back too.
    final food = await _category('expense');
    await _save(all[2].copyWith(categoryId: food));
    expect((await _teach(type, _right, isCredit: true)).fixed, 6);
    all = await payments();
    expect((all[0].categoryId, all[2].categoryId), (salary, null));
    expect((await _teach(type, _right)).fixed, 6);
    all = await payments();
    expect((all[0].categoryId, all[2].categoryId), (null, food));
  });

  test('a name and a fee that were skipped the first time are filled in',
      () async {
    final type = await _begin();
    await _teach(
      type,
      {..._right}
        ..remove(SmsTemplateField.counterparty)
        ..remove(SmsTemplateField.fee),
    );
    var all = await payments();
    await _save(all[1].copyWith(receiver: 'My landlord'));

    expect((await _teach(type, _right)).fixed, 6);
    all = await payments();
    expect(all[0].receiver, 'SELAM CAFE PLC');
    expect(all[0].serviceCharge, 5.75);
    expect(all[1].receiver, 'My landlord');
    expect(all[1].serviceCharge, 5.75);
  });

  test('a split payment and one with a reimbursement are left alone', () async {
    final type = await _begin();
    await _teach(type, _swapped);
    final before = await payments();
    final food = await _category('expense');
    await _save(
      before[0].copyWith(
        categorySplits: [
          TransactionCategorySplit(categoryId: food, amountMinor: 500000),
          TransactionCategorySplit(
            categoryId: food + 1,
            amountMinor: before[0].amountMinor - 500000,
          ),
        ],
      ),
    );
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('reimbursement_allocations', {
      'reimbursementTransactionReference': 'someone paid back',
      'expenseTransactionReference': before[1].reference,
      'appliedAmount': 50.0,
      'createdAt': now,
      'updatedAt': now,
    });

    final result = await _teach(type, _right);
    expect(result.fixed, 4);
    expect(result.leftAlone, 2);
    final all = await payments();
    expect(all[0].amount, before[0].amount);
    expect(all[0].hasCategorySplit, isTrue);
    expect(all[1].amount, before[1].amount);
    expect(all[2].amount, 103.5);
  });

  test('a loan follows its payment, but not into the other direction',
      () async {
    final type = await _begin();
    await _teach(type, _swapped);
    final loans = LoanDebtRepository();
    await loans.upsertTransactionPerson(
      transactionReference: (await payments())[0].reference,
      personName: 'Hana',
      direction: LoanDebtDirection.lent,
    );
    expect((await _teach(type, _right)).fixed, 6);
    expect((await payments())[0].amount, 101.5);

    final turned = await _teach(type, _right, isCredit: true);
    expect(turned.fixed, 5);
    expect(turned.leftAlone, 1);
    expect((await payments())[0].type, 'DEBIT');
  });

  test('money taken from an ATM is put right in Cash as well', () async {
    await _begin();
    final at = DateTime.now().add(const Duration(minutes: 1));
    final withdrawal = sms(
      _sender,
      'Dear Customer, you have withdrawn ETB 500.00 from Bole ATM with your '
      'account 1000****5678. Balance: ETB 8,000.15. Ref: FT26399X9',
      at,
    );
    final type = [withdrawal];
    const right = {
      SmsTemplateField.amount: '500.00',
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.balance: '8,000.15',
      SmsTemplateField.reference: 'FT26399X9',
    };
    await teach(
      _coop,
      withdrawal,
      {
        ...right,
        SmsTemplateField.amount: '8,000.15',
        SmsTemplateField.balance: '500.00',
      },
      isCredit: false,
      type: type,
    );
    // It comes in live, and goes to Cash.
    await SmsService.processMessage(
      withdrawal.body,
      _sender,
      messageDate: at,
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    Future<List<double>> cash() async => [
          for (final p in await payments())
            if (p.bankId == CashConstants.bankId) p.amount,
        ];
    expect(await cash(), [8000.15]);

    await freshInbox(type);
    expect((await _teach(type, right)).fixed, 1);
    expect(await cash(), [500.0]);

    // It turns out to be money that came in: then nothing went to Cash.
    expect((await _teach(type, right, isCredit: true)).fixed, 1);
    expect(await cash(), isEmpty);
  });

  test('what was put right goes to Data Sync too', () async {
    final type = await _begin();
    await _teach(type, _right);
    final all = await payments();
    // One of them went to Cash as well.
    final cash = CashConstants.buildAtmReference(all.last.reference);
    await _save(
      Transaction(
        amount: all.last.amount,
        reference: cash,
        time: all.last.time,
        bankId: CashConstants.bankId,
        type: 'CREDIT',
      ),
    );
    final sync = DataSyncRepository();
    final now = DateTime.now();
    final destination = await sync.insertDestination(
      SyncDestination(
        name: 'My sheet',
        baseUrl: 'https://example.com',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await sync.insertRule(
      SyncRule(
        destinationId: destination,
        name: 'Payments',
        entity: SyncEntity.transactions,
        pathTemplate: '/',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      ),
    );
    DataSyncSettingsService.cachedEnabled = true;
    addTearDown(() => DataSyncSettingsService.cachedEnabled = false);

    // It was money that came in, so nothing went to Cash.
    expect((await _teach(type, _right, isCredit: true)).fixed, 6);
    final db = await DatabaseHelper.instance.database;
    expect(
      {
        for (final row in await db.query('sync_outbox'))
          '${row['op']} ${row['entityRef']}',
      },
      {for (final p in all) 'upsert ${p.reference}', 'delete $cash'},
    );
  });

  test(
      'a long SMS that lost a space on arrival is the same one in the inbox: '
      'put right, not added again', () async {
    await _begin();
    String body(int day) =>
        'Dear Customer, your account 1000****5678 has been debited with ETB '
        '${_amount(day)} to ${_names[day % 4]} on $day/11/2026. Balance: ETB '
        '${_balance(day)}. Thank you for banking with us.';
    final type = [
      sms(_sender, body(8), _day(8)),
      sms(_sender, body(7), _day(7))
    ];
    await freshInbox(type);
    final right = {
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.amount: _amount(8),
      SmsTemplateField.counterparty: _names[0],
      SmsTemplateField.balance: _balance(8),
    };
    await teach(
      _coop,
      type.first,
      {
        ...right,
        SmsTemplateField.amount: _balance(8),
        SmsTemplateField.balance: _amount(8),
      },
      isCredit: false,
      type: type,
    );
    await SmsService.processMessage(
      body(8).replaceFirst('Thank you', 'Thankyou'),
      _sender,
      messageDate: _day(8).subtract(const Duration(seconds: 4)),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect((await payments()).single.amount, 8920.15);

    final result = await _teach(type, right);
    expect(result.fixed, 1);
    expect((await payments()).last.amount, 108.5);
    expect(
      [for (final p in await payments()) p.amount].where((a) => a == 108.5),
      hasLength(1),
    );
  });

  test('the same words weeks later are another payment', () async {
    await _begin();
    const body = 'Dear Customer, your account 1000****5678 has been debited '
        'with ETB 30.00 for this month. Thank you for banking with us.';
    final november = sms(_sender, body, _day(8));
    await freshInbox([november]);
    const right = {
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.amount: '30.00',
    };
    await teach(_coop, november, right, isCredit: false, type: [november]);
    // October's lost a space on arrival, and is gone from the phone.
    await SmsService.processMessage(
      body.replaceFirst('Thank you', 'Thankyou'),
      _sender,
      messageDate: DateTime(2026, 10, 8, 9),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(await payments(), hasLength(1));
    expect((await _teach([november], right)).added, 1);
    expect(await payments(), hasLength(2));
  });

  test(
      "the phone's number for a message only counts when nothing else is "
      'known of it', () async {
    final type = await _begin();
    await _teach(type, _swapped);
    final all = await payments();
    final db = await DatabaseHelper.instance.database;
    await db.update(
      'transactions',
      {'sourceFingerprint': null},
      where: 'reference = ?',
      whereArgs: [all[0].reference],
    );
    await db.delete(
      'transaction_source_sms',
      where: 'transactionReference = ?',
      whereArgs: [all[0].reference],
    );
    // Restored from another phone, where the number was another message's.
    await _save(
      Transaction(
        amount: 77,
        reference: 'FT26777X9',
        time: _day(2).toIso8601String(),
        bankId: listedBankId,
        type: 'DEBIT',
        sourceType: 'sms',
        sourceMessageId: all[1].sourceMessageId,
        sourceFingerprint: '00000000000000ff',
      ),
    );

    final result = await _teach(type, _right);
    expect(result.fixed, 6);
    expect(result.added, 0);
    expect({for (final p in await payments()) p.amount},
        {77.0, 101.5, 102.5, 103.5, 104.5, 105.5, 106.5});
  });

  test('older answers that stayed behind count for what was deleted too',
      () async {
    final type = await _begin();
    Future<PaymentsImportResult> save(String regex) async {
      final saved = await CustomPatternService.instance.savePattern(
        source: sourceOf(type, bank: _coop),
        bank: _coop,
        result: SmsTemplateBuildResult(
          regex: regex,
          skeleton: '',
          values: const {},
        ),
        isCredit: false,
        exampleBody: type.first.body,
        typeMessages: type,
      );
      expect(saved.replaced, isEmpty);
      return TaughtHistoryService.instance.bringIn(
        bankId: listedBankId,
        saved: [saved.pattern],
        replaced: saved.replaced,
      );
    }

    const all = r'debited with ETB (?<amount>[\d.]+) ';
    expect((await save(all)).added, 6);
    await deleteLikeTheUser([(await payments()).last]);
    // Reads the newer half only, so the first answers stay behind it.
    const newer = '$all.*?on [456]/11.*?Ref: (?<reference>\\w+)';
    expect((await save(newer)).added, 0);
    expect(await payments(), hasLength(5));
  });

  test('an account added without its old payments still gets corrections',
      () async {
    final type = await _begin();
    await _teach(type, _swapped);
    // As if the account had been added with the switch off just now.
    await AccountRepository().deleteAccount('1000123455678', listedBankId);
    expect(await payments(), isEmpty);
    await registerWithoutOldPayments(listedBankId, '1000123455678');
    final later = sms(
      _sender,
      _debit(7).body,
      DateTime.now().add(const Duration(minutes: 5)),
    );
    await freshInbox([later, ...type]);
    await SmsService.processMessage(
      later.body,
      _sender,
      messageDate: later.date,
      sourceMessageId: later.id,
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect((await payments()).single.amount, 8930.15);

    final result = await _teach(type, _right);
    expect(result.fixed, 1);
    expect(result.added, 0);
    expect((await payments()).single.amount, 107.5);
  });

  test('closed right after Save: adding another account does the corrections',
      () async {
    final type = await _begin();
    await _teach(type, _swapped);
    await teach(_coop, type.first, _right, isCredit: false, type: type);
    expect((await payments()).last.amount, 8940.15);

    final imported = Completer<void>();
    await AccountRegistrationService().registerAccount(
      accountNumber: '1000777779911',
      accountHolderName: 'Abebe Kebede',
      bankId: listedBankId,
      onSyncComplete: imported.complete,
    );
    await imported.future;
    for (var i = 0; i < 200; i++) {
      if ((await UnfinishedImports.left()).isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect([for (final p in await payments()) p.amount],
        [101.5, 102.5, 103.5, 104.5, 105.5, 106.5]);
  });

  test('closed between the corrections and the new payments: done once later',
      () async {
    final type = await _begin();
    // Reads only the older half of the messages, and reads them wrong.
    Future<SavedPattern> save(String regex) =>
        CustomPatternService.instance.savePattern(
          source: sourceOf(type, bank: _coop),
          bank: _coop,
          result: SmsTemplateBuildResult(
            regex: regex,
            skeleton: '',
            values: const {},
          ),
          isCredit: false,
          exampleBody: type.last.body,
          typeMessages: type,
        );
    final wrong = await save(
      r'on [123]/11.*?Balance: ETB (?<amount>[\d.]*\d)\. '
      r'Ref: (?<reference>\w+)',
    );
    final service = TaughtHistoryService.instance;
    await service.bringIn(
      bankId: listedBankId,
      saved: [wrong.pattern],
      replaced: wrong.replaced,
    );
    expect(await payments(), hasLength(3));

    final right = await save(
      r'debited with ETB (?<amount>[\d.]+) .*?Balance: ETB '
      r'(?<balance>[\d.]*\d)\. Ref: (?<reference>\w+)',
    );
    final db = await DatabaseHelper.instance.database;
    await db.execute('''
      CREATE TRIGGER closed BEFORE INSERT ON transactions
      BEGIN SELECT RAISE(ABORT, 'closed'); END
    ''');
    await service.bringIn(
      bankId: listedBankId,
      saved: [right.pattern],
      replaced: right.replaced,
    );
    expect([for (final p in await payments()) p.amount], [101.5, 102.5, 103.5]);
    expect(await UnfinishedImports.left(), hasLength(1));

    await db.execute('DROP TRIGGER closed');
    await service.finishUnfinished();
    expect([for (final p in await payments()) p.amount],
        [101.5, 102.5, 103.5, 104.5, 105.5, 106.5]);
    expect(await UnfinishedImports.left(), isEmpty);
  });
}
