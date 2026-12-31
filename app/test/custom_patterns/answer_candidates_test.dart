import 'package:flutter_test/flutter_test.dart';
import 'package:totals/utils/sms_answer_candidates.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'bank_wordings.dart';

const _amount = SmsTemplateField.amount;
const _balance = SmsTemplateField.balance;
const _account = SmsTemplateField.account;
const _name = SmsTemplateField.counterparty;
const _reference = SmsTemplateField.reference;
const _fee = SmsTemplateField.fee;

SmsAnswerCandidates _candidates(String body,
        [List<String> others = const []]) =>
    SmsAnswerCandidates(
      tokens: SmsTokenizer.tokenize(body.trim()),
      others: others,
    );

extension on SmsAnswerCandidates {
  /// The lit words, as they stand in the message.
  List<String> lit(SmsTemplateField field) => [
        for (final index in candidates(field).toList()..sort())
          tokens[index].text,
      ];

  int at(String text) => tokens.indexWhere((token) => token.text == text);
}

void main() {
  group('the account', () {
    // The way a small bank writes: whole amounts, no cents.
    String alert(int k, {String account = '00703***70215678'}) =>
        'Dear Customer, Your A/C $account has been Debited with ETB '
        '${4000 + 500 * k} ON ${10 + k}-AUG-26 11:4$k:06 AM. Available '
        'Balance:${900 + k}.04. Thanks!';

    test('a whole amount is never lit, and the hidden number always is', () {
      for (final others in [
        const <String>[],
        [alert(1)],
        [for (var k = 1; k < 8; k++) alert(k)],
      ]) {
        final candidates = _candidates(alert(0), others);
        expect(candidates.lit(_account), ['00703***70215678'],
            reason: '${others.length} others');
      }

      // Hidden with one star, with x's or with #, whatever stands beside it.
      for (final account in [
        '1*7160006', '01304xxxxx5678', '1000####5678', '****1234',
        '1*****78', //
      ]) {
        for (final others in [
          const <String>[],
          [for (var k = 1; k < 5; k++) alert(k, account: account)],
        ]) {
          final body = alert(0, account: account).replaceFirst('ETB ', 'ብር ');
          expect(_candidates(body, others).lit(_account), [account]);
        }
      }
      expect(
        _candidates('ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 5000 ለአበበ ከበደ ተልኳል።')
            .lit(_account),
        ['1000****5678'],
      );
    });

    test('a message without one is not asked about it', () {
      String transfer(int k) =>
          'Ref: EC10002870888$k. Dear ALMAZ TADESSE, you have transfered ETB '
          '${400 + 50 * k} to DAWIT ALEMU in Lakeside Bank on 2026-08-1$k '
          '11:47:49. Call 8397 or *847#. Lakeside Bank 2026.';
      final others = [for (var k = 1; k < 7; k++) transfer(k)];
      final candidates = _candidates(transfer(0), others);
      // Not the amount, the year, the hotline or the code to dial.
      expect(candidates.lit(_account), isEmpty);
      expect(candidates.asksForAccount, isFalse);
      expect(candidates.asks(_reference), isTrue);

      // The other party's hidden phone number isn't it either.
      String wallet(int k) =>
          'You have transferred ETB ${120 + k}.00 to HANA GIRMA '
          '(2519****123$k) on 1$k/10/2026.';
      expect(
        _candidates(wallet(0), [wallet(1), wallet(2), wallet(3)])
            .asksForAccount,
        isFalse,
      );
      String between(int k) =>
          'You have received ETB ${120 + k}.00 from account '
          '1*****123$k to your account 1*****5678.';
      expect(
        _candidates(between(0), [between(1), between(2)]).lit(_account),
        ['1*****5678'],
      );
      String phone(int k) => 'You have transfered ETB ${120 + k}.00 to '
          '0936xxxx${10 + 7 * k}, HANA GIRMA. Thank you.';
      expect(
        _candidates(phone(0), [for (var k = 1; k < 7; k++) phone(k)])
            .asksForAccount,
        isFalse,
      );
    });

    test("a second account is lit, though the others don't have it", () {
      final candidates = _candidates(
        alert(0, account: '1000****1111'),
        [for (var k = 1; k < 7; k++) alert(k, account: '1000****9999')],
      );
      expect(candidates.lit(_account), ['1000****1111']);
    });

    test('another account of the user is lit, also when it comes first', () {
      String alert(int k, String account) =>
          'Dear Customer, your account$account has been debited with ETB '
          '${100 + k}.00 on 1$k/10/2026.';
      for (final (own, others) in [
        // In brackets, like the one in the other messages.
        (' (1000****1111)', List.filled(4, ' (1000****9999)')),
        // The first message of the type that shows it at all.
        (' 1000****1111', ['', '', '', '']),
        // In full, half and half with the other one, or for the first time.
        (
          ' 1000987654321',
          [
            for (final end in ['987654321', '123456789']) ...[
              ' 1000$end',
              ' 1000$end'
            ]
          ],
        ),
        (' 1000987654321', List.filled(6, ' 1000123456789')),
      ]) {
        final candidates = _candidates(
          alert(0, own),
          [for (final (k, other) in others.indexed) alert(k + 1, other)],
        );
        expect(candidates.lit(_account), [own.replaceAll(RegExp('[ ()]'), '')],
            reason: '$own beside $others');
      }

      // Not the number of whoever got the money, also when some of them get
      // money again and again.
      for (final numbers in [
        [for (var k = 0; k < 6; k++) '25191100${1234 + 1111 * k}'],
        [for (var k = 0; k < 6; k++) '25191100${1234 + 1111 * (k % 2)}'],
        [for (var k = 0; k < 6; k++) '0936xxxx${10 + 7 * (k % 4)}'],
      ]) {
        final messages = [
          for (final (k, number) in numbers.indexed)
            'You have transferred ETB ${100 + k}.00 to $number on 1$k/10/2026.',
        ];
        expect(
          _candidates(messages.first, messages.skip(1).toList()).asksForAccount,
          isFalse,
          reason: messages.join('\n'),
        );
      }
    });

    test('a full number is lit when most of the others have it', () {
      String alert(int k, String account) =>
          'Account $account ETB ${25000 + k} debited on 1$k/10/2026. '
          'Ref 26030920003085$k$k. Agent 7712.';
      final others = [
        alert(1, '1000123456789'),
        alert(2, '1000123456789'),
        alert(3, '1000987654321'),
      ];
      final candidates = _candidates(alert(0, '1000123456789'), others);
      expect(candidates.lit(_account), ['1000123456789']);
      // Four digits are too few: the agent's number is there every time too.
      expect(candidates.lightsUp(_account, candidates.at('7712')), isFalse);

      // With one other message, any number that isn't money could be it.
      final early = _candidates(alert(0, '1000123456789'), [others.first]);
      expect(early.lit(_account), containsAll(['1000123456789', '7712']));
      expect(early.lit(_account), isNot(contains('25000')));
      expect(early.lit(_account), isNot(contains('10/10/2026')));
    });
  });

  group('amounts, balance and fees', () {
    String transfer(int k) =>
        'Dear Abebe, you have transferred ETB ${120 + 137 * k}.00 to SELAM '
        'TESFAYE on 2026-12-1$k. The service charge is ETB 5, VAT ETB 0.75. '
        'Your balance is ETB ${1200 - k}.10. Contact us on: 6333 or '
        '25191100011$k';

    test('every number that can be one is lit, and a hotline is not', () {
      final candidates =
          _candidates(transfer(0), [transfer(1), transfer(2), transfer(3)]);
      for (final field in [_amount, _balance, _fee]) {
        expect(candidates.lit(field), ['120.00', '5', '0.75', '1200.10']);
      }
      // One other message doesn't prove anything.
      expect(
        _candidates(transfer(0), [transfer(1)]).lit(_amount),
        contains('6333'),
      );
    });

    test('an amount that never changes stays lit', () {
      String fee(int k, String amount) =>
          'Your monthly card fee of $amount has '
          'been paid on 0$k/10/2026. Call 6333.';
      for (final amount in ['ETB 30.00', '30.00', 'ETB 30', '30 Birr']) {
        final candidates = _candidates(fee(1, amount), [
          for (var k = 2; k < 6; k++) fee(k, amount),
        ]);
        expect(
            candidates.lit(_amount), [amount.replaceAll(RegExp('[^0-9.]'), '')],
            reason: amount);
      }
    });

    test('a number can be tapped whether or not it is lit', () {
      final candidates =
          _candidates(transfer(0), [transfer(1), transfer(2), transfer(3)]);
      final hotline = candidates.at('6333');
      expect(candidates.lightsUp(_amount, hotline), isFalse);
      expect(candidates.canAnswer(_amount, hotline), isTrue);
      expect(candidates.isAmount(hotline), isTrue);
      expect(candidates.canAnswer(_amount, candidates.at('SELAM')), isFalse);
      expect(
          candidates.canAnswer(_amount, candidates.at('2026-12-10')), isFalse);
      // What a tap on the account question can't mean: no digits, a date.
      expect(candidates.canAnswer(_account, hotline), isTrue);
      expect(candidates.canAnswer(_account, candidates.at('SELAM')), isFalse);
      expect(
        candidates.canAnswer(_account, candidates.at('2026-12-10')),
        isFalse,
      );
    });

    test('knows which number a currency goes with', () {
      bool beside(String body, String number) {
        final candidates = _candidates(body);
        return candidates.isNextToCurrency(candidates.at(number));
      }

      for (final body in [
        'paid ETB 500 today', 'paid ETB500 today', 'paid Br.500 today', //
        'paid ETB. 500 today', 'paid ETB-500 today', 'paid ETB: 500 today',
        'paid 500 Birr today', 'paid 500Br. today', 'paid 500 ብር today',
        'paid -ETB 500 today', 'paid (ETB) 500 today',
        'paid 500 (ETB) today', //
        'amount [ETB]: 500 today',
      ]) {
        expect(beside(body, '500'), isTrue, reason: body);
        expect(_candidates(body).lit(_account), isEmpty, reason: body);
      }
      expect(beside('call 6333, paid ETB 500', '6333'), isFalse);
      // Between two numbers it goes with one of them.
      expect(beside('account 1000123456 ETB 500', '1000123456'), isFalse);
      expect(beside('account 1000123456 ETB 500', '500'), isTrue);
      expect(beside('paid 500 Birr. 12345 is your code', '12345'), isFalse);
      expect(beside('paid 500 Birr. 12345 is your code', '500'), isTrue);
      expect(beside('paid 500 Birr 12345 left 90 Birr', '500'), isTrue);
      expect(beside('paid 500 Birr 12345 left 90 Birr', '12345'), isFalse);
    });
  });

  group('names', () {
    String transfer(String name, int k) =>
        'Dear Abebe Tesfaye, you have transferred ETB ${120 + k}.00 to $name on '
        '2026-12-1$k with transaction reference 107LTWS26${4800 + k}WQ.\n'
        'Download receipt: https://receipts.example.et/$k\n'
        'Share us your feedback: https://forms.example.et/feedback';

    test('words that change light up, but not the ones before a link', () {
      final others = [
        transfer('HANA GIRMA', 1),
        transfer('DAWIT ALEMU KASSA', 2),
        // Messages of the type with another footer: now the words of the
        // links change too.
        transfer('LIYA HAILE', 3).split('\n').first,
        transfer('YONAS WOLDE', 4).split('\n').first,
      ];
      final candidates = _candidates(transfer('SELAM TESFAYE', 0), others);
      // Another Tesfaye than the one who is greeted.
      expect(candidates.lit(_name), ['SELAM', 'TESFAYE']);
      expect(candidates.changing, contains(candidates.at('Download')));
      expect(candidates.canAnswer(_name, candidates.at('Download')), isTrue);
    });

    test('a word that most of the other messages have does not', () {
      // "your bank account" and "account" move about, the name doesn't.
      const body = 'ETB 500.00 to HANA GIRMA from your bank account.';
      final candidates = _candidates(body, const [
        'ETB 20.00 from your bank account to DAWIT ALEMU today.',
        'ETB 30.00 from your bank account to SELAM CAFE today.',
        'ETB 40.00 from your bank account to LIYA HAILE today.',
      ]);
      expect(candidates.changing.length, greaterThan(3));
      expect(candidates.lit(_name), ['HANA', 'GIRMA']);
    });

    test('nor does the word that says which way the money went', () {
      const received = 'ውድ አበበ፣ 500.00 ብር ከሰላም ካፌ ተቀብለዋል። ቀሪ 90.00 ብር ነው።';
      final amharic = _candidates(received, const [
        'ውድ አበበ፣ 20.00 ብር ለዳዊት አለሙ ልከዋል። ቀሪ 70.00 ብር ነው።',
        'ውድ ሳራ፣ 30.00 ብር ለሃና ግርማ ከፍለዋል። ቀሪ 40.00 ብር ነው።',
        'ውድ ሳራ፣ 10.00 ብር ከማርታ ኃይሌ ተቀብለዋል። ቀሪ 50.00 ብር ነው።',
      ]);
      expect(amharic.lit(_name), ['ከሰላም', 'ካፌ']);

      final english = _candidates('ETB 500.00 sent to HANA GIRMA.', const [
        'ETB 20.00 to DAWIT ALEMU was sent by you.',
        'ETB 30.00 to SELAM CAFE was sent by you.',
      ]);
      expect(english.lit(_name), ['HANA', 'GIRMA']);
    });

    test('all of a name is lit, also when it ends the sentence', () {
      const people = ['HANA GIRMA', 'DAWIT ALEMU', 'LIYA ASSEFA', 'ABEBE TOLA'];
      const amharic = ['ሃና ግርማ', 'ዳዊት አለሙ', 'ማርታ ኃይሌ', 'አበበ ከበደ'];
      for (final (message, names)
          in <(String Function(String name, int k), List<String>)>[
        (
          (name, k) => 'ETB ${20 + k}.00 TRANSFER TO $name. BALANCE ETB '
              '${800 + k}.10.',
          people,
        ),
        (
          (name, k) => 'etb ${20 + k}.00 transfer to $name. balance etb '
              '${800 + k}.10.',
          [for (final name in people) name.toLowerCase()],
        ),
        ((name, k) => 'ገቢ ሆኗል፦ መጠን ${20 + k}.00 ብር፣ ላኪ $name።', amharic),
        ((name, k) => 'ውድ ደንበኛ ${20 + k}.00 ብር ተልኳል ለ$name።', amharic),
      ]) {
        for (final count in [1, 2, 3]) {
          final candidates = _candidates(
            message(names.last, 0),
            [for (var k = 0; k < count; k++) message(names[k], k + 1)],
          );
          final [first, last] = names.last.split(' ');
          expect(candidates.lit(_name), [endsWith(first), last],
              reason: '${message(names.last, 0)} with $count others');
        }
      }
    });

    test('without other messages none is lit, and the question still comes',
        () {
      final candidates = _candidates(transfer('SELAM TESFAYE', 0));
      expect(candidates.lit(_name), isEmpty);
      expect(candidates.asks(_name), isTrue);
      expect(candidates.canAnswer(_name, candidates.at('SELAM')), isTrue);
    });
  });

  group('money from abroad', () {
    String received(String sent, {String rate = '161.25'}) =>
        'You have received ETB 5,401.88 from Hana Girma with transaction '
        'number DL51QWE7RT. Your balance is ETB 14,351.88. Sent: $sent. '
        'Rate: $rate.';

    test('what was sent and its rate answer nothing', () {
      for (final (sent, rate) in [
        ('33.50USD', '161.25'), ('33.50 USD', '161.25'), //
        ('USD 33.50', '161.25'), ('USD33.50', 'ETB 161.25'),
        (r'$33.50', '161.25'), ('€33.50', '161.25'),
        ('33.5 GBP', '161.25'), ('1 USD, 33.50 USD', '161.25'),
      ]) {
        final candidates = _candidates(received(sent, rate: rate));
        for (final field in [_amount, _balance, _fee]) {
          expect(
            candidates.lit(field).toSet().difference({'1'}),
            {'5,401.88', '14,351.88'},
            reason: '$sent at $rate, ${field.name}',
          );
        }
        // Nobody is stuck should that ever be wrong.
        final at = candidates.at('161.25');
        expect(candidates.canAnswer(_fee, at), isTrue);
        expect(candidates.lit(_reference), ['DL51QWE7RT'], reason: sent);
      }
      final candidates = _candidates(received('33.50USD'));
      expect(
        candidates.asks(_fee, taken: {
          candidates.at('5,401.88'),
          candidates.at('14,351.88'),
        }),
        isFalse,
      );
    });

    test('a number that makes something else stays lit', () {
      // Not the rate of this payment.
      expect(
        _candidates(received('33.50USD', rate: '7.00')).lit(_fee),
        contains('7.00'),
      );
      // 20 birr and its 15% VAT happen to make the 60 of the payment.
      final fees = _candidates(
        'You sent ETB 60.00 to HANA GIRMA. The service charge is ETB 20.00 and '
        'VAT 3.00. Your balance is ETB 900.10.',
      );
      expect(fees.lit(_fee), ['60.00', '20.00', '3.00', '900.10']);
      // An account in dollars, where the fee happens to do the same.
      final dollars = _candidates(
        'You paid USD 100.00 to HANA GIRMA. Fee USD 2.00. Balance USD 200.00.',
      );
      expect(dollars.lit(_fee), ['100.00', '2.00', '200.00']);
    });
  });

  group('the transaction number', () {
    String message(int k, {bool withNumber = true}) =>
        'You paid ETB ${25000 + k} at agent 771204 on ${10 + k}-AUG-26 '
        '11:4$k:06.${withNumber ? ' Ref FT2530$k' 'XK9.' : ''}\n'
        'https://bank.example.et/receipt/77$k$k';

    test('a link is lit only when nothing else can be it', () {
      final others = [message(1), message(2), message(3)];
      final candidates = _candidates(message(0), others);
      // Not the amount, the agent, who is in every message, or the date: two
      // payments of one day would be taken for one.
      expect(candidates.lit(_reference), ['FT25300XK9']);

      for (final other in [
        'Oct-27-2026', '27OCT2026', '+251911000111', '251911000111', //
        '0911000111',
      ]) {
        final body = 'Paid ETB 90.00 to HANA GIRMA $other. Ref FT25300XK9.';
        expect(_candidates(body).lit(_reference), ['FT25300XK9'],
            reason: other);
      }

      final linkOnly = _candidates(message(0, withNumber: false), [
        for (var k = 1; k < 4; k++) message(k, withNumber: false),
      ]);
      expect(
          linkOnly.lit(_reference), ['https://bank.example.et/receipt/7700']);

      final agent = candidates.at('771204');
      expect(candidates.isInMostOthers(agent), isTrue);
      expect(candidates.canAnswer(_reference, agent), isFalse);
      // Payments are told apart by it, so never just a word, also when there
      // is nothing to compare with.
      final alone = _candidates('Paid ETB 5.00 to HANA. Ref DHAKOASCFL');
      expect(alone.canAnswer(_reference, alone.at('Ref')), isFalse);
      expect(alone.canAnswer(_reference, alone.at('DHAKOASCFL')), isTrue);
      // With one other message there's no telling.
      expect(
        _candidates(message(0), [message(1)]).canAnswer(_reference, agent),
        isTrue,
      );
    });
  });

  test('the right answer is lit on every question of every type', () {
    for (final MapEntry(key: name, value: bank) in allWordings.entries) {
      for (final type in bank.types) {
        final phone = madeUpInbox(BankWording(bank.account, [type]), 7, 5);
        final message = phone.first;
        final tokens = SmsTokenizer.tokenize(message.body);
        final candidates = SmsAnswerCandidates(
          tokens: tokens,
          others: [for (final other in phone.skip(1)) other.body],
        );
        int at(SmsTemplateField field) =>
            tokens.indexWhere((t) => t.start == message.parts[field]!.start);

        for (final field in message.parts.keys) {
          // A person who is in most of the other messages isn't lit.
          if (field == SmsTemplateField.counterparty) continue;
          expect(candidates.lightsUp(field, at(field)), isTrue,
              reason: '${field.name} of $name: ${message.body}');
        }
        final amount = at(SmsTemplateField.amount);
        expect(
          candidates.lightsUp(SmsTemplateField.account, amount),
          isFalse,
          reason: '$name: ${message.body}',
        );
        expect(
          candidates.asksForAccount,
          message.parts.containsKey(SmsTemplateField.account),
          reason: '$name: ${message.body}',
        );
      }
    }
  });

  test('a question whose words are all taken has nothing left to ask', () {
    final candidates = _candidates(
      'Your account 1000****5678 was debited with ETB 50.00. Balance ETB 90.00.',
    );
    final amount = candidates.at('50.00');
    final balance = candidates.at('90.00');
    expect(candidates.asks(_balance, taken: {amount}), isTrue);
    expect(candidates.asks(_fee, taken: {amount, balance}), isFalse);
    expect(candidates.asks(_amount, taken: {amount, balance}), isTrue);
  });
}
