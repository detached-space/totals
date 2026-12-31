import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';

/// A made-up inbox in place of the phone's. The phone's part, asking for
/// senders and for the messages of one, is what's made up; putting a bank's
/// messages together is the app's own code.
class MadeUpInbox extends SmsInbox {
  MadeUpInbox(this.messages);

  List<InboxSms> messages;

  /// When set, a bank's messages are only given after it.
  Future<void>? gate;

  /// The same for the whole inbox.
  Future<void>? allGate;

  /// Whether Totals isn't allowed to read SMS.
  bool isClosed = false;

  /// How often a bank's senders were asked for.
  int reads = 0;

  @override
  Future<List<InboxSms>> all() async {
    await allGate;
    if (isClosed) throw StateError('No permission');
    return _newestFirst(messages);
  }

  @override
  Future<Set<String>> senders() async {
    reads++;
    await gate;
    return {for (final sms in messages) sms.address};
  }

  @override
  Future<List<InboxSms>> from(String address, {DateTime? since}) async =>
      _newestFirst([
        for (final sms in messages)
          if (sms.address == address &&
              (since == null || !sms.date!.isBefore(since)))
            sms,
      ]);

  List<InboxSms> _newestFirst(List<InboxSms> messages) =>
      [...messages]..sort((a, b) => b.date!.compareTo(a.date!));
}

var _nextSmsId = 1000;

InboxSms sms(String address, String body, DateTime date) =>
    InboxSms(address: address, body: body, date: date, id: _nextSmsId++);

/// What the app's notifications said, as `title: body`.
final List<String> notifications = <String>[];

/// For `setUpAll`: a database folder of its own, since other test files open
/// totals.db at the same time, and a phone that allows SMS and shows
/// notifications.
Future<void> preparePhone(String folder) async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  await databaseFactoryFfi
      .setDatabasesPath('${Directory.systemTemp.path}/$folder');
  // Without it there are no shared expenses to look at.
  dotenv.loadFromString(
    envString: 'SHARED_EXPENSES_URL=http://localhost.invalid',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('flutter.baseflow.com/permissions/methods'),
    (call) async => call.method == 'checkPermissionStatus' ? 1 : null,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dexterous.com/flutter/local_notifications'),
    (call) async {
      if (call.method == 'initialize') return true;
      if (call.method == 'show') {
        final arguments = call.arguments as Map;
        notifications.add('${arguments['title']}: ${arguments['body']}');
      }
      return null;
    },
  );
}

/// For `setUp`: a phone the app was just installed on, with [messages].
Future<MadeUpInbox> freshPhone([List<InboxSms> messages = const []]) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  DataSyncSettingsService.cachedEnabled = false;
  AccountSyncStatusService.instance.clearAll();
  PaymentsImportTracker.instance.reset();
  notifications.clear();
  await DatabaseHelper.instance.close();
  final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
  await databaseFactoryFfi.deleteDatabase(path);
  await DatabaseHelper.instance.database;
  await seedListedBank();
  SmsService.invalidateIgnoredKinds();
  await CustomPatternService.instance.refreshAfterRestore();
  final inbox = MadeUpInbox([...messages]);
  SmsInbox.instance = inbox;
  addTearDown(() => SmsInbox.instance = SmsInbox());
  return inbox;
}

Future<Account> addAccount(
  int bankId,
  String number, {
  String holder = 'Abebe Kebede',
  double balance = 0,
}) async {
  final account = Account(
    accountNumber: number,
    bank: bankId,
    balance: balance,
    accountHolderName: holder,
  );
  await AccountRepository().saveAccount(account);
  return account;
}

/// Deletes payments the way the app does it when the user asks for it.
Future<void> deleteLikeTheUser(Iterable<Transaction> payments) async {
  final provider = TransactionProvider();
  addTearDown(provider.dispose);
  await provider.deleteTransactionsByReferences([
    for (final payment in payments) payment.reference,
  ]);
}

/// Every payment in Totals, oldest first.
Future<List<Transaction>> payments() async => [
      ...(await TransactionRepository().getTransactions()).reversed,
    ];

/// [body] taught the way the questions do it: for each part, the words that
/// were tapped, the first and the last for a name of more than one.
SmsTemplateBuildResult answers(
  String body,
  Map<SmsTemplateField, String> taps, {
  required bool isCredit,
  Iterable<InboxSms> type = const [],
}) {
  final tokens = SmsTokenizer.tokenize(body.trim());
  final taken = <int>{};
  final fields = <SmsTemplateField, SmsTokenRange>{};
  for (final MapEntry(key: field, value: tapped) in taps.entries) {
    final words = tapped.split(' ');
    int find(String word, int from) {
      for (var i = from; i < tokens.length; i++) {
        if (tokens[i].text == word && !taken.contains(i)) return i;
      }
      throw StateError('No word "$word" left to tap');
    }

    final start = find(words.first, 0);
    final end = words.length == 1 ? start : find(words.last, start + 1);
    taken.addAll([for (var i = start; i <= end; i++) i]);
    fields[field] = SmsTokenRange(start, end);
  }
  return SmsTemplateBuilder.build(
    tokens: tokens,
    fields: fields,
    isCredit: isCredit,
    variableTokens: SmsTemplateAligner.variableTokenIndices(tokens, [
      for (final other in type)
        if (other.body.trim() != body.trim()) other.body,
    ]),
  );
}

/// The messages of one sender, as the list on Teach a bank has them.
TeachSource sourceOf(List<InboxSms> messages, {Bank? bank}) => TeachSource(
      key: bank == null
          ? 'sender:${messages.first.address.toLowerCase()}'
          : 'bank:${bank.id}',
      bank: bank,
      address: messages.first.address,
      messages: messages,
      transactionLikeCount: messages.length,
      patternCount: 0,
    );

/// Answers the questions about [example], one of the messages of [type], and
/// taps Save.
Future<SavedPattern> teach(
  Bank bank,
  InboxSms example,
  Map<SmsTemplateField, String> taps, {
  required bool isCredit,
  required List<InboxSms> type,
  TeachSource? source,
}) =>
    CustomPatternService.instance.savePattern(
      source: source ?? sourceOf(type, bank: bank),
      bank: bank,
      result: answers(example.body, taps, isCredit: isCredit, type: type),
      isCredit: isCredit,
      exampleBody: example.body.trim(),
      typeMessages: type,
    );

/// [teach], and the bank's old payments come in with it.
Future<PaymentsImportResult> teachAndBringIn(
  Bank bank,
  List<InboxSms> type,
  Map<SmsTemplateField, String> taps, {
  required bool isCredit,
  TeachSource? source,
}) async {
  final saved = await teach(
    bank,
    type.first,
    taps,
    isCredit: isCredit,
    type: type,
    source: source,
  );
  return TaughtHistoryService.instance.bringIn(
    bankId: bank.id,
    saved: [saved.pattern],
    replaced: saved.replaced,
  );
}

Future<Bank> bankWithId(int id) async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == id);

/// Add Account, until its old payments are there.
Future<void> registerWithOldPayments(
  int bankId,
  String number, {
  String holder = 'Abebe Kebede',
}) async {
  final done = Completer<void>();
  await AccountRegistrationService().registerAccount(
    accountNumber: number,
    accountHolderName: holder,
    bankId: bankId,
    onSyncComplete: done.complete,
  );
  await done.future;
}

/// Puts other messages on the phone, with everything in Totals as it was.
Future<MadeUpInbox> freshInbox(List<InboxSms> messages) async {
  final inbox = MadeUpInbox([...messages]);
  SmsInbox.instance = inbox;
  await CustomPatternService.instance.refreshAfterRestore();
  return inbox;
}

/// Add Account with the switch for old messages off.
Future<void> registerWithoutOldPayments(int bankId, String number) =>
    AccountRegistrationService().registerAccount(
      accountNumber: number,
      accountHolderName: 'Abebe Kebede',
      bankId: bankId,
      syncPreviousSms: false,
    );
