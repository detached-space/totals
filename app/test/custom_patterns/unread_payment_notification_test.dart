import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/lock_screen.dart';
import 'package:totals/_redesign/screens/redesign_shell.dart';
import 'package:totals/providers/budget_provider.dart';
import 'package:totals/providers/insights_provider.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/screens/failed_parses_page.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// "Yes" on "Was this a transaction?", through the whole app: closed and
/// locked, then open.

const _sender = 'COOPayEBIRR';
const _codec = StandardMethodCodec();
const _notifications =
    MethodChannel('dexterous.com/flutter/local_notifications');

InboxSms _debit(int day, String amount, String balance) => sms(
      _sender,
      'Dear Customer, ETB $amount debited from 1000****5678 at branch. '
      'Balance: ETB $balance.',
      DateTime.now().subtract(Duration(days: day)),
    );

InboxSms _credit(int day) => sms(
      _sender,
      'Your account 1000****5678 was credited with ETB 70$day.00 by HANA GIRMA. '
      'Balance: ETB 9,1$day.40.',
      DateTime.now().subtract(Duration(days: day)),
    );

Future<String> _asked(InboxSms message) async =>
    FailedParseReviewService.instance.storeCandidate(
      bank: await bankWithId(listedBankId),
      address: _sender,
      body: message.body,
      messageDate: message.date,
    );

Future<List<String>> _waiting() async => [
      for (final failed in await FailedParseRepository().getAll()) failed.body,
    ];

/// What the phone says about a tap on "Yes".
Map<String, Object?> _yes(String questionId) => {
      'notificationId': 1,
      'actionId': 'fp|yes|$questionId',
      'payload': 'fp|yes|$questionId',
      'notificationResponseType': 1,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() async {
    await preparePhone('totals_unread_payment_notification_test');
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => call.method == 'check' ? ['none'] : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (call) async => null,
    );
  });

  testWidgets('it leads from the notification to the questions',
      (tester) async {
    final first = _debit(1, '140.50', '8,960.15');
    final second = _credit(4);
    late String firstId;
    await tester.runAsync(() async {
      await freshPhone([first, _debit(2, '99.25', '9,100.65'), second]);
      await addAccount(listedBankId, '1000123455678');
      firstId = await _asked(first);
    });

    // The app was closed: the tap starts it, and the phone asks to unlock it.
    messenger.setMockMethodCallHandler(_notifications, (call) async {
      return switch (call.method) {
        'initialize' => true,
        'getNotificationAppLaunchDetails' => {
            'notificationLaunchedApp': true,
            'notificationResponse': _yes(firstId),
          },
        _ => null,
      };
    });
    final unlocked = Completer<bool>();
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/local_auth'),
      (call) async => switch (call.method) {
        'getAvailableBiometrics' => ['fingerprint'],
        'authenticate' => unlocked.future,
        _ => true,
      },
    );
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(
              create: (_) => ThemeProvider(initialThemeMode: ThemeMode.light),
            ),
            ChangeNotifierProvider(create: (_) => TransactionProvider()),
            ChangeNotifierProvider(create: (_) => BudgetProvider()),
            ChangeNotifierProxyProvider<TransactionProvider, InsightsProvider>(
              create: (context) =>
                  InsightsProvider(txProvider: context.read()),
              update: (_, transactions, insights) =>
                  insights!..txProvider = transactions,
            ),
            ChangeNotifierProvider.value(
              value: AccountSyncStatusService.instance,
            ),
          ],
          child: const MaterialApp(home: RedesignShell()),
        ),
      ),
    );
    await settle(tester, shown: find.byType(RedesignLockScreen));
    var waiting = <String>[];
    for (var i = 0; i < 100 && waiting.isEmpty; i++) {
      await settle(tester);
      waiting = (await tester.runAsync(_waiting))!;
    }
    // Kept, should the app never get unlocked. Nothing of it shows yet.
    expect(waiting, [first.body]);
    expect(find.byType(RedesignLockScreen), findsOneWidget);
    expect(question, findsNothing);

    unlocked.complete(true);
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, first.body);

    // Straight back to Home, which says where the payment is.
    await leaveQuestions(tester);
    await settle(
      tester,
      shown: find.textContaining('Not added yet.'),
      gone: question,
    );
    expect(find.byType(TeachKindsPage), findsNothing);

    Future<void> tapYes(String questionId) => tester.runAsync(
          () => messenger.handlePlatformMessage(
            _notifications.name,
            _codec.encodeMethodCall(
              MethodCall('didReceiveNotificationResponse', _yes(questionId)),
            ),
            (_) {},
          ),
        );

    // The app is open: another message leads straight to its own questions.
    final secondId = await tester.runAsync(() => _asked(second));
    await tapYes(secondId!);
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, second.body);
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    expect(find.byType(TeachKindsPage), findsNothing);

    // Answered, it is in Totals, and "See your payments" lists it. This is the
    // first time that Money opens.
    await tapYes((await tester.runAsync(() => _asked(second)))!);
    await settle(tester, shown: question);
    await answerAndSave(
      tester,
      const {
        SmsTemplateField.account: '1000****5678',
        SmsTemplateField.amount: '704.00',
        SmsTemplateField.counterparty: 'HANA GIRMA',
        SmsTemplateField.balance: '9,14.40',
      },
      isCredit: true,
    );
    await settle(tester, shown: bigButton('See your payments'));
    await tester.runAsync(() => tester.tap(bigButton('See your payments')));
    await settle(
      tester,
      shown: find.text('HANA GIRMA'),
      gone: find.byType(TeachKindsPage),
    );
    expect(find.textContaining('704.00'), findsOneWidget);
    // Back from there is the bank on Money.
    await tester.runAsync(() => tester.binding.handlePopRoute());
    await settle(
      tester,
      shown: find.text('CBO BALANCE'),
      gone: find.text('HANA GIRMA'),
    );
    expect(find.text('Reparse accounts'), findsOneWidget);

    // Asked and answered before: the list has it.
    await tapYes(firstId);
    await settle(tester, shown: find.byType(FailedParsesPage));
    expect(question, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
