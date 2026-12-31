import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_sender_picker_page.dart';
import 'package:totals/_redesign/theme/theme.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/screens/failed_parses_page.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/unread_payments_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'made_up_inbox.dart';
import 'teach_questions.dart' show answer, answerName;
import 'teach_questions.dart' as teach show openQuestions;
import 'teach_screens.dart';

/// A payment Totals can't read, at a bank it reads: it has to be easy to find.

const _telebirr = 6;

final _now = DateTime.now();

InboxSms _sms(int day, String body) =>
    sms('127', body, _now.subtract(Duration(days: 30 - day)));

InboxSms _sent(int day) => _sms(
      day,
      'Dear Abebe \nYou have transferred ETB ${300 + day}.00 to Selam Tesfaye '
      '(2519****4471) on 0$day/12/2026 10:20:14. Your transaction number is '
      'DL${day}6M2ZT9A. The service fee is  ETB 3.48 and  15% VAT on the '
      'service fee is ETB 0.52. Your current E-Money Account  balance is ETB '
      '${9000 - day * 10}.35. To download your payment information please '
      'click this link: https://transactioninfo.example.et/receipt/DL${day}6M.\n\n'
      'Thank you for using telebirr\nEthio telecom',
    );

String _remittance(String amount, String from, String number, String balance,
        String sent, String rate) =>
    'Dear Abebe,\nYou have received ETB $amount from $from with telebirr '
    'transaction number $number on 2026-12-05 10:20:30 via telebirr remittance '
    'service. Your current balance is ETB $balance. \n'
    'Foreign Currency Amount: ${sent}USD  \nExchange Rate: $rate   \n'
    'Sender Country: US   \nCurrency: USD  \n'
    'Remittance transaction ID: 1f0c2d3e-4a5b-4c6d-8e7f-$number  \n\n'
    'Thank you for using telebirr\nEthio telecom';

final _fromHana = _sms(
  5,
  _remittance(
      '5,401.88', 'Hana Girma', 'DL51QWE7RT', '14,351.88', '33.50', '161.25'),
);

/// Looks like a payment and isn't one, or Totals never asks about it.
final _notices = [
  _sms(
    6,
    'Dear Abebe \nYou have received ETB 25.00 airtime from 251911000222 on '
    '06/12/2026 10:20:31. Your transaction number is DL63ASD4FG. Thank you '
    'for using telebirr\nEthio telecom',
  ),
  _sms(7, 'Dear Customer, enjoy 10% bonus on packages until January 07.'),
  _sms(8, 'Your telebirr verification code is 482913. Do not share it.'),
];

final _refund = _sms(
  9,
  'Dear Abebe, the shop took your order back. ETB 210.00 was deposited to '
  'your wallet. What you have now: ETB 9,120.35.',
);

final _phone = [_sent(1), _sent(2), _fromHana, ..._notices];

const _taps = {
  SmsTemplateField.amount: '5,401.88',
  SmsTemplateField.counterparty: 'Hana Girma',
  SmsTemplateField.balance: '14,351.88',
  SmsTemplateField.reference: 'DL51QWE7RT',
};

Future<List<MissedPayments>> _missed(
        {List<FailedParse> listed = const []}) async =>
    UnreadPaymentsService.missed(
      await CustomPatternService.instance.loadSources(),
      listed: listed,
    );

const _label = "MESSAGES TOTALS CAN'T READ YET";
final _start = find.textContaining('You have received ETB 5,401.88 from Hana');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_missed_payments_test'));

  test('missing is what Totals would have asked about', () async {
    await freshPhone(_phone);
    // Without an account no payments are expected.
    expect(await _missed(), isEmpty);

    await addAccount(_telebirr, '0911000333');
    final found = (await _missed()).single;
    expect(found.bank.id, _telebirr);
    expect(found.messages, [_fromHana]);
    expect(found.isOneType, isTrue);

    // On the list of Failed Parsings already, also when a space got lost.
    final onList = FailedParse(
      address: '127',
      body: _fromHana.body.replaceFirst('You have', 'Youhave'),
      reason: FailedParse.noMatchingPatternReason,
      timestamp: _fromHana.date!.toIso8601String(),
    );
    expect(await _missed(listed: [onList]), isEmpty);

    // "No" on the notification.
    await CustomPatternService.instance.ignoreMessage(
      bankId: _telebirr,
      address: '127',
      body: _fromHana.body,
    );
    expect(await _missed(), isEmpty);
  });

  test('the bank with the latest one comes first', () async {
    await freshPhone([
      ..._phone,
      _refund,
      sms(
        'CBE',
        'Dear Abebe, money received: ETB 90.00 was sent to you with a gift '
            'card. Your balance will be updated.',
        _now.subtract(const Duration(days: 5)),
      ),
    ]);
    await addAccount(_telebirr, '0911000333');
    await addAccount(1, '1000234567812');
    final found = await _missed();
    expect([for (final one in found) one.bank.id], [1, _telebirr]);
    expect(found.last.messages, [_refund, _fromHana]);
    expect(found.last.isOneType, isFalse);
  });

  test('nobody looks for a payment from years ago', () async {
    await freshPhone([
      ..._phone.where((sms) => sms != _fromHana),
      sms(
        '127',
        _fromHana.body,
        _now.subtract(const Duration(days: 400)),
      ),
    ]);
    await addAccount(_telebirr, '0911000333');
    expect(await _missed(), isEmpty);
  });

  screenTest('Teach a bank begins with the payment that is missing',
      (tester) async {
    await tester.runAsync(() async {
      await freshPhone(_phone);
      await addAccount(_telebirr, '0911000333');
    });
    await openPage(tester, const TeachSenderPickerPage());
    await settle(tester, shown: find.text(_label));
    expect(find.text('Telebirr'), findsOneWidget);
    expect(find.text('1 payment message'), findsOneWidget);
    // People know their message by how it starts.
    expect(_start, findsOneWidget);
    // Nothing says that all is well.
    expect(find.text('No new bank found in your SMS.'), findsNothing);
    expect(find.text("BANKS TOTALS CAN'T READ YET"), findsNothing);
    expect(find.textContaining('Totals already reads'), findsNothing);

    // One tap, and the questions are about this very message.
    await tester.tap(find.text('Teach'));
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, _fromHana.body);
    await answerAndSave(tester, _taps, isCredit: true);
    await settle(
      tester,
      gone: question,
      shown: find.text('Saved. 1 payment added.'),
    );
    final saved = (await tester.runAsync(payments))!
        .where((payment) => payment.amount == 5401.88);
    expect(saved.single.creditor, 'Hana Girma');

    await tester.tap(find.byTooltip('Back').last);
    await settle(tester, gone: find.text(_label));
    expect(find.text('TAUGHT BY YOU'), findsOneWidget);
    expect(find.text('Telebirr'), findsOneWidget);
  });

  screenTest('several types lead to the bank, to pick one', (tester) async {
    await tester.runAsync(() async {
      await freshPhone([..._phone, _refund]);
      await addAccount(_telebirr, '0911000333');
    });
    await openPage(tester, const TeachSenderPickerPage());
    await settle(tester, shown: find.text(_label));
    expect(find.text('2 payment messages'), findsOneWidget);
    await tester.tap(find.text('Telebirr'));
    await settle(tester, shown: find.byType(TeachKindsPage));
    await settle(tester, shown: find.text('NOT READ YET'));
    expect(question, findsNothing);
  });

  screenTest('who is adding an account looks for another bank', (tester) async {
    await tester.runAsync(() async {
      await freshPhone(_phone);
      await addAccount(_telebirr, '0911000333');
    });
    await openPage(
      tester,
      const TeachSenderPickerPage(returnBankOnFinish: true),
    );
    await settle(tester, shown: find.text('No new bank found in your SMS.'));
    expect(find.text(_label), findsNothing);
    expect(find.text('Totals already reads 1 of your banks'), findsOneWidget);
  });

  screenTest('Failed Parsings shows it, also when the question was swiped away',
      (tester) async {
    await tester.runAsync(() async {
      await freshPhone(_phone);
      await addAccount(_telebirr, '0911000333');
      await SmsService.processMessage(
        _fromHana.body,
        _fromHana.address,
        messageDate: _fromHana.date,
        notifyUser: true,
        allowRemoteBankFetch: false,
      );
    });
    expect(
      notifications.where((note) => note.contains('Was this a transaction?')),
      hasLength(1),
    );
    expect(
      await tester.runAsync(() => FailedParseRepository().getAll()),
      isEmpty,
    );

    await openPage(tester, const FailedParsesPage());
    await settle(tester, shown: find.text(_label));
    expect(_start, findsOneWidget);
    expect(find.text('No payments are waiting here.'), findsNothing);

    await tester.runAsync(() => tester.tap(find.text('Teach')));
    await settle(tester, shown: question);
    await answerAndSave(tester, _taps, isCredit: true);
    await settle(tester, gone: question);
    await tester.tap(find.byTooltip('Back').last);
    await settle(tester, shown: find.text('No payments are waiting here.'));
    expect(find.text(_label), findsNothing);
  });

  screenTest('what is on the list already is not there twice', (tester) async {
    await tester.runAsync(() async {
      await freshPhone(_phone);
      await addAccount(_telebirr, '0911000333');
      await FailedParseRepository().add(
        FailedParse(
          address: '127',
          body: _fromHana.body,
          reason: FailedParse.noMatchingPatternReason,
          timestamp: _fromHana.date!.toIso8601String(),
        ),
      );
    });
    await openPage(tester, const FailedParsesPage());
    await settle(tester, shown: find.text('1 unmatched transaction'));
    await settle(tester);
    expect(find.text(_label), findsNothing);
    expect(find.text('Teach'), findsNothing);
  });

  testWidgets('nobody is asked about fees when only the exchange rate is left',
      (tester) async {
    await teach.openQuestions(tester, [_fromHana.body]);
    await answer(tester, 'Money in');
    await answer(tester, '5,401.88');
    await answerName(tester, 'Hana', 'Girma');
    await answer(tester, '14,351.88');
    expect(find.text('Any fees?'), findsNothing);
    expect(find.text('Is there a transaction number?'), findsOneWidget);
    await answer(tester, 'DL51QWE7RT');
    expect(find.text('Is this right?'), findsOneWidget);
    expect(find.textContaining('fees'), findsNothing);
  });

  test('the button in a note can be read in both modes', () {
    for (final (theme, mode) in [
      (RedesignTheme.light, ThemeMode.light),
      (RedesignTheme.dark, ThemeMode.dark),
    ]) {
      late SnackBarThemeData note;
      // Its font is asked for over the network, which a test has none of.
      runZonedGuarded(() => note = theme().snackBarTheme, (_, __) {});
      expect(note.actionTextColor, note.contentTextStyle!.color,
          reason: '$mode');
      final contrast = (note.actionTextColor!.computeLuminance() + .05) /
          (note.backgroundColor!.computeLuminance() + .05);
      expect(contrast, greaterThan(7), reason: '$mode');
    }
  });
}
