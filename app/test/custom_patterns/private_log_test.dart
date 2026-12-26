import 'dart:async';
import 'dart:io';

import 'package:another_telephony/telephony.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_service.dart';

import 'paired_sms_samples.dart';

/// `print` and `debugPrint` also write to the phone's log in a released app,
/// and that log can be read with a cable, a log tool or a bug report. So
/// nothing of a message, a payment or an account goes there.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what happens to a message is logged without the message', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      // A folder of its own: other test files open totals.db at the same time.
      await databaseFactoryFfi.setDatabasesPath(
        '${Directory.systemTemp.path}/totals_private_log_test',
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
    });

    test('taught, joined, read twice, unknown, unread and broken', () async {
      final patterns = CustomSmsPatternRepository();
      // One that doesn't compile: the error shows the pattern it came from.
      await patterns.insertPattern(CustomSmsPattern(
        bankId: lakeside.id,
        senderId: 'LAKESIDE',
        regex: 'Dear Abebe Kebede (',
        type: 'DEBIT',
        skeleton: 'Dear Abebe Kebede',
        hasAccount: false,
        exampleBody: '',
        createdAt: DateTime(2026, 8, 1),
      ));
      for (final pattern in taughtLakesidePatterns()) {
        await patterns.insertPattern(pattern);
      }

      final log = <String>[];
      final printer = debugPrint;
      debugPrint = (message, {wrapWidth}) => log.add(message ?? '');
      addTearDown(() => debugPrint = printer);
      await runZoned(
        () async {
          await AccountRepository().saveAccount(lakesideAccount);
          Future<void> receive(String body, String sender, int minute) =>
              SmsService.processMessage(
                body,
                sender,
                messageDate: DateTime(2026, 8, 12, 11, minute),
                allowRemoteBankFetch: false,
              );
          final notice =
              noticeOut('4321.09', 'HANA GIRMA DESTA', 'EC100028708889');
          await receive(notice, 'LAKESIDE', 47);
          await receive(alertOut('4321.09', '8765.43'), 'LAKESIDE', 48);
          await receive(notice, 'LAKESIDE', 47);
          await receive(
            noticeOut('75.31', 'SELAM TESFAYE', 'EC100028708889'),
            'LAKESIDE',
            58,
          );
          await receive('Your code is 998877, Hana', '+251911000333', 50);
          await receive(
            'Dear Abebe, ETB 6543.21 was sent to Dawit. Balance ETB 12.34',
            'LAKESIDE',
            51,
          );

          // The way a message comes in while Totals is closed.
          await onBackgroundMessage(
            // ignore: invalid_use_of_visible_for_testing_member
            SmsMessage.fromMap(<String, String>{
              'address': 'LAKESIDE',
              'body': alertIn('5432.10', '9876.54'),
              'date': '${DateTime(2026, 8, 12, 12).millisecondsSinceEpoch}',
            }, const [
              SmsColumn.ADDRESS,
              SmsColumn.BODY,
              SmsColumn.DATE,
            ]),
          );
        },
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => log.add(line),
        ),
      );
      // All of it did happen.
      expect(
        (await TransactionRepository().getTransactions())
            .where((payment) => payment.bankId == lakeside.id),
        hasLength(2),
      );
      expect(await FailedParseRepository().getAll(), hasLength(2));

      final text = log.join('\n');
      for (final secret in const [
        '4321.09', '8765.43', '75.31', '6543.21', '5432.1', '9876.54', //
        '12.34', '998877', 'HANA', 'SELAM', 'Dawit', 'Abebe', 'Kebede',
        '4201', '00703', 'EC1000', '+2519', 'Debited', 'transfered',
        '0070312370214201', '(?<',
      ]) {
        expect(
          text.toLowerCase(),
          isNot(contains(secret.toLowerCase())),
          reason: 'in the log',
        );
      }
    });
  });

  test('no log line in the app holds a message, a payment or an account', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/').substring('lib/'.length);
      final source = file.readAsStringSync();
      for (final call in _logCalls(source)) {
        for (final value in _valuesIn(call)) {
          if (_isPrivate(value) || (_isError(value) && _seesContent(path))) {
            found.add(
                '$path: $value in ${call.replaceAll(RegExp(r'\s+'), ' ')}');
          }
        }
      }
    }
    expect(found, isEmpty, reason: found.join('\n'));
  });
}

/// The `_...Log` helpers print too, but for the one that fills a list on the
/// screen.
final RegExp _logCall = RegExp(
  r'(?<![\w.])(?:print|debugPrint|_(?!addSystemLog)\w*[lL]og)\(',
);

/// The calls that write to the log, up to their closing bracket.
Iterable<String> _logCalls(String source) sync* {
  for (final match in _logCall.allMatches(source)) {
    final lineStart = source.lastIndexOf('\n', match.start) + 1;
    if (source.substring(lineStart, match.start).contains('//')) continue;
    var end = match.end;
    for (var open = 1; end < source.length && open > 0; end++) {
      if (source[end] == '(') open++;
      if (source[end] == ')') open--;
    }
    yield source.substring(match.start, end);
  }
}

/// What a call puts into its text, and what it prints as it is.
Iterable<String> _valuesIn(String call) sync* {
  for (final match in RegExp(r'\$(\w+)|\$\{([^}]*)\}').allMatches(call)) {
    yield (match.group(1) ?? match.group(2)!).trim();
  }
  final argument =
      call.substring(call.indexOf('(') + 1, call.length - 1).trim();
  if (RegExp(r'^[\w.]+$').hasMatch(argument)) yield argument;
}

/// Counts, types, field names and shortened ids say nothing about anyone.
final RegExp _harmless = RegExp(
  r'(?:\.length|\.runtimeType|\.isEmpty|\.statusCode|\.name)$|^_log\w+\('
  r'|\.keys\.join\(',
);

final RegExp _privateWord = RegExp(
  r'body|sms(?!s)|address|sender|amount|balance|spent|expense(?!Id)|income'
  r'|account|reference|\bref\b|creditor|receiver|counterparty|holder|person'
  r'|regex|skeleton|description|details|payload(?!Id)|text\b|groupName'
  r'|\.time\b|transaction|payment|\btx\b|actionId|\.title\b|\bname\b|code\b',
  caseSensitive: false,
);

bool _isPrivate(String value) =>
    !_harmless.hasMatch(value) && _privateWord.hasMatch(value);

bool _isError(String value) => RegExp(r'^(?:e|err|error|ex)$').hasMatch(value);

/// A database error shows the row that failed, and a format error the text it
/// couldn't read. In the files below an error comes from the network, the
/// bundled files or a permission.
bool _seesContent(String path) {
  const harmless = [
    'services/app_update_service.dart',
    'services/bank_config_service.dart',
    'services/data_sync/data_sync_scheduler.dart',
    'services/data_sync/outbound_http_client.dart',
    'services/notification_scheduler.dart',
    'services/shared_expense_crypto_service.dart',
    'services/shared_expense_vault_service.dart',
    'services/sms_config_service.dart',
    'services/totals_engine_client.dart',
    'services/widget_refresh_scheduler.dart',
  ];
  return !harmless.contains(path) &&
      RegExp('^(?:services|repositories|providers|utils|background|sms_handler)/')
          .hasMatch(path);
}
