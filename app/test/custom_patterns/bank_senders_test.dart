import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_sender_picker_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_bank_sheet.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_transaction_reparse_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// Which bank a sender belongs to, and what changes about that when something
/// taught is deleted or stopped.

const _dashenId = 4;
const _names = ['SELAM TESFAYE', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _at(int day, [int hour = 9]) => DateTime(2026, 12, day, hour, 15);

/// Dashen writes from its app as well.
InboxSms _sent(int day, {String sender = 'DB SuperApp'}) => sms(
      sender,
      'Dear Abebe, you have successfully transferred ETB ${100 + day}.00 from '
      'your account 5107******011 to ${_names[day % 3]}. Your current balance '
      'is ETB ${900 - day}.40.',
      _at(day),
    );
InboxSms _cameIn(int day) => sms(
      'DB SuperApp',
      'Hello Abebe! ETB ${500 + day}.00 came in from ${_names[day % 3]}. Now '
          'there is ETB ${1400 - day}.40 on 5107******011.',
      _at(day, 12),
    );

/// Totals can read these by itself.
InboxSms _alert(int day) => sms(
      'DB SuperApp',
      'Dear Customer, your account 5107********011 has been debited with ETB '
          '${70 + day}.00 on 2026-12-${'$day'.padLeft(2, '0')} at 10:20:30. Your '
          'current balance is ETB ${1100 + day}.00. Thank you for using Dashen '
          'Super App!',
      _at(day, 16),
    );

Map<SmsTemplateField, String> _sentTaps(int day) => {
      SmsTemplateField.account: '5107******011',
      SmsTemplateField.amount: '${100 + day}.00',
      SmsTemplateField.counterparty: _names[day % 3],
      SmsTemplateField.balance: '${900 - day}.40',
    };
Map<SmsTemplateField, String> _cameInTaps(int day) => {
      SmsTemplateField.account: '5107******011',
      SmsTemplateField.amount: '${500 + day}.00',
      SmsTemplateField.counterparty: _names[day % 3],
      SmsTemplateField.balance: '${1400 - day}.40',
    };

Future<Transaction?> _arrives(InboxSms message) => SmsService.processMessage(
      message.body,
      message.address,
      messageDate: message.date,
      allowRemoteBankFetch: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_bank_senders_test'));

  Future<TeachSource> sourceFrom(String address) async =>
      (await CustomPatternService.instance.loadSources(force: true))
          .singleWhere((source) => source.address == address);

  group('something taught is deleted', () {
    test('what is left goes on reading the sender', () async {
      final sent = [for (var day = 9; day >= 7; day--) _sent(day)];
      final cameIn = [for (var day = 6; day >= 4; day--) _cameIn(day)];
      // The bank writes more often from its usual name.
      final own = [
        for (var day = 9; day >= 1; day--)
          sms('DashenBank', 'Dear customer, our branch opens at 9 on day $day.',
              _at(day, 7)),
      ];
      await freshPhone([...sent, ...cameIn, ...own]);
      await addAccount(_dashenId, '5107000000011');
      final service = CustomPatternService.instance;
      await teachAndBringIn(
        await bankWithId(_dashenId),
        sent,
        _sentTaps(9),
        isCredit: false,
        source: await sourceFrom('DB SuperApp'),
      );
      // Another day, from the bank's page.
      await teachAndBringIn(
        await bankWithId(_dashenId),
        cameIn,
        _cameInTaps(6),
        isCredit: true,
        source: await sourceFrom('DashenBank'),
      );
      final taught = await service.customPatterns();
      expect({for (final pattern in taught) pattern.senderId}, {'DB SuperApp'});

      await service.deletePattern(
        taught.singleWhere((pattern) => !pattern.isCredit),
      );
      expect((await _arrives(_cameIn(20)))?.amount, 520);
      expect(await _arrives(_sent(21)), isNull);
      // With nothing left, nothing says any more that the app is Dashen's.
      await service.deletePattern((await service.customPatterns()).single);
      expect(
        (await bankWithId(_dashenId)).codes,
        isNot(contains('DB SuperApp')),
      );
    });

    test('a sender whose other messages Totals reads by itself stays',
        () async {
      final sent = [for (var day = 9; day >= 7; day--) _sent(day)];
      await freshPhone(
          [...sent, for (var day = 6; day >= 4; day--) _alert(day)]);
      await addAccount(_dashenId, '5107000000011');
      final service = CustomPatternService.instance;
      await teachAndBringIn(
        await bankWithId(_dashenId),
        sent,
        _sentTaps(9),
        isCredit: false,
        source: await sourceFrom('DB SuperApp'),
      );
      expect(await payments(), hasLength(6));
      await service.deletePattern((await service.customPatterns()).single);
      expect((await _arrives(_alert(20)))?.amount, 90);
      expect(await _arrives(_sent(21)), isNull);
    });

    test("but not when they are about somebody else's account", () async {
      // Put under Dashen by a slip: its patterns fit, the number doesn't.
      final sent = [for (var day = 9; day >= 7; day--) _sent(day)];
      await freshPhone(
          [...sent, for (var day = 6; day >= 4; day--) _alert(day)]);
      await addAccount(_dashenId, '2003123456712');
      final service = CustomPatternService.instance;
      await teachAndBringIn(
        await bankWithId(_dashenId),
        sent,
        _sentTaps(9),
        isCredit: false,
        source: await sourceFrom('DB SuperApp'),
      );
      await service.deletePattern((await service.customPatterns()).single);
      expect((await sourceFrom('DB SuperApp')).bank, isNull);
    });

    test('nor is a bank the user named left without its two names', () async {
      InboxSms fee(int day) => sms(
            'LAKE',
            'A fee of ETB $day.25 was taken from 2003****7712.',
            _at(day, 18),
          );
      InboxSms paid(int day) => sms(
            'MyLakeApp',
            'You paid ETB ${120 + day}.50 from 2003****7712 to HANA GIRMA.',
            _at(day),
          );
      final fees = [for (var day = 6; day >= 4; day--) fee(day)];
      final all = [for (var day = 6; day >= 4; day--) paid(day)];
      await freshPhone([...fees, ...all]);
      final service = CustomPatternService.instance;
      final bank = await service.newCustomBank(name: 'Lake', address: 'LAKE');
      await teach(
        bank,
        fees.first,
        {
          SmsTemplateField.account: '2003****7712',
          SmsTemplateField.amount: '6.25',
        },
        isCredit: false,
        type: fees,
        source: await sourceFrom('LAKE'),
      );
      await addAccount(bank.id, '2003****7712');
      await teachAndBringIn(
        await bankWithId(bank.id),
        all,
        {
          SmsTemplateField.account: '2003****7712',
          SmsTemplateField.amount: '126.50',
          SmsTemplateField.counterparty: 'HANA GIRMA',
        },
        isCredit: false,
        source: (await service.loadSources(force: true)).single,
      );
      await service.deletePattern(
        (await service.customPatterns())
            .singleWhere((pattern) => pattern.senderId == 'LAKE'),
      );
      expect((await _arrives(paid(20)))?.amount, 140.50);
    });
  });

  test('stopped while its payments are coming in: none of them comes',
      () async {
    final sent = [for (var day = 9; day >= 7; day--) _sent(day)];
    final inbox = await freshPhone(sent);
    await addAccount(_dashenId, '5107000000011');
    final service = CustomPatternService.instance;
    final saved = await teach(
      await bankWithId(_dashenId),
      sent.first,
      _sentTaps(9),
      isCredit: false,
      type: sent,
    );
    final gate = Completer<void>();
    inbox.gate = gate.future;
    final coming = TaughtHistoryService.instance
        .bringIn(bankId: _dashenId, saved: [saved.pattern]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final stopping = service.deletePattern(saved.pattern);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    await stopping;
    expect((await coming).added, 0);
    expect(await payments(), isEmpty);
  });

  test('a message put away while the payments of a new account are coming in',
      () async {
    InboxSms sent(int day, [String end = '']) => sms(
          'DB SuperApp',
          '${_sent(day).body}$end',
          _at(day),
        );
    final failed = sent(6, ' The payment failed.');
    final all = [for (var day = 9; day >= 7; day--) sent(day), failed];
    final inbox = await freshPhone(all);
    final service = CustomPatternService.instance;
    await teach(
      await bankWithId(_dashenId),
      all.first,
      _sentTaps(9),
      isCredit: false,
      type: all,
    );
    final gate = Completer<void>();
    inbox.gate = gate.future;
    final coming = registerWithOldPayments(_dashenId, '5107000000011');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await service.ignoreMessage(
      bankId: _dashenId,
      address: failed.address,
      body: failed.body,
    );
    gate.complete();
    await coming;
    expect(await payments(), hasLength(3));
    expect(notifications.last, endsWith('3 payments added.'));
  });

  test('stopped while the payments of a new account are coming in', () async {
    final sent = [for (var day = 9; day >= 7; day--) _sent(day)];
    final inbox = await freshPhone(sent);
    final service = CustomPatternService.instance;
    final saved = await teach(
      await bankWithId(_dashenId),
      sent.first,
      _sentTaps(9),
      isCredit: false,
      type: sent,
    );
    final gate = Completer<void>();
    inbox.gate = gate.future;
    final coming = registerWithOldPayments(_dashenId, '5107000000011');
    // Saving the patterns that come with Totals takes a moment.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final stopping = service.deletePattern(saved.pattern);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    gate.complete();
    await stopping;
    await coming;
    expect(await payments(), isEmpty);
    expect(notifications.last, endsWith('No payments found.'));
  });

  group('"Stop" about one message', () {
    const people = [
      'Selam Tesfaye Bekele',
      'Hana Girma Desta',
      'Dawit Alemu Kassa',
      'Meron Tadesse Abera',
    ];

    test('stops the type, whoever the message names', () async {
      // As short as this, the names are nearly half of it.
      InboxSms sent(int day) => sms(
            'Lake SuperApp',
            'You sent ETB ${100 + day}.00 to ${people[day % 4]}.',
            _at(day),
          );
      final all = [for (var day = 12; day >= 8; day--) sent(day)];
      await freshPhone(all);
      await addAccount(1, '1000123455999');
      final service = CustomPatternService.instance;
      // The wrong bank as well.
      await teachAndBringIn(
        await bankWithId(1),
        all,
        {
          SmsTemplateField.amount: '112.00',
          SmsTemplateField.counterparty: people[0],
        },
        isCredit: false,
        source: await sourceFrom('Lake SuperApp'),
      );
      expect(await payments(), hasLength(5));
      await service.stopReading(
        bankId: 1,
        source: await sourceFrom('Lake SuperApp'),
        example: sent(9),
      );
      expect(await service.customPatterns(), isEmpty);
      expect(await _arrives(sent(14)), isNull);
      expect((await sourceFrom('Lake SuperApp')).bank, isNull);
    });

    test('nor does "No" about one message hold back a payment like it',
        () async {
      InboxSms transfer(int day, String how) => sms(
            'COOPayEBIRR',
            'Dear Abebe, your transfer of ETB ${100 + day}.00 to '
                '${people[day % 4]} $how. Thank you for banking with us.',
            _at(day),
          );
      InboxSms made(int day) => transfer(day, 'was successful');
      InboxSms onItsWay(int day) => transfer(day, 'is being processed');
      final all = [for (var day = 12; day >= 8; day--) made(day)];
      await freshPhone(all);
      final bank = await bankWithId(listedBankId);
      await addAccount(bank.id, '1000123455157');
      await teachAndBringIn(
        bank,
        all,
        {
          SmsTemplateField.amount: '112.00',
          SmsTemplateField.counterparty: people[0],
        },
        isCredit: false,
      );
      // Totals can't read this one and asks. It isn't a payment yet.
      expect(await _arrives(onItsWay(13)), isNull);
      await CustomPatternService.instance.ignoreMessage(
        bankId: bank.id,
        address: 'COOPayEBIRR',
        body: onItsWay(13).body,
      );
      // It is worded nearly like the payment to the same person.
      for (final day in [13, 14, 17]) {
        expect((await _arrives(made(day)))?.amount, 100 + day);
      }
      expect(await _arrives(onItsWay(17)), isNull);
    });

    const shops = ['SELAM CAFE', 'GOFA GYM', 'BOLE PHARMACY'];
    String paidWords(int day, String end) =>
        'Dear Abebe, you paid ETB ${100 + day}.00 to ${shops[day % 3]}. Ref '
        'LK26${1000 + day * 37}Q. Your balance is ETB ${5000 - day * 10}.00. '
        '$end';
    InboxSms paid(int day) => sms('LAKESIDE',
        paidWords(day, 'Thank you for using Lakeside Bank.'), _at(day));
    InboxSms failed(int day) => sms(
          'LAKESIDE',
          paidWords(
            day,
            'The shop could not take the payment, so nothing left your account.',
          ),
          _at(day),
        );

    test('stops messages like it, not the real payments', () async {
      final all = [for (var day = 12; day >= 3; day--) paid(day)];
      final inbox = await freshPhone([failed(14), ...all]);
      final service = CustomPatternService.instance;
      final bank = await service.newCustomBank(
          name: 'Lakeside Bank', address: 'LAKESIDE');
      await teach(
        bank,
        all.first,
        {
          SmsTemplateField.amount: '112.00',
          SmsTemplateField.counterparty: 'SELAM CAFE',
          SmsTemplateField.reference: 'LK261444Q',
          SmsTemplateField.balance: '4880.00',
        },
        isCredit: false,
        type: all,
        source: await sourceFrom('LAKESIDE'),
      );
      await registerWithOldPayments(bank.id, '1000123455157');
      expect(await payments(), hasLength(11), reason: 'the failed one too');

      await service.stopReading(
        bankId: bank.id,
        source: await sourceFrom('LAKESIDE'),
        example: failed(14),
      );
      await deleteLikeTheUser(
        (await payments()).where((payment) => payment.amount == 114),
      );
      expect((await _arrives(paid(20)))?.amount, 120);
      expect(await _arrives(failed(21)), isNull);
      inbox.messages = [failed(21), paid(20), ...inbox.messages];
      // Nor does going over all messages bring it in.
      await teachAndBringIn(
        await bankWithId(bank.id),
        all,
        {
          SmsTemplateField.amount: '112.00',
          SmsTemplateField.counterparty: 'SELAM CAFE',
          SmsTemplateField.balance: '4880.00',
        },
        isCredit: false,
        source: await sourceFrom('LAKESIDE'),
      );
      expect(await payments(), hasLength(11));
      final account = (await AccountRepository().getAccounts())
          .singleWhere((account) => account.bank == bank.id);
      await AccountTransactionReparseService().reparseAccountTransactions(
        bankId: bank.id,
        accountNumber: account.accountNumber,
        transactions: await TransactionRepository().getTransactions(),
      );
      expect(
        [for (final payment in await payments()) payment.amount],
        isNot(contains(121)),
      );
    });

    test('and corrected answers bring none of them back', () async {
      const footer = 'Thank you for using Lakeside Bank.';
      InboxSms message(int day, String end) =>
          sms('LAKESIDE', paidWords(day, end), _at(day));
      InboxSms onHold(int day) =>
          message(day, 'The payment is on hold. $footer');
      final all = [for (var day = 12; day >= 3; day--) message(day, footer)];
      final inbox = await freshPhone([onHold(14), ...all]);
      final service = CustomPatternService.instance;
      final bank = await service.newCustomBank(
          name: 'Lakeside Bank', address: 'LAKESIDE');
      const taps = {
        SmsTemplateField.amount: '112.00',
        SmsTemplateField.counterparty: 'SELAM CAFE',
        SmsTemplateField.balance: '4880.00',
      };
      await teach(
        bank,
        all.first,
        taps,
        isCredit: false,
        type: all,
        source: await sourceFrom('LAKESIDE'),
      );
      await registerWithOldPayments(bank.id, '1000123455157');
      await deleteLikeTheUser(
        (await payments()).where((payment) => payment.amount == 114),
      );
      await service.stopReading(
        bankId: bank.id,
        source: await sourceFrom('LAKESIDE'),
        example: onHold(14),
      );
      expect(await service.customPatterns(), hasLength(1));
      expect(await _arrives(onHold(20)), isNull);

      inbox.messages = [onHold(20), ...inbox.messages];
      // One part more. It's still what was taught on the first day.
      final result = await teachAndBringIn(
        await bankWithId(bank.id),
        all,
        {...taps, SmsTemplateField.reference: 'LK261444Q'},
        isCredit: false,
        source: await sourceFrom('LAKESIDE'),
      );
      expect(result.added, 0);
      expect(await payments(), hasLength(10));
      expect(await _arrives(onHold(21)), isNull);
      expect((await _arrives(message(22, footer)))?.amount, 122);

      // Unless they are given about one of those: the last word counts.
      await teach(
        await bankWithId(bank.id),
        onHold(14),
        {
          SmsTemplateField.amount: '114.00',
          SmsTemplateField.counterparty: 'BOLE PHARMACY',
          SmsTemplateField.balance: '4860.00',
        },
        isCredit: false,
        type: [onHold(14), ...all],
        source: await sourceFrom('LAKESIDE'),
      );
      expect((await _arrives(onHold(23)))?.amount, 123);
      expect((await _arrives(message(24, footer)))?.amount, 124);
    });
  });

  /// The page of Dashen on a phone with [messages], [sent] taught already.
  Future<void> openDashen(
      WidgetTester tester, List<InboxSms> messages, List<InboxSms> sent) async {
    late final TeachSource source;
    late final Bank bank;
    await tester.runAsync(() async {
      await freshPhone(messages);
      await addAccount(_dashenId, '5107000000011');
      await teachAndBringIn(
        await bankWithId(_dashenId),
        sent,
        _sentTaps(9),
        isCredit: false,
        source: await sourceFrom('DB SuperApp'),
      );
      source = (await CustomPatternService.instance.loadSources()).single;
      bank = source.bank!;
    });
    await openPage(tester, TeachKindsPage(source: source, bank: bank));
    await settle(tester, shown: find.text('See your payments'));
  }

  screenTest('stopped, and then another type taught on the same page',
      (tester) async {
    final sent = [for (var day = 9; day >= 7; day--) _sent(day)];
    final cameIn = [for (var day = 6; day >= 3; day--) _cameIn(day)];
    await openDashen(tester, [...sent, ...cameIn], sent);
    await tester.tap(find.text('3 messages'));
    await settle(tester, shown: question);
    await leaveQuestions(tester, const TeachNotAPayment());
    await settle(
      tester,
      shown: find.text('Stop adding messages like this one?'),
    );
    await tester.tap(find.text('Stop'));
    await settle(tester, shown: bigButton('Start'));
    expect(
      find.text("Totals can't read these 4 payment messages yet."),
      findsOneWidget,
    );

    await tester.tap(bigButton('Start'));
    await settle(tester, shown: question);
    await answerAndSave(tester, _cameInTaps(6), isCredit: true);
    await settle(tester, shown: find.text('Saved. 4 payments added.'));
    await tester.runAsync(() async {
      expect((await _arrives(_cameIn(20)))?.amount, 520);
    });
  });

  screenTest('an older card opens the page as the bank stands now',
      (tester) async {
    final sent = [
      for (var day = 9; day >= 7; day--) _sent(day, sender: 'SIINQEE'),
    ];
    late final TeachSource before;
    late final Bank bank;
    await tester.runAsync(() async {
      await freshPhone(sent);
      final service = CustomPatternService.instance;
      before = (await service.loadSources()).single;
      bank = CustomPatternService.namedBank(
        'SIINQEE',
        await service.catalogBanks(),
      )!;
      await teach(bank, sent.first, _sentTaps(9),
          isCredit: false, type: sent, source: before);
    });
    expect(before.bank, isNull);
    await openPage(tester, TeachKindsPage(source: before, bank: bank));
    await settle(tester, shown: find.text('One step left'));
    expect(question, findsNothing);
  });

  screenTest('a bank named by mistake: "Which bank?" is asked again',
      (tester) async {
    final sent = [for (var day = 9; day >= 7; day--) _sent(day)];
    await tester.runAsync(() async {
      await freshPhone(sent);
      final service = CustomPatternService.instance;
      final bank = await service.newCustomBank(
          name: 'DB SuperApp', address: 'DB SuperApp');
      await teach(bank, sent.first, _sentTaps(9),
          isCredit: false,
          type: sent,
          source: (await service.loadSources()).single);
      await addAccount(bank.id, '5107******011');
      await service.deletePattern((await service.customPatterns()).single);
    });
    await openPage(tester, const TeachSenderPickerPage());
    await settle(tester, shown: find.text('Teach'));
    await tester.tap(find.text('Teach'));
    await settle(tester, shown: find.byType(WhichBankSheet));
    await settle(tester, shown: find.text('Dashen Bank'));
    expect(question, findsNothing);
  });
}
