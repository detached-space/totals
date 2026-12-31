import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_sender_picker_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_bank_sheet.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

DateTime _at(int day) => DateTime(2026, 11, day, 9);

InboxSms _out(int day) => sms(
      'COOPayEBIRR',
      'Dear Customer, your account 1000****5678 has been debited with ETB '
          '${100 + day}.50 to HANA GIRMA on $day/11/2026. Balance: ETB '
          '${9000 - day * 10}.15. Ref: FT26${300 + day}X9',
      _at(day),
    );

Map<SmsTemplateField, String> _outTaps(int day) => {
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.amount: '${100 + day}.50',
      SmsTemplateField.counterparty: 'HANA GIRMA',
      SmsTemplateField.balance: '${9000 - day * 10}.15',
      SmsTemplateField.reference: 'FT26${300 + day}X9',
    };

InboxSms _superApp(int day) => sms(
      'DB SuperApp',
      'Dear Abebe, you have successfully transferred ETB ${200 + day}.00 from '
          'your account 5107******011 to Selam Tesfaye. Your current balance is '
          'ETB ${1200 + day}.10.',
      _at(day),
    );

/// Everyone who isn't a bank by the look of it.
final List<InboxSms> _everyoneElse = [
  sms(
    '+251911000222',
    'I paid 1200.00 birr today, balance 300.00 remains.',
    _at(20),
  ),
  sms('+251911000333', 'See you at 5', _at(19)),
  sms('HuluBeje', 'Payment received: ETB 460.00 for order HB101.', _at(18)),
  sms('Yimulu', 'Win a car! Dial *100# today.', _at(17)),
  sms('8397', 'ከሂሳብዎ 500 ብር ወጪ ተደርጓል። ቀሪ ሂሳብ 1,200 ብር።', _at(16)),
];

final List<InboxSms> _banks = [
  for (var day = 3; day >= 1; day--) _superApp(day),
  sms(
    'SIINQEE',
    'Dear Customer, ETB 1,250.00 was debited from 1000****5678. Balance: '
        '8,420.15.',
    _at(4),
  ),
  // Named like banks, but Totals sees no payment here.
  for (final day in const [6, 5])
    sms('Tsehay Bank', 'ከሂሳብዎ ${100 * day} ብር ወጪ ተደርጓል።', _at(day)),
  for (final day in const [9, 8, 7])
    sms('telebirr', 'Dear Customer, get 10 birr extra on packages!', _at(day)),
  sms(
    'CBE',
    'Dear Abebe your Account 1*********1234 has been debited with ETB 600.00. '
        'Your Current Balance is ETB 20,140.00. Thank you for Banking with CBE!',
    _at(7),
  ),
];

Future<Bank> _coop() async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);

/// The list on a phone with [messages], after [before] was done in Totals.
Future<MadeUpInbox> _open(
  WidgetTester tester,
  List<InboxSms> messages, {
  Future<void> Function()? before,
  bool returnBankOnFinish = false,
  Size size = const Size(1080, 3600),
}) async {
  final inbox = await tester.runAsync(() async {
    final inbox = await freshPhone(messages);
    await before?.call();
    return inbox;
  });
  await openPage(
    tester,
    TeachSenderPickerPage(returnBankOnFinish: returnBankOnFinish),
    size: size,
  );
  await settle(tester, shown: find.text("Don't see your bank?"));
  return inbox!;
}

/// Teaches the listed bank its money out.
Future<void> _teachCoop() async {
  await teach(
    await _coop(),
    _out(3),
    _outTaps(3),
    isCredit: false,
    type: [_out(3), _out(2)],
  );
}

/// The names of the senders in the list, from top to bottom.
List<String> _names(WidgetTester tester, List<String> of) {
  final places = {
    for (final name in of)
      if (find.text(name).evaluate().isNotEmpty)
        name: tester.getTopLeft(find.text(name).first).dy,
  };
  return places.keys.toList()..sort((a, b) => places[a]!.compareTo(places[b]!));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_teach_list_page_test'));

  const intro =
      'Pick your bank and answer a few questions about one of its messages. It all happens on your phone. Nothing is sent to us.';

  screenTest('the first visit: likely banks, and everyone else on request',
      (tester) async {
    await _open(
      tester,
      [..._banks, ..._everyoneElse],
      size: const Size(1080, 5000),
    );
    expect(find.text(intro), findsOneWidget);
    expect(find.text("BANKS TOTALS CAN'T READ YET"), findsOneWidget);
    // The bank's full name and logo when the sender's name is its name.
    expect(
      _names(tester, ['Siinqee Bank', 'DB SuperApp']),
      ['DB SuperApp', 'Siinqee Bank'],
    );
    expect(find.text('3 payment messages'), findsOneWidget);
    expect(find.text('1 payment message'), findsOneWidget);
    expect(find.text('Teach'), findsNWidgets(2));
    // Everyone gets adverts from it, and Totals reads its payments.
    expect(find.text('Telebirr'), findsNothing);
    expect(find.text('telebirr'), findsNothing);
    expect(find.text('Tsehay Bank'), findsNothing);
    expect(find.text('Totals already reads 1 of your banks'), findsOneWidget);
    expect(find.text("What you've taught"), findsNothing);
    expect(find.text('HuluBeje'), findsNothing);
    expect(find.text('8397'), findsNothing);

    await tester.tap(find.text('Show other senders'));
    await settle(tester);
    expect(find.text('Some banks send from a short number.'), findsOneWidget);
    // The ones named like a bank first. Private numbers last, and not without
    // a message about money.
    expect(
      _names(tester, [
        '+251911000222',
        '8397',
        'HuluBeje',
        'Tsehay Bank',
        'Yimulu',
        'telebirr',
      ]),
      [
        'telebirr',
        'Tsehay Bank',
        'HuluBeje',
        'Yimulu',
        '8397',
        '+251911000222',
      ],
    );
    expect(find.text('+251911000333'), findsNothing);
    // To tell a bank by: how its newest message starts.
    expect(find.textContaining('ከሂሳብዎ 500 ብር ወጪ'), findsOneWidget);
    expect(
      find.text(
        'Not here either? Totals needs at least one payment SMS from your bank on this phone.',
      ),
      findsOneWidget,
    );
  });

  screenTest('no likely bank: the other senders are open already',
      (tester) async {
    await _open(tester, _everyoneElse);
    expect(find.text('No new bank found in your SMS.'), findsOneWidget);
    expect(find.text('8397'), findsOneWidget);
    await tester.tap(find.text('Show other senders'));
    await settle(tester);
    expect(find.text('8397'), findsNothing);
  });

  screenTest(
      'a bank taught without an account waits at the top, and leads to the '
      'form', (tester) async {
    await _open(
      tester,
      [_out(3), _out(2), ..._banks],
      before: _teachCoop,
    );
    expect(find.text(intro), findsNothing);
    expect(find.text('ONE STEP LEFT'), findsOneWidget);
    expect(
      _names(tester, ['DB SuperApp', 'Cooperative Bank of Oromia']),
      ['Cooperative Bank of Oromia', 'DB SuperApp'],
    );
    expect(find.text('Add your account to see its payments'), findsOneWidget);
    expect(find.text("What you've taught"), findsOneWidget);
    expect(find.text('TAUGHT BY YOU'), findsNothing);

    await tester.tap(find.text('Add Account'));
    await settle(tester, shown: find.text('Account Number'));
    // Over the bank's page, not over the list.
    expect(find.byType(TeachKindsPage), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester, gone: find.text('Account Number'));
    expect(find.text('One step left'), findsOneWidget);
    await tester.tap(find.byTooltip('Back').last);
    await settle(tester, gone: find.byType(TeachKindsPage));
    expect(find.text('ONE STEP LEFT'), findsOneWidget);
  });

  screenTest('with its account it is one of the banks taught by you',
      (tester) async {
    await _open(
      tester,
      [_out(3), _out(2)],
      before: () async {
        await _teachCoop();
        await addAccount(listedBankId, '1000123455678');
      },
    );
    expect(find.text('TAUGHT BY YOU'), findsOneWidget);
    expect(find.text('ONE STEP LEFT'), findsNothing);
    expect(find.text('New payments are added by themselves'), findsOneWidget);
    // Someone who has taught a bank knows their way: nothing opens by itself.
    expect(find.text('No new bank found in your SMS.'), findsOneWidget);
    expect(find.textContaining('Not here either?'), findsNothing);
  });

  screenTest('a taught bank stays when its SMS are no longer on the phone',
      (tester) async {
    await _open(tester, _everyoneElse, before: _teachCoop);
    expect(find.text('ONE STEP LEFT'), findsOneWidget);
    await tester.tap(find.text('Cooperative Bank of Oromia'));
    await settle(tester, shown: find.text('One step left'));
    expect(find.text('Add Account'), findsOneWidget);
  });

  screenTest(
      'when only "not a payment" was said, the way to take it back is there',
      (tester) async {
    await _open(
      tester,
      _banks,
      before: () async {
        final sources = await CustomPatternService.instance.loadSources();
        await CustomPatternService.instance.ignoreKind(
          source: sources.firstWhere((source) => source.address == 'SIINQEE'),
          example: _banks[3],
        );
      },
    );
    expect(find.text(intro), findsOneWidget, reason: 'nothing was taught');
    await tester.tap(find.text("What you've taught"));
    await settle(tester, shown: find.text('Ask me again'));
  });

  screenTest(
      'coming back finds the list where it was, without a spinner in between',
      (tester) async {
    await _open(
      tester,
      [
        ..._banks,
        for (var n = 0; n < 30; n++)
          sms('Shop$n', 'Paid ETB ${n + 1}.00 for order $n.', _at(28 - n % 27)),
      ],
      size: const Size(1080, 1800),
    );
    await tester.tap(find.text('Show other senders'));
    await settle(tester);
    final last = find.text('Shop29');
    await tester.scrollUntilVisible(last, 300);
    await settle(tester);
    final place = tester.getTopLeft(last).dy;

    await tester.tap(last);
    await settle(tester, shown: find.byType(WhichBankSheet));
    await tester.enterText(find.byType(TextField), 'awash');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Awash Bank'));
    await settle(tester, shown: question);
    await leaveQuestions(tester);
    await settle(tester, gone: question);
    // Something changed meanwhile, so the inbox has to be read again.
    await tester.runAsync(CustomPatternService.instance.refreshAfterRestore);
    await tester.tap(find.byTooltip('Back').last);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(last, findsOneWidget);
    }
    await settle(tester);
    expect(tester.getTopLeft(last).dy, place);
  });

  screenTest('taught from far down, the bank stands at the top',
      (tester) async {
    await _open(
      tester,
      [
        ..._everyoneElse,
        for (var n = 0; n < 30; n++)
          sms('Shop$n', 'Paid ETB ${n + 1}.00 for order $n.', _at(28 - n % 27)),
      ],
      size: const Size(1080, 1800),
    );
    final row = find.text('Shop29');
    await tester.scrollUntilVisible(row, 300);
    await settle(tester);
    await tester.tap(row);
    await settle(tester, shown: find.byType(WhichBankSheet));
    await tester.enterText(find.byType(TextField), 'awash');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Awash Bank'));
    await settle(tester, shown: question);
    await answerAndSave(tester, {SmsTemplateField.amount: '30.00'});
    await settle(tester, shown: find.text('One step left'));
    await tester.tap(find.byTooltip('Back').last);
    await settle(tester, shown: find.text('ONE STEP LEFT'));
    expect(find.text('Awash Bank'), findsOneWidget);
  });

  screenTest('two taps on a bank open one page', (tester) async {
    await _open(tester, _banks);
    await tester.tap(find.text('Siinqee Bank'));
    await tester.tap(find.text('Siinqee Bank'), warnIfMissed: false);
    await settle(tester, shown: question);
    // Its name is a bank's name, so nobody asks which one it is.
    expect(find.byType(WhichBankSheet, skipOffstage: false), findsNothing);
    expect(questionPage(tester).bank.name, 'Siinqee Bank');
    expect(find.byType(TeachKindsPage, skipOffstage: false), findsOneWidget);
    expect(find.byType(TeachMessagePage, skipOffstage: false), findsOneWidget);
  });

  screenTest('a bank that was just taught moves without waiting for the inbox',
      (tester) async {
    final inbox = await _open(tester, _banks);
    await tester.tap(find.text('DB SuperApp'));
    await settle(tester, shown: find.byType(WhichBankSheet));
    await tester.enterText(find.byType(TextField), 'ዳሽን');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Dashen Bank'));
    await settle(tester, shown: question);
    await answerAndSave(tester, {
      SmsTemplateField.account: '5107******011',
      SmsTemplateField.amount: '203.00',
      SmsTemplateField.counterparty: 'Selam Tesfaye',
      SmsTemplateField.balance: '1203.10',
    });
    await settle(tester, shown: find.text('One step left'));

    // The phone takes its time to give the messages.
    final gate = Completer<void>();
    inbox.allGate = gate.future;
    await tester.tap(find.byTooltip('Back').last);
    await settle(tester, shown: find.text('ONE STEP LEFT'));
    expect(find.text('DB SuperApp'), findsNothing);
    expect(find.text('Dashen Bank'), findsOneWidget);
    gate.complete();
    await settle(tester);
    expect(find.text('ONE STEP LEFT'), findsOneWidget);
  });

  screenTest('payments that come in after the page was left get their note',
      (tester) async {
    final inbox = await _open(
      tester,
      [_out(3), _out(2), _out(1)],
      before: () async {
        await addAccount(listedBankId, '1000123455678');
      },
    );
    await tester.tap(find.text('Cooperative Bank of Oromia'));
    await settle(tester, shown: question);
    final gate = Completer<void>();
    inbox.gate = gate.future;
    await answerAndSave(tester, _outTaps(3));
    await settle(tester, shown: find.text('Adding your payments…'));
    await tester.tap(find.byTooltip('Back').last);
    await settle(tester, shown: find.text('TAUGHT BY YOU'));
    expect(find.text('Adding your payments…'), findsOneWidget);
    gate.complete();
    await settle(tester, shown: find.text('3 payments added.'));
    expect(find.text('New payments are added by themselves'), findsOneWidget);
    expect(await tester.runAsync(payments), hasLength(3));
  });

  screenTest('"Undo" still works after leaving the page', (tester) async {
    await _open(tester, _banks);
    await tester.tap(find.text('Siinqee Bank'));
    await settle(tester, shown: question);
    await leaveQuestions(tester, const TeachNotAPayment());
    await settle(tester, shown: find.text('Undo'));
    await tester.tap(find.byTooltip('Back').last);
    // It has nothing left to teach.
    await settle(tester, gone: find.text('Siinqee Bank'));
    expect(find.text('DB SuperApp'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settle(tester, shown: find.text('1 payment message'));
    expect(find.text('Siinqee Bank'), findsOneWidget);
  });

  group('from the Add Account form', () {
    screenTest('a taught bank goes back to it with one tap', (tester) async {
      await _open(
        tester,
        [_out(3), _out(2)],
        before: _teachCoop,
        returnBankOnFinish: true,
      );
      await tester.tap(find.text('Add Account'));
      await settle(tester, shown: find.text('Open'));
      expect(lastResult, listedBankId);
      expect(find.text('Account Number'), findsNothing);
    });

    screenTest('and so does the back arrow after a save', (tester) async {
      await _open(tester, [_out(3), _out(2)], returnBankOnFinish: true);
      await tester.tap(find.text('Cooperative Bank of Oromia'));
      await settle(tester, shown: question);
      await answerAndSave(tester, _outTaps(3));
      await settle(tester, shown: find.text('One step left'));
      await tester.tap(find.byTooltip('Back').last);
      await settle(tester, shown: find.text('Open'));
      expect(lastResult, listedBankId);
    });

    screenTest('without a save it only goes back to the list', (tester) async {
      await _open(tester, [_out(3), _out(2)], returnBankOnFinish: true);
      await tester.tap(find.text('Cooperative Bank of Oromia'));
      await settle(tester, shown: question);
      await leaveQuestions(tester);
      await settle(tester, gone: question);
      await tester.tap(find.byTooltip('Back').last);
      await settle(tester, gone: find.byType(TeachKindsPage));
      expect(find.byType(TeachSenderPickerPage), findsOneWidget);
    });
  });

  screenTest("the end of the list stays clear of the phone's own bar",
      (tester) async {
    await _open(tester, [_out(3), _out(2)], before: _teachCoop);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48 * 2.6);
    addTearDown(tester.view.resetViewPadding);
    await tester.pump();
    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.padding!.resolve(TextDirection.ltr).bottom, 24 + 48);
    // The same on the page behind the link.
    await tester.tap(find.text("What you've taught"));
    await settle(tester, shown: find.text('1 message type'));
    final taught = tester.widget<ListView>(find.byType(ListView));
    expect(taught.padding!.resolve(TextDirection.ltr).bottom, 24 + 48);
  });

  test('a read of the inbox knows what was said while it was at it', () async {
    final inbox = await freshPhone(_banks);
    final service = CustomPatternService.instance;
    final gate = Completer<void>();
    inbox.allGate = gate.future;
    final reading = service.loadSources();
    await service.ignoreKind(
      source: sourceOf([_banks[3]]),
      example: _banks[3],
    );
    gate.complete();
    final siinqee =
        (await reading).singleWhere((source) => source.address == 'SIINQEE');
    expect(siinqee.transactionLikeCount, 0);
    expect(service.hasSources, isTrue, reason: 'no need to read it again');
  });

  screenTest('an inbox that cannot be read says so, and can be tried again',
      (tester) async {
    final inbox = await tester.runAsync(() => freshPhone(_banks));
    inbox!.isClosed = true;
    await openPage(tester, const TeachSenderPickerPage());
    await settle(tester, shown: find.text("Couldn't read your SMS"));
    inbox.isClosed = false;
    await tester.tap(find.text('Try again'));
    await settle(tester, shown: find.text('DB SuperApp'));
    expect(
      await tester.runAsync(CustomSmsPatternRepository().getPatterns),
      isEmpty,
    );
  });
}
