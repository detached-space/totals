import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/services/notification_settings_service.dart';
import 'package:totals/services/sms_service.dart';

import 'listed_bank.dart';

/// A payment message from a bank with an account that Totals can't read.
const _unread = 'Dear Customer your Account ****5157 has been Credited with '
    'ETB 10.00 Ref: FT23345LPM5W. Your Current Balance is ETB 60.00.';

const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
const _notifications =
    MethodChannel('dexterous.com/flutter/local_notifications');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await databaseFactoryFfi.getDatabasesPath();
    await databaseFactoryFfi.setDatabasesPath('$dir/unread_payment_question');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;
    await seedListedBank();
  });

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(_permissions, null);
    messenger.setMockMethodCallHandler(_notifications, null);
  });

  void phoneShowsNotifications(bool shows) {
    // The plugin's numbers: 1 is granted, 0 denied.
    messenger.setMockMethodCallHandler(
      _permissions,
      (call) async =>
          call.method == 'checkPermissionStatus' ? (shows ? 1 : 0) : null,
    );
    // Showing one always seems to work, also when the phone hides it.
    messenger.setMockMethodCallHandler(
      _notifications,
      (call) async => call.method == 'initialize' ? true : null,
    );
  }

  Future<void> addAccount() => AccountRepository().saveAccount(
        Account(
          accountNumber: '1000123455157',
          bank: listedBankId,
          balance: 50,
          accountHolderName: 'Abebe Kebede',
        ),
      );

  Future<List<String>> listed() async => [
        for (final failed in await FailedParseRepository().getAll())
          failed.body,
      ];

  /// The message as it arrives while the app runs.
  Future<void> arrives() => SmsService.processMessage(
        _unread,
        'COOPayEBIRR',
        messageDate: DateTime(2026, 12, 1, 9),
        notifyUser: true,
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      );

  test('Totals asks about an unread payment, and lists it on "Yes" only',
      () async {
    phoneShowsNotifications(true);
    await addAccount();
    await arrives();
    expect(await listed(), isEmpty);
  });

  test('when the phone hides notifications, an unread payment is listed',
      () async {
    phoneShowsNotifications(false);
    await addAccount();
    await arrives();
    expect(await listed(), [_unread]);
  });

  test('when the question is switched off, an unread payment is listed',
      () async {
    phoneShowsNotifications(true);
    await NotificationSettingsService.instance
        .setFailedParseReviewNotificationsEnabled(false);
    await addAccount();
    await arrives();
    expect(await listed(), [_unread]);
  });

  test('"Yes" says which question it was, so the note can lead to the list',
      () async {
    final review = FailedParseReviewService.instance;
    final bank = await seedListedBank();
    Future<String> ask() => review.storeCandidate(
          bank: bank,
          address: 'COOPayEBIRR',
          body: _unread,
          messageDate: DateTime.now().subtract(const Duration(hours: 1)),
        );

    // No account at the bank anymore: nowhere to add it.
    expect(await review.confirmCandidate(await ask()), isNull);
    expect(await listed(), isEmpty);

    await addAccount();
    final question = await review.confirmCandidate(await ask());
    expect(question?.body, _unread);
    expect(question?.bankName, bank.shortName);
    expect(await listed(), [_unread]);
    expect(await review.confirmCandidate('gone'), isNull);
  });
}
