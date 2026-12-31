import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/notification_intent_bus.dart';
import 'package:totals/services/notification_settings_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

const _sender = 'COOPayEBIRR';
const _names = ['ABEBE KEBEDE', 'SELAM CAFE PLC', 'HANA GIRMA'];

DateTime _at(int day) => DateTime(2026, 11, day, 9);

InboxSms _out(int day) => sms(
      _sender,
      'Dear Customer, your account 1000****5678 has been debited with ETB '
      '${100 + day}.50 to ${_names[day % 3]} on $day/11/2026. Balance: ETB '
      '${9000 - day * 10}.15. Ref: FT26${300 + day}X9',
      _at(day),
    );

/// Sorted in with [_out], but its answers don't read it.
InboxSms _parking(int day) => sms(
      _sender,
      'Dear Customer, your account 1000****5678 has been debited with ETB '
      '${20 + day}.00 for parking on $day/11/2026. Balance: ETB '
      '${9000 - day * 10}.15. Ref: FT26${300 + day}X9',
      _at(day),
    );

InboxSms _in(int day) => sms(
      _sender,
      'Dear Customer, ETB ${500 + day}.00 was credited to your account '
      '1000****5678 by ${_names[day % 3]}. Your balance is ETB '
      '${9000 + day * 10}.15. Thank you.',
      _at(day),
    );

InboxSms _code(int day) => sms(
      _sender,
      'Your login code is ${4000 + day}. Never give it to anyone.',
      _at(day),
    );

Map<SmsTemplateField, String> _outTaps(int day) => {
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.amount: '${100 + day}.50',
      SmsTemplateField.counterparty: _names[day % 3],
      SmsTemplateField.balance: '${9000 - day * 10}.15',
      SmsTemplateField.reference: 'FT26${300 + day}X9',
    };

Future<Bank> _coop() async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);

/// Opens the bank's page on a phone with [messages], newest first.
Future<MadeUpInbox> _open(
  WidgetTester tester,
  List<InboxSms> messages, {
  bool hasAccount = false,
  bool isFresh = true,
  bool addAccountNow = false,
  bool fromAddAccount = false,
}) async {
  late final TeachSource source;
  late final Bank bank;
  final inbox = await tester.runAsync(() async {
    final inbox =
        isFresh ? await freshPhone(messages) : await freshInbox(messages);
    if (hasAccount) await addAccount(listedBankId, '1000123455678');
    bank = await _coop();
    source = (await CustomPatternService.instance.loadSources())
        .firstWhere((source) => source.bank?.id == listedBankId);
    return inbox;
  });
  await openPage(
    tester,
    TeachKindsPage(
      source: source,
      bank: bank,
      addAccountNow: addAccountNow,
      fromAddAccount: fromAddAccount,
    ),
  );
  return inbox!;
}

Future<void> _back(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Back').last);
  await settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_teach_kinds_page_test'));

  screenTest(
      'opens on the first question, about the biggest type, and waits under '
      'it', (tester) async {
    await _open(tester, [
      for (var day = 9; day >= 5; day--) _out(day),
      _in(4),
      _code(3),
      _in(2),
    ]);
    await settle(tester, shown: question);
    final page = questionPage(tester);
    expect(page.example.body, _out(9).body);
    expect(page.siblings, hasLength(4));
    expect(page.leftOver, isFalse);
    // Only the two other payments. Verification codes stay out.
    expect(page.unreadElsewhere, hasLength(2));

    await leaveQuestions(tester);
    await settle(tester, gone: question);
    expect(find.text('Cooperative Bank of Oromia'), findsOneWidget);
    expect(
      find.text("Totals can't read these 7 payment messages yet."),
      findsOneWidget,
    );
    expect(
      find.text(
        'Answer a few questions about one of them. Then Totals can read most others like it.',
      ),
      findsOneWidget,
    );
    // The real messages, with their numbers.
    expect(find.text('NOT READ YET'), findsOneWidget);
    expect(find.text('5 messages'), findsOneWidget);
    expect(find.text('2 messages'), findsOneWidget);
    expect(find.textContaining('debited with ETB 109.50'), findsOneWidget);
    expect(find.text('ALREADY READ'), findsNothing);
    expect(
      find.text('Other messages, like codes and adverts'),
      findsNothing,
    );
    expect(find.textContaining('login code'), findsNothing);

    // One button, and a second tap on it opens nothing else.
    expect(find.byType(ElevatedButton), findsOneWidget);
    await tester.tap(bigButton('Start'));
    await tester.tap(bigButton('Start'), warnIfMissed: false);
    await settle(tester, shown: question);
    expect(find.byType(TeachMessagePage, skipOffstage: false), findsOneWidget);
    await leaveQuestions(tester);
    await settle(tester, gone: question);

    // Nothing was taught, so there's nothing to go on with.
    await _back(tester);
    expect(find.text('Open'), findsOneWidget);
    expect(lastResult, isNull);
  });

  screenTest(
      'the button under the finger that just saved takes no tap at first',
      (tester) async {
    await _open(tester, [_out(3), _out(2)]);
    await settle(tester, shown: question);
    await leaveQuestions(tester);
    // The page comes back, and the second of two taps lands on it.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(bigButton('Start'), warnIfMissed: false);
      await tester.pump();
    }
    expect(question.evaluate().length, lessThan(2));
    await settle(tester);
    expect(question, findsNothing);
    await tester.tap(bigButton('Start'));
    await settle(tester, shown: question);
  });

  screenTest(
      'after the first save one step is left, and the account brings the '
      'payments in', (tester) async {
    await _open(tester, [
      for (var day = 9; day >= 5; day--) _out(day),
      _parking(4),
      _in(3),
      _in(2),
      _code(1),
    ]);
    await settle(tester, shown: question);
    await answerAndSave(tester, _outTaps(9));
    await settle(tester, gone: question, shown: find.text('One step left'));
    expect(find.text('Saved.'), findsOneWidget);
    expect(
      find.text('Add your CBO account to see your payments.'),
      findsOneWidget,
    );
    expect(find.byType(ElevatedButton), findsOneWidget);
    expect(bigButton('Add Account'), findsOneWidget);
    // One thing on the page. The rest waits behind a closed row.
    expect(find.textContaining('debited'), findsNothing);
    await tester.tap(find.text('3 messages not read yet'));
    await settle(tester);
    expect(find.text('2 messages'), findsOneWidget);
    expect(find.text('1 message, worded differently'), findsOneWidget);
    expect(find.text('Teach'), findsNWidgets(2));

    // The form opens over this page, with the number from the SMS, and closes
    // back to it.
    await tester.tap(bigButton('Add Account'));
    final number = find.widgetWithText(TextField, 'Account Number');
    await settle(tester, shown: number);
    expect(tester.widget<TextField>(number).controller!.text, '1000****5678');
    await tester.enterText(number, '1000123455678');
    await tester.enterText(
      find.widgetWithText(TextField, 'Account Holder Name'),
      'Abebe Kebede',
    );
    await tester.pump();
    await tester.ensureVisible(bigButton('Add Account').last);
    await tester.tap(bigButton('Add Account').last);
    await settle(tester, shown: find.text('5 payments added.'));
    expect(
      find.text('Totals can read 5 of 8 payment messages.'),
      findsOneWidget,
    );
    expect(
      find.text(
        "You can stop here. When a message comes that Totals can't read, it asks you.",
      ),
      findsOneWidget,
    );
    expect(find.text('NOT READ YET'), findsOneWidget);
    expect(find.text('ALREADY READ'), findsOneWidget);
    expect(find.text('One step left'), findsNothing);
    expect(await tester.runAsync(payments), hasLength(5));

    final intents = <NotificationIntent>[];
    final listening = NotificationIntentBus.instance.stream.listen(intents.add);
    addTearDown(listening.cancel);
    await tester.tap(bigButton('See your payments'));
    await waitUntil(tester, () => intents.isNotEmpty);
    expect((intents.single as OpenBankPaymentsIntent).bankId, listedBankId);

    await _back(tester);
    expect(lastResult, listedBankId);
  });

  screenTest(
      'a new sender of a bank Totals reads: nothing counts as read before the '
      'first save', (tester) async {
    // Totals has a pattern for these, from Dashen's other sender.
    InboxSms debited(int day) => sms(
          'DB SuperApp',
          'Dear Customer, your account 5107********011 has been debited with '
          'ETB ${70 + day}.00 on 2026-11-0$day at 10:20:30. A service fee of '
          'ETB 1.00 has been applied. Your current balance is ETB '
          '${1100 + day}.00. Thank you for using Dashen Super App!',
          _at(day),
        );
    InboxSms sent(int day) => sms(
          'DB SuperApp',
          'Dear Abebe, you have successfully transferred ETB ${120 + day}.00 '
          'from your account 5107******011 to Selam Tesfaye. Your current '
          'balance is ETB ${1200 + day}.10.',
          _at(day),
        );
    late final TeachSource source;
    late final Bank dashen;
    await tester.runAsync(() async {
      await freshPhone([
        for (var day = 9; day >= 6; day--) debited(day),
        for (var day = 5; day >= 3; day--) sent(day),
      ]);
      await addAccount(4, '5107000000011', holder: 'Abebe Kebede');
      dashen = (await BankConfigService().getBanks(allowRemoteFetch: false))
          .singleWhere((bank) => bank.id == 4);
      source = (await CustomPatternService.instance.loadSources())
          .singleWhere((source) => source.address == 'DB SuperApp');
    });
    await openPage(tester, TeachKindsPage(source: source, bank: dashen));
    // Straight to a question, and not about the ones that need none.
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, sent(5).body);
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    expect(
      find.text("Totals can't read these 7 payment messages yet."),
      findsOneWidget,
    );
    expect(find.text('ALREADY READ'), findsNothing);
    expect(find.text('Totals reads these by itself'), findsNothing);
    await tester.tap(bigButton('Start'));
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, sent(5).body);

    // From here on Totals knows whose messages these are.
    await answerAndSave(tester, {
      SmsTemplateField.account: '5107******011',
      SmsTemplateField.amount: '125.00',
      SmsTemplateField.counterparty: 'Selam Tesfaye',
      SmsTemplateField.balance: '1205.10',
    });
    await settle(tester, shown: find.text('Saved. 7 payments added.'));
    expect(
      find.text('Totals can read all 7 payment messages.'),
      findsOneWidget,
    );
    expect(find.text('Totals reads these by itself'), findsOneWidget);
    expect(await tester.runAsync(payments), hasLength(7));
  });

  screenTest('from the Add Account form, the button leads back to it',
      (tester) async {
    await _open(tester, [_out(3), _out(2)], fromAddAccount: true);
    await settle(tester, shown: question);
    await answerAndSave(tester, _outTaps(3));
    await settle(tester, shown: find.text('One step left'));
    await tester.tap(bigButton('Add Account'));
    await settle(tester, shown: find.text('Open'));
    expect(find.text('Account Number'), findsNothing);
    expect(lastResult, listedBankId);
  });

  screenTest(
      'with an account the payments of a save come in, and the note never '
      'covers a question', (tester) async {
    final inbox = await _open(
      tester,
      [
        for (var day = 9; day >= 7; day--) _out(day),
        _in(4),
        _in(3),
        _parking(2),
      ],
      hasAccount: true,
    );
    await settle(tester, shown: question);
    final gate = Completer<void>();
    inbox.gate = gate.future;
    await answerAndSave(tester, _outTaps(9));
    await settle(tester, shown: find.text('Adding your payments…'));
    expect(
      find.text('Totals can read 3 of 6 payment messages.'),
      findsOneWidget,
    );
    expect(find.textContaining('Saved'), findsNothing);

    // On with the next type while they come in.
    await tester.tap(find.text('Teach').first);
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, _in(4).body);
    gate.complete();
    await settleImports(tester, listedBankId);
    expect(find.byType(SnackBar), findsNothing);

    await leaveQuestions(tester);
    await settle(tester, shown: find.text('Saved. 3 payments added.'));
    expect(await tester.runAsync(payments), hasLength(3));
    expect(
      find.text(
        "You can stop here. When a message comes that Totals can't read, it asks you.",
      ),
      findsOneWidget,
    );
  });

  screenTest('what a round left of a type is asked about by itself',
      (tester) async {
    await _open(
      tester,
      [
        for (var day = 9; day >= 6; day--) _out(day),
        _parking(5),
        _parking(4),
        _parking(3),
        _in(2),
      ],
      hasAccount: true,
    );
    await settle(tester, shown: question);
    await answerAndSave(tester, _outTaps(9));
    final leftOver = find.text('3 messages, worded differently');
    await settle(tester, shown: leftOver);
    await tester.tap(leftOver);
    await settle(tester, shown: question);
    final page = questionPage(tester);
    expect(page.leftOver, isTrue);
    expect(page.example.body, _parking(5).body);
    expect([
      for (final sms in page.siblings) sms.body
    ], [
      _parking(4).body,
      _parking(3).body,
    ]);
    expect([for (final sms in page.unreadElsewhere) sms.body], [_in(2).body]);
    await leaveQuestions(tester);
    await settle(tester, gone: question);

    // What is read already can be taught again, as a whole.
    await tester.tap(find.text('4 messages'));
    await settle(tester, shown: question);
    expect(questionPage(tester).leftOver, isFalse);
    expect(questionPage(tester).siblings, hasLength(6));
    await settleImports(tester, listedBankId);
  });

  screenTest('new answers that put saved payments right say so',
      (tester) async {
    await _open(tester, [_out(3), _out(2)], hasAccount: true);
    await settle(tester, shown: question);
    await answerAndSave(tester, {
      ..._outTaps(3),
      // The two that people mix up.
      SmsTemplateField.amount: '8970.15',
      SmsTemplateField.balance: '103.50',
    });
    await settle(tester, shown: find.text('Saved. 2 payments added.'));
    expect(
      find.text('Totals can read all 2 payment messages.'),
      findsOneWidget,
    );
    expect(
      find.text(
        "New ones are added by themselves. If Totals can't read one, it asks you.",
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('2 messages'));
    await settle(tester, shown: question);
    await answerAndSave(tester, _outTaps(3));
    await settle(tester, shown: find.text('Saved. 2 payments fixed.'));
    final all = await tester.runAsync(payments);
    expect([for (final payment in all!) payment.amount], [102.5, 103.5]);
  });

  screenTest('without that notification it promises no question',
      (tester) async {
    await tester.runAsync(() async {
      await freshPhone([_out(3), _out(2), _in(1)]);
      await addAccount(listedBankId, '1000123455678');
      await teach(await _coop(), _out(3), _outTaps(3),
          isCredit: false, type: [_out(3), _out(2)]);
      await NotificationSettingsService.instance
          .setFailedParseReviewNotificationsEnabled(false);
    });
    await _open(tester, [_out(3), _out(2), _in(1)], isFresh: false);
    await settle(tester, shown: find.text('You can stop here.'));
    // Totals reads some already, so the page comes first.
    expect(question, findsNothing);
  });

  screenTest('the three biggest types show, the rest on request',
      (tester) async {
    // Eleven more wordings, each a type of its own.
    const words = [
      'market', 'school', 'hospital', 'garage', 'church', 'library', //
      'bakery', 'pharmacy', 'cinema', 'station', 'stadium',
    ];
    await _open(tester, [
      for (final (index, word) in words.indexed)
        sms(
          _sender,
          '$word ' * 8 + 'was paid ETB ${index + 1}.50, left $word $word',
          _at(20 - index),
        ),
      _out(3),
      _out(2),
    ]);
    await settle(tester, shown: question);
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    expect(find.text('Teach'), findsNWidgets(3));
    expect(find.text('2 messages'), findsOneWidget);
    await tester.tap(find.text('Show 9 more'));
    await settle(tester);
    expect(find.text('Teach'), findsNWidgets(12));
    expect(find.textContaining('Show '), findsNothing);
  });

  screenTest(
      '"not a payment" moves a type to Not payments, until "ask me again"',
      (tester) async {
    final messages = [
      for (var day = 9; day >= 7; day--) _out(day),
      _in(4),
      _in(3),
    ];
    await _open(tester, messages);
    await settle(tester, shown: question);
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    await tester.tap(find.text('2 messages'));
    await settle(tester, shown: question);
    await leaveQuestions(tester, const TeachNotAPayment());
    await settle(tester, shown: find.text('Not payments · 1 type'));

    expect(
      find.text("Got it. Totals won't ask about messages like this again."),
      findsOneWidget,
    );
    expect(
      find.text("Totals can't read these 3 payment messages yet."),
      findsOneWidget,
    );
    expect(find.textContaining('was credited'), findsNothing,
        reason: 'folded away until opened');

    // A slip: "Undo" on the note takes it back right away.
    await tester.tap(find.text('Undo'));
    await settle(tester, gone: find.textContaining('Not payments'));
    expect(
      find.text("Totals can't read these 5 payment messages yet."),
      findsOneWidget,
    );

    // Without it, it stays, also after leaving and coming back.
    await tester.tap(find.text('2 messages'));
    await settle(tester, shown: question);
    await leaveQuestions(tester, const TeachNotAPayment());
    await settle(tester, shown: find.text('Not payments · 1 type'));
    await _open(tester, messages, isFresh: false);
    await settle(tester, shown: question);
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    await tester.tap(find.text('Not payments · 1 type'));
    await settle(tester);
    expect(find.textContaining('was credited'), findsOneWidget);
    await tester.tap(find.text('Ask me again'));
    await settle(tester, gone: find.textContaining('Not payments'));
    expect(
      (await tester.runAsync(CustomPatternService.instance.ignoredKinds))!
          .isEmpty,
      isTrue,
    );
  });

  screenTest(
      'the only type put away by mistake: where it went is in plain sight',
      (tester) async {
    await _open(tester, [_out(3), _out(2)]);
    await settle(tester, shown: question);
    await leaveQuestions(tester, const TeachNotAPayment());
    await settle(
      tester,
      shown: find.text("You said these aren't payments."),
    );
    expect(find.textContaining('debited with ETB …'), findsOneWidget);
    expect(find.textContaining('103.50'), findsNothing);
    expect(find.byType(ElevatedButton), findsNothing);
    await tester.tap(find.text('Ask me again'));
    await settle(tester, shown: bigButton('Start'));
  });

  screenTest('a type Totals reads by itself cannot be opened', (tester) async {
    late final Bank cbe;
    late final TeachSource source;
    await tester.runAsync(() async {
      await freshPhone([
        for (var n = 3; n >= 1; n--)
          sms(
            'CBE',
            'Dear Abebe your Account 1*********1234 has been debited with ETB '
                '$n.00. Your Current Balance is ETB 20,14$n.00. Thank you for '
                'Banking with CBE!',
            _at(n),
          ),
      ]);
      await addAccount(1, '1000000001234', holder: 'Abebe');
      cbe = (await BankConfigService().getBanks(allowRemoteFetch: false))
          .singleWhere((bank) => bank.id == 1);
      source = (await CustomPatternService.instance.loadSources()).single;
    });
    await openPage(tester, TeachKindsPage(source: source, bank: cbe));
    await settle(tester, shown: find.text('Totals reads these by itself'));
    expect(question, findsNothing);
    expect(
      find.text('Totals can read all 3 payment messages.'),
      findsOneWidget,
    );
    await tester.tap(find.text('3 messages'));
    await settle(tester);
    expect(question, findsNothing);
  });

  group('a bank whose payments Totals does not recognize', () {
    InboxSms out(int day) => sms(
          _sender,
          'ከሂሳብዎ ${500 + day} ብር ወጪ ተደርጓል። ቀሪ ሂሳብ ${1200 + day} ብር።',
          _at(day),
        );
    InboxSms into(int day) => sms(
          _sender,
          'ወደ ሂሳብዎ ${700 + day} ብር ገቢ ሆኗል። አሁን ያለዎት ${1900 + day} ብር ነው።',
          _at(day),
        );

    screenTest('the user points at one, and nothing claims to be all',
        (tester) async {
      await _open(
        tester,
        [out(9), out(8), out(7), into(6), into(5), _code(4)],
        hasAccount: true,
      );
      await settle(
        tester,
        shown: find.text('Which of these is about a payment?'),
      );
      expect(question, findsNothing);
      expect(
        find.text('Tap a message where money came in or went out.'),
        findsOneWidget,
      );
      expect(find.byType(ElevatedButton), findsNothing);
      // All of them, in the open.
      expect(find.textContaining('ወጪ ተደርጓል'), findsOneWidget);
      expect(find.textContaining('ገቢ ሆኗል'), findsOneWidget);
      expect(find.textContaining('login code'), findsNothing);

      await tester.tap(find.textContaining('ወጪ ተደርጓል'));
      await settle(tester, shown: question);
      expect(questionPage(tester).siblings, hasLength(2));
      await answerAndSave(tester, {
        SmsTemplateField.amount: '509',
        SmsTemplateField.balance: '1209',
      });
      await settle(tester, shown: find.text('Saved. 3 payments added.'));
      expect(find.text('Totals can read 3 payment messages.'), findsOneWidget);
      expect(
        find.text(
          'New ones are added by themselves. If another message below is about a payment too, tap it.',
        ),
        findsOneWidget,
      );
      expect(find.text('Other messages'), findsOneWidget);
      // The money that came in is the next one to teach.
      await tester.tap(find.textContaining('ገቢ ሆኗል'));
      await settle(tester, shown: question);
      expect(questionPage(tester).siblings, hasLength(1));
      await answerAndSave(
        tester,
        {
          SmsTemplateField.amount: '706',
          SmsTemplateField.balance: '1906',
        },
        isCredit: true,
      );
      await settle(tester, shown: find.text('Saved. 2 payments added.'));
    });
  });

  screenTest(
      'opened with the form over it, for a bank that was taught last week',
      (tester) async {
    final messages = [_out(3), _out(2), _in(1)];
    await tester.runAsync(() async {
      await freshPhone(messages);
      await teach(await _coop(), _out(3), _outTaps(3),
          isCredit: false, type: [_out(3), _out(2)]);
    });
    await _open(tester, messages, isFresh: false, addAccountNow: true);
    await settle(tester, shown: find.text('Account Number'));
    expect(find.text('One step left'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester, gone: find.text('Account Number'));
    expect(find.text('One step left'), findsOneWidget);
    expect(bigButton('Add Account'), findsOneWidget);
    await _back(tester);
    expect(lastResult, isNull, reason: 'nothing was taught this time');
  });
}
