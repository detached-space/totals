import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';

IgnoredSmsKind _kind(String scope, String sender, String body) =>
    IgnoredSmsKind(
      id: 1,
      scope: scope,
      sender: sender,
      exampleBody: body,
      createdAt: DateTime(2026, 12, 1),
    );

String _reminder(String name, String amount, String limit) =>
    'Dear $name,\nYour outstanding telebirr credit balance of ETB $amount is '
    'due TODAY. Your available limit is ETB $limit. Please deposit to your '
    'wallet account and pay your credit to avoid the 0.5% daily penalty fee.'
    '\nThank you for using telebirr';

String _airtime(String amount, String phone, String code) =>
    'Dear Customer\nYou have received ETB $amount airtime from $phone on '
    '25/11/2026 11:28:06. Your transaction number is $code.\nThank you for '
    'using telebirr';

const _payment = 'Dear ABEBE\nYou have received ETB 5,000.00 from SELAM '
    'TESFAYE(2519****5872) on 29/11/2026 13:59:21. Your transaction number is '
    'DKT9TAA6OF. Your current E-Money Account balance is ETB 6,566.35.\nThank '
    'you for using telebirr';

void main() {
  final telebirr = IgnoredSmsKinds([
    _kind('bank:6', '127', _reminder('ABEBE', '1,279.20', '0.00')),
    _kind('bank:6', '127', _airtime('15.00', '251900000000', 'DKP5MVRATV')),
  ]);

  bool ignored(IgnoredSmsKinds kinds, String body,
          {String scope = 'bank:6', String address = '127'}) =>
      kinds.match(scope: scope, address: address, body: body) != null;

  test('the same kind with other amounts, names and codes is ignored', () {
    expect(ignored(telebirr, _reminder('SELAM TESFAYE', '310.00', '50.00')),
        isTrue);
    expect(
      ignored(telebirr, _airtime('100.00', '251911223344', 'DH12AB34CD')),
      isTrue,
    );
  });

  test('a payment from the same bank never is', () {
    expect(ignored(telebirr, _payment), isFalse);
    // Money in worded much like the airtime one, but without "airtime".
    expect(
      ignored(
        telebirr,
        'Dear Customer\nYou have received ETB 15.00 from 251900000000 on '
        '25/11/2026 11:28:06. Your transaction number is DKP5MVRATV.\nThank '
        'you for using telebirr',
      ),
      isFalse,
    );
  });

  test('only for the bank or sender it was said for', () {
    expect(
      ignored(
        telebirr,
        _reminder('ABEBE', '200.00', '0.00'),
        scope: 'bank:8',
        address: 'MPESA',
      ),
      isFalse,
    );
    expect(IgnoredSmsKinds.none.isEmpty, isTrue);
    expect(ignored(IgnoredSmsKinds.none, _reminder('A', '1.00', '0.00')),
        isFalse);
  });

  test('a sender later taught as part of a bank keeps what was said', () {
    final kinds = IgnoredSmsKinds([
      _kind(
        'sender:dbsuperapp',
        'dbsuperapp',
        'Dear Customer, you have earned 2 Coins for receiving money from '
            'Other bank. Your total level up point balance is ETB 8.00!',
      ),
    ]);
    expect(
      ignored(
        kinds,
        'Dear Customer, you have earned 4 Coins for receiving money from '
        'Other bank. Your total level up point balance is ETB 12.00!',
        scope: 'bank:4',
        address: 'DB SuperApp',
      ),
      isTrue,
    );
  });

  test('in Amharic too: a reminder kind, not the payments worded like it', () {
    String reminder(String amount) =>
        'ውድ ደንበኛ የብድር ክፍያዎ ብር $amount ዛሬ ይጠናቀቃል። እባክዎ ሂሳብዎን '
        'ይሙሉ።';
    final kinds = IgnoredSmsKinds([_kind('bank:9', 'amharabank', reminder('500.00'))]);
    expect(
      ignored(kinds, reminder('1,250.00'), scope: 'bank:9', address: 'AMHARA'),
      isTrue,
    );
    expect(
      ignored(
        kinds,
        'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 1,250.00 ለአበበ ከበደ ተልኳል። ቀሪ '
        'ሂሳብዎ ብር 8,420.15 ነው።',
        scope: 'bank:9',
        address: 'AMHARA',
      ),
      isFalse,
    );
  });

  test('works out the bank from the sender', () {
    final banks = [
      Bank(
        id: 6,
        name: 'telebirr',
        shortName: 'telebirr',
        codes: const ['127'],
        image: '',
      ),
    ];
    expect(
      telebirr.matchMessage(
        address: '127',
        body: _reminder('HANA', '99.00', '1.00'),
        banks: banks,
      ),
      isNotNull,
    );
    expect(IgnoredSmsKinds.scopeFor('Some Sender', null), 'sender:somesender');
  });
}
