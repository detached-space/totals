import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/add_unread_payment.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/services/notification_intent_bus.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// "Yes" on "Was this a transaction?": from the notification to the payment in
/// Totals.

const _sender = 'COOPayEBIRR';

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

final _type = [
  _debit(1, '140.50', '8,960.15'),
  _debit(2, '99.25', '9,100.65'),
  _debit(3, '12.75', '9,199.90'),
];
final _messages = [..._type, _credit(4), _credit(5)];

const _taps = {
  SmsTemplateField.amount: '140.50',
  SmsTemplateField.account: '1000****5678',
  SmsTemplateField.balance: '8,960.15',
};

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');
const _notAdded =
    'Not added yet. You can add it later in Tools, under Failed Parsings.';

/// The question about [message], the way it comes up when one arrives.
Future<String> _asked(InboxSms message, {String? body}) async =>
    FailedParseReviewService.instance.storeCandidate(
      bank: await bankWithId(listedBankId),
      address: _sender,
      body: body ?? message.body,
      messageDate: message.date,
    );

Future<List<String>> _waiting() async => [
      for (final failed in await FailedParseRepository().getAll()) failed.body,
    ];

/// Home, with a button in place of the notification's.
class _Home extends StatelessWidget {
  const _Home(this.question);

  final FailedParseReviewQuestion question;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: TextButton(
          onPressed: () => addUnreadPayment(context, question),
          child: const Text('Yes'),
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_add_unread_payment_test'));

  /// Opens Home and says "Yes" to the question about [message], which came in
  /// as [body].
  Future<void> sayYes(
    WidgetTester tester,
    InboxSms message, {
    String? body,
    Future<void> Function()? before,
  }) async {
    final question = await tester.runAsync(() async {
      await freshPhone(_messages);
      await addAccount(listedBankId, '1000123455678');
      final id = await _asked(message, body: body);
      await before?.call();
      return FailedParseReviewService.instance.confirmCandidate(id);
    });
    await openPage(tester, _Home(question!));
    await settle(tester, shown: find.text('Yes'));
    // Saves wait for each other, so one that begins on the test's fake clock
    // would hold up the next test.
    await tester.runAsync(() => tester.tap(find.text('Yes')));
  }

  screenTest('it opens the questions about this very message, and adds it',
      (tester) async {
    // On its way in, it lost a space. The phone's copy has it.
    final arrived = _type.first.body.replaceFirst('branch. ', 'branch.');
    await sayYes(tester, _type.first, body: arrived);
    await settle(tester, shown: question);
    expect(find.text('Did money come in or go out?'), findsOneWidget);
    expect(questionPage(tester).example.body, _type.first.body);
    expect(questionPage(tester).bank.id, listedBankId);
    // It's kept from the first tap on.
    expect(await tester.runAsync(_waiting), [arrived]);

    await answerAndSave(tester, _taps);
    // The others like it come with it.
    await settle(tester, shown: find.text('Saved. 3 payments added.'));
    expect(await tester.runAsync(payments), hasLength(3));
    expect(await tester.runAsync(_waiting), isEmpty);

    // From here on the bank's page is a page like any other.
    await tester.tap(find.text('Teach'));
    await settle(tester, shown: question);
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    expect(find.byType(TeachKindsPage), findsOneWidget);

    await tester.pageBack();
    await settle(tester, gone: find.byType(TeachKindsPage));
    expect(find.text('Yes'), findsOneWidget);
    expect(find.text(_notAdded), findsNothing);
    expect(await tester.runAsync(payments), hasLength(3));
  });

  screenTest('a message that was deleted on the phone is added too',
      (tester) async {
    final gone = _debit(0, '55.40', '8,904.75');
    await sayYes(tester, gone);
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, gone.body);
    await answerAndSave(tester, {
      SmsTemplateField.amount: '55.40',
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.balance: '8,904.75',
    });
    await settle(tester, shown: find.text('Saved. 3 payments added.'));
    await tester.pageBack();
    await settle(tester, gone: find.byType(TeachKindsPage));
    var waiting = [gone.body];
    for (var i = 0; i < 100 && waiting.isNotEmpty; i++) {
      await settle(tester);
      waiting = (await tester.runAsync(_waiting))!;
    }
    expect(waiting, isEmpty);
    final amounts = await tester.runAsync(() async => [
          for (final payment in await payments()) payment.amount,
        ]);
    expect(amounts, contains(55.40));
    expect(find.text(_notAdded), findsNothing);
  });

  screenTest('going back halfway keeps the message, and says where it is',
      (tester) async {
    await sayYes(tester, _type.first);
    await settle(tester, shown: question);
    await leaveQuestions(tester);
    // It was opened on the real clock, so it goes on that one too.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    // While the question is still on its way out, nothing of the bank's page
    // shows behind it.
    expect(question, findsOneWidget);
    expect(find.text('Start'), findsNothing);
    await settle(tester, shown: find.text(_notAdded), gone: question);
    expect(find.byType(TeachKindsPage), findsNothing);
    expect(find.text('Yes'), findsOneWidget);
    expect(await tester.runAsync(_waiting), [_type.first.body]);
    expect(await tester.runAsync(payments), isEmpty);
  });

  screenTest('"No money came in or went out" leaves nothing to do',
      (tester) async {
    await sayYes(tester, _type.first);
    await settle(tester, shown: question);
    await leaveQuestions(tester, const TeachNotAPayment());
    await settle(tester, gone: question);
    await tester.pageBack();
    await settle(tester, gone: find.byType(TeachKindsPage));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(_notAdded), findsNothing);
    expect(await tester.runAsync(payments), isEmpty);
  });

  screenTest('nothing is asked about a message Totals can read by now',
      (tester) async {
    await sayYes(
      tester,
      _type.first,
      // Taught in the meantime, but nothing came in with it.
      before: () async => teach(
        await bankWithId(listedBankId),
        _type.first,
        _taps,
        isCredit: false,
        type: _type,
      ),
    );
    await settle(tester, shown: find.text('This payment is in Totals now.'));
    expect(question, findsNothing);
    expect(await tester.runAsync(payments), hasLength(1));
    expect(await tester.runAsync(_waiting), isEmpty);
  });

  group('the notification', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        return call.method == 'initialize' ? true : null;
      });
    });

    Future<Map<Object?, Object?>> show(String id) async {
      await NotificationService.instance.showFailedParseReviewNotification(
        reviewId: id,
        bankName: 'CBO',
        messageBody: _type.first.body,
      );
      return calls.lastWhere((call) => call.method == 'show').arguments as Map;
    }

    /// What the phone tells the app when it opens it for a tap.
    Future<NotificationIntent?> tapped({String? actionId, Object? payload}) {
      final intent = NotificationIntentBus.instance.stream
          .cast<NotificationIntent?>()
          .first
          .timeout(const Duration(seconds: 1), onTimeout: () => null);
      messenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('didReceiveNotificationResponse', <String, Object?>{
            'notificationId': 1,
            'actionId': actionId,
            'payload': payload,
            'notificationResponseType': actionId == null ? 0 : 1,
          }),
        ),
        (_) {},
      );
      return intent;
    }

    test('"Yes" opens the app on this message, "No" does not', () async {
      final shown = await show('abc');
      final android = shown['platformSpecifics'] as Map;
      final [yes, no] = [
        for (final action in android['actions'] as List) action as Map,
      ];
      expect(yes['title'], 'Yes');
      expect(yes['showsUserInterface'], isTrue);
      expect(yes['cancelNotification'], isTrue);
      expect(no['title'], 'No');
      expect(no['showsUserInterface'], isFalse);

      final intent = await tapped(actionId: yes['id'] as String);
      expect((intent as AddUnreadPaymentIntent).questionId, 'abc');
      // A tap on the question itself does the same.
      final onIt = await tapped(payload: shown['payload']);
      expect((onIt as AddUnreadPaymentIntent).questionId, 'abc');
      expect(await tapped(actionId: no['id'] as String), isNull);
    });

    test('a question about a payment that came in goes away', () async {
      await freshPhone(_messages);
      await addAccount(listedBankId, '1000123455678');
      final ids = [for (final message in _type) await _asked(message)];
      final other = await _asked(_credit(4));
      await teachAndBringIn(
        await bankWithId(listedBankId),
        _type,
        _taps,
        isCredit: false,
      );
      expect(await payments(), hasLength(3));
      expect(calls.where((call) => call.method == 'cancel'), hasLength(3));
      final review = FailedParseReviewService.instance;
      for (final id in ids) {
        expect(await review.confirmCandidate(id), isNull);
      }
      // Totals still can't read this one.
      expect(await review.confirmCandidate(other), isNotNull);
    });
  });
}
