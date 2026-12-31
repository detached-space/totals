import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _sender = 'COOPayEBIRR';

InboxSms _sms(int day, String body) =>
    sms(_sender, body, DateTime(2026, 11, day, 9));

InboxSms _out(int day, {bool withNumber = true}) => _sms(
      day,
      'Acct 1000****5678: ETB ${100 + day}.50 debited to SHOP $day. Balance '
      'ETB ${9000 - day}.15.${withNumber ? ' Ref: FT${300 + day}X9' : ''}',
    );

InboxSms _in(int day) => _sms(
      day,
      'Acct 1000****5678: ETB ${200 + day}.75 credited by SHOP $day. Balance '
      'ETB ${9000 - day}.15. Ref: FT${300 + day}C9',
    );

const _money = r'\d[\d,]*(?:\.\d+)?';

late Bank _coop;
late List<InboxSms> _inbox;

Future<void> _begin(List<InboxSms> messages) async {
  await freshPhone(messages);
  _inbox = messages;
  _coop = (await BankConfigService().getBanks(allowRemoteFetch: false))
      .singleWhere((bank) => bank.id == listedBankId);
}

/// Saves [regex] as what was taught from [example]. Written out here, so
/// these tests are about the older patterns and not about building one.
Future<SavedPattern> _save(
  String regex,
  InboxSms example, {
  required List<InboxSms> type,
  bool isCredit = false,
  TeachSource? source,
}) =>
    CustomPatternService.instance.savePattern(
      source: source ?? sourceOf(_inbox, bank: _coop),
      bank: _coop,
      result: SmsTemplateBuildResult(
        regex: regex,
        skeleton: regex.length.toString(),
        values: const {},
      ),
      isCredit: isCredit,
      exampleBody: example.body,
      typeMessages: type,
    );

Future<List<String>> _order() async => [
      for (final pattern in await CustomSmsPatternRepository().getPatterns())
        pattern.regex,
    ];

/// What a new message is saved as.
Future<String> _receive(InboxSms sms) async {
  final payment = await SmsService.processMessage(
    sms.body,
    sms.address,
    messageDate: sms.date,
    allowRemoteBankFetch: false,
    skipAutoCategorization: true,
  );
  return payment == null
      ? 'not read'
      : '${payment.type} ${payment.amount} ${payment.receiver ?? payment.creditor ?? '-'}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_replace_answers_test'));

  const amountOut = 'ETB (?<amount>$_money) debited';
  const balance = r'\. Balance ETB (?<balance>' '$_money' r')\.';

  test('answers that were wrong about this type of message go', () async {
    final type = [for (var day = 6; day >= 1; day--) _out(day)];
    await _begin(type);
    await addAccount(listedBankId, '1000123455678');
    // The balance tapped as the amount, and the other way round.
    const swapped = 'ETB (?<balance>$_money) debited to (?<receiver>.+?)'
        r'\. Balance ETB (?<amount>'
        '$_money'
        r')\.';
    final wrong = await _save(swapped, type.first, type: type);
    expect(wrong.replaced, isEmpty);
    expect(await _receive(_out(8)), 'DEBIT 8992.15 SHOP 8');

    const right = '$amountOut to (?<receiver>.+?)$balance';
    final saved = await _save(right, type.first, type: type);
    expect(saved.pattern.regex, right);
    expect(saved.pattern.id, isNotNull);
    expect([for (final p in saved.replaced) p.regex], [swapped]);
    expect(await _order(), [right]);
    expect(await _receive(_out(9)), 'DEBIT 109.5 SHOP 9');
  });

  test('any part they got wrong counts, not just the amount', () async {
    final type = [for (var day = 6; day >= 1; day--) _out(day)];
    const right = '$amountOut to (?<receiver>.+?)$balance'
        r' Ref: (?<reference>\w+)';
    final wrong = {
      'direction': (right.replaceFirst('receiver', 'sender'), true),
      'name': (
        r'(?<receiver>Acct) .+?: ' + amountOut + r'.+?' + balance,
        false,
      ),
      'balance': ('$amountOut.+?Ref: FT(?<balance>\\d+)', false),
      'number': ('$amountOut.+?$balance (?<reference>\\w+):', false),
      'fee': ('$amountOut.+?$balance Ref: FT(?<serviceCharge>\\d+)', false),
      'account': (r'(?<account>\w+) \S+ ' + amountOut, false),
    };
    for (final MapEntry(key: part, value: (regex, isCredit)) in wrong.entries) {
      await _begin(type);
      await _save(regex, type.first, type: type, isCredit: isCredit);
      // One message the new answers can't read, so only being wrong counts.
      _inbox = [...type, _out(7, withNumber: false)];
      final saved = await _save(right, type.first, type: type);
      expect(saved.replaced, hasLength(1), reason: part);
      expect(await _order(), [right], reason: part);
    }
  });

  test('an older pattern the new one reads everything of goes', () async {
    final type = [for (var day = 6; day >= 1; day--) _out(day)];
    await _begin(type);
    // The name was skipped the first time.
    await _save('$amountOut.+?$balance', type.first, type: type);
    const withName = '$amountOut to (?<receiver>.+?)$balance';
    final saved = await _save(withName, type.first, type: type);
    expect(saved.replaced, hasLength(1));
    expect(await _order(), [withName]);

    // Taught once more with the very same answers, it doesn't pile up.
    final again = await _save(withName, type.first, type: type);
    expect(again.replaced, hasLength(1));
    expect(await _order(), [withName]);
  });

  test(
      'an older one that left something out but reads more messages stays, '
      'behind the new one', () async {
    final type = [
      for (var day = 9; day >= 4; day--) _out(day),
      // Some messages of the type have no transaction number.
      for (var day = 3; day >= 1; day--) _out(day, withNumber: false),
    ];
    await _begin(type);
    await addAccount(listedBankId, '1000123455678');
    const withoutNumber = '$amountOut to (?<receiver>.+?)$balance';
    const withNumber = '$withoutNumber Ref: (?<reference>\\w+)';
    await _save(withoutNumber, type.first, type: type);
    final saved = await _save(withNumber, type.first, type: type);
    expect(saved.replaced, isEmpty);
    expect(await _order(), [withNumber, withoutNumber]);
    final built = await SmsConfigService().getPatterns(allowRemoteFetch: false);
    expect(
      [
        for (final pattern in built)
          if (pattern.bankId == listedBankId) pattern.regex,
      ],
      [withNumber, withoutNumber],
      reason: 'the order they are tried in',
    );
    expect(await _receive(_out(12, withNumber: false)), 'DEBIT 112.5 SHOP 12');
  });

  test(
      'two types whose patterns overlap: the one from the other type stays '
      'behind the new one, and goes on reading its own', () async {
    final out = [for (var day = 6; day >= 1; day--) _out(day)];
    final into = [for (var day = 12; day >= 10; day--) _in(day)];
    await _begin([...into, ...out]);
    await addAccount(listedBankId, '1000123455678');
    // Money out, taught too loosely: it reads money in as well.
    const loose = 'ETB (?<amount>$_money) (?:debited|credited)';
    await _save(loose, out.first, type: out);
    expect(await _receive(_in(20)), 'DEBIT 220.75 -');

    const right = 'ETB (?<amount>$_money) credited by (?<sender>.+?)$balance';
    final saved = await _save(right, into.first, type: into, isCredit: true);
    expect(saved.replaced, isEmpty, reason: 'nothing else reads money out');
    expect(await _order(), [right, loose]);
    expect(await _receive(_in(21)), 'CREDIT 221.75 SHOP 21');
    expect(await _receive(_out(22)), 'DEBIT 122.5 -');
  });

  group('where the new answers go among the older ones', () {
    InboxSms paid(int day) => _sms(
          day,
          'You paid ETB ${100 + day}.50 to SHOP $day. Left ETB 5.00.',
        );
    InboxSms got(int day) => _sms(
          day,
          'You got ETB ${200 + day}.50 from SHOP $day. Left ETB 5.00.',
        );
    InboxSms bill(int day) => _sms(
          day,
          'You paid ETB ${300 + day}.50 to WATER for bill $day. Left ETB 5.00.',
        );
    final paids = [for (var day = 4; day >= 1; day--) paid(day)];
    final gots = [for (var day = 9; day >= 7; day--) got(day)];
    final bills = [for (var day = 14; day >= 12; day--) bill(day)];

    test('an older one behind them loses nothing to those that came after it',
        () async {
      await _begin([...bills, ...gots, ...paids]);
      await addAccount(listedBankId, '1000123455678');
      const forPaid = 'You paid ETB (?<amount>$_money) to (?<receiver>\\w+)';
      // Money in, a bit loose: it reads "paid" too, but comes second.
      const loose = 'You (?:paid|got) ETB (?<amount>$_money) (?:from|to) '
          r'(?<sender>SHOP \d+)\. Left';
      const forBills = '$forPaid for bill';
      await _save(forPaid, paids.first, type: paids);
      await _save(loose, gots.first, type: gots, isCredit: true);
      expect(await _receive(paid(20)), 'DEBIT 120.5 SHOP');

      final saved = await _save(forBills, bills.first, type: bills);
      expect(saved.replaced, isEmpty);
      expect(await _order(), [forBills, forPaid, loose]);
      expect(await _receive(paid(21)), 'DEBIT 121.5 SHOP');
      expect(await _receive(got(22)), 'CREDIT 222.5 SHOP 22');
    });

    test("they take no messages from one that isn't about this type", () async {
      await _begin([...bills, ...gots, ...paids]);
      await addAccount(listedBankId, '1000123455678');
      const forBills = 'ETB (?<amount>$_money) to WATER';
      const forGot = 'You got ETB (?<amount>$_money) from (?<sender>.+?)\\.';
      await _save(forBills, bills.first, type: bills);
      await _save(forGot, gots.first, type: gots, isCredit: true);

      // Two of the three bills, and by a loose word all the money that came in.
      const loose = 'You \\w+ ETB (?<amount>$_money) '
          '(?:from|to WATER for bill 1[34])';
      final saved = await _save(loose, bills.first, type: bills);
      expect(saved.replaced, isEmpty);
      expect(await _order(), [forGot, loose, forBills]);
      expect(await _receive(got(22)), 'CREDIT 222.5 SHOP 22');
    });
  });

  test("patterns that don't read the message aren't touched", () async {
    final out = [for (var day = 6; day >= 1; day--) _out(day)];
    final into = [for (var day = 12; day >= 10; day--) _in(day)];
    await _begin([...into, ...out]);
    const first = '$amountOut to SHOP';
    const other = 'ETB (?<amount>$_money) credited';
    await _save(first, out.first, type: out);
    await _save(other, into.first, type: into, isCredit: true);
    final before = await CustomSmsPatternRepository().getPatterns();

    const right = '$amountOut to (?<receiver>.+?)$balance';
    await _save(right, out.first, type: out);
    final after = await CustomSmsPatternRepository().getPatterns();
    expect([for (final p in after) p.regex], [other, right]);
    CustomSmsPattern taught(List<CustomSmsPattern> all) =>
        all.singleWhere((pattern) => pattern.regex == other);
    expect(taught(after).id, taught(before).id);
  });

  test("a sender that is new to the bank: the bank's other messages count",
      () async {
    // Taught from the bank's own sender long ago.
    final own = [
      _sms(4, 'You sent ETB 400.00 to SHOP 4.'),
      for (var day = 3; day >= 1; day--) _out(day),
    ];
    await _begin(own);
    const loose = 'ETB (?<amount>$_money)';
    await _save(loose, own.first, type: own);

    // Its new app writes from another name. The new answers read all of
    // those and the one message above, but not the bank's others.
    final app = [
      for (var day = 9; day >= 7; day--)
        sms(
          'Lakeside App',
          'You sent ETB ${day}00.00 to SHOP $day.',
          DateTime(2026, 11, day, 9),
        ),
    ];
    await freshInbox([...app, ...own]);
    const right = 'You sent ETB (?<amount>$_money) to (?<receiver>.+?)\\.';
    final saved = await _save(
      right,
      app.first,
      type: app,
      source: sourceOf(app),
    );
    expect(saved.replaced, isEmpty);
    expect(await _order(), [right, loose]);
    expect(
      await SmsService.getRelevantBank('Lakeside App', allowRemoteFetch: false),
      isA<Bank>().having((bank) => bank.id, 'id', listedBankId),
    );
  });

  test('a bank the user added, and its senders, outlive the replacement',
      () async {
    final type = [
      for (var day = 3; day >= 1; day--)
        InboxSms(
          address: day == 1 ? 'QxPay' : 'QX Pay',
          body: _out(day).body,
          date: DateTime(2026, 11, day, 9),
          id: day,
        ),
    ];
    await _begin(type);
    final service = CustomPatternService.instance;
    final bank = await service.newCustomBank(name: 'Qx Pay', address: 'QX Pay');
    Future<SavedPattern> save(String regex) => service.savePattern(
          source: sourceOf(type),
          bank: bank,
          result: SmsTemplateBuildResult(
            regex: regex,
            skeleton: '',
            values: const {},
          ),
          isCredit: false,
          exampleBody: type.first.body,
          typeMessages: type,
        );
    await save(r'Balance ETB (?<amount>' '$_money' r')\.');
    final right = await save(amountOut);
    expect(right.replaced, hasLength(1));

    final saved = (await CustomSmsPatternRepository().getBanks()).single;
    expect(saved.name, 'Qx Pay');
    expect(saved.codes, ['QX Pay', 'QxPay'], reason: 'both spellings');
    final known =
        await SmsService.getRelevantBank('QXPAY', allowRemoteFetch: false);
    expect(known?.id, bank.id);
  });
}
