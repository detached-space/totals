import 'package:flutter_test/flutter_test.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// What a round reads and, more to the point, what it leaves alone.

List<String> _words(String body) => [
      for (final token in SmsTokenizer.tokenize(body))
        if (!token.isSpace) token.text,
    ];

/// The words from the first of [text]'s words to the last, in the message.
SmsTokenRange _tap(List<SmsToken> tokens, String text) {
  final wanted = _words(text);
  final words = [
    for (var i = 0; i < tokens.length; i++)
      if (!tokens[i].isSpace) i,
  ];
  for (var at = 0; at + wanted.length <= words.length; at++) {
    final found = [
      for (var k = 0; k < wanted.length; k++) tokens[words[at + k]].text,
    ];
    if (found.join(' ') == wanted.join(' ')) {
      return SmsTokenRange(words[at], words[at + wanted.length - 1]);
    }
  }
  throw StateError('"$text" is not in the message');
}

/// A round taught from [example]: the pattern, and what it reads.
class _Round {
  _Round(
    String example,
    Map<SmsTemplateField, String> taps, {
    bool isCredit = false,
    List<String> others = const [],
  }) {
    final tokens = SmsTokenizer.tokenize(example.trim());
    result = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        for (final entry in taps.entries) entry.key: _tap(tokens, entry.value),
      },
      isCredit: isCredit,
      others: others,
    );
    regex = SmsTemplateBuilder.compile(result.regex);
  }

  late final SmsTemplateBuildResult result;
  late final RegExp regex;

  RegExpMatch? read(String body) => regex.firstMatch(body.trim());
  bool reads(String body) => read(body) != null;
  String? amount(String body) => read(body)?.namedGroup('amount');
}

const _amount = SmsTemplateField.amount;
const _balance = SmsTemplateField.balance;
const _account = SmsTemplateField.account;
const _name = SmsTemplateField.counterparty;
const _reference = SmsTemplateField.reference;
const _fee = SmsTemplateField.fee;

void main() {
  group('numbers', () {
    test('a whole number leaves the comma after it', () {
      const body = 'Your account has been credited with 5000, Ref FT103AB09. '
          'Thank you.';
      final round = _Round(body, {_amount: '5000'}, isCredit: true);
      expect(round.result.values[_amount], '5000');
      expect(round.amount(body.replaceAll('5000', '12,500')), '12,500');

      const balance = 'Your account was debited with ETB 300. Your balance is '
          'ETB 9000, thank you.';
      final last = _Round(balance, {_amount: '300', _balance: '9000'});
      expect(last.result.values[_balance], '9000');
    });

    test('a sign or a period before a number is a word of its own', () {
      const written = {
        '-1,250.00': ['-', '1,250.00'],
        'ETB-1,250.00': ['ETB', '-', '1,250.00'],
        'ETB -1,250.00': ['ETB', '-', '1,250.00'],
        '-ETB1,250.00': ['-', 'ETB', '1,250.00'],
        '-ETB 1,250.00': ['-', 'ETB', '1,250.00'],
        'ETB+500': ['ETB', '+', '500'],
        '+1,250.00': ['+', '1,250.00'],
        'Br.500': ['Br', '.', '500'],
        'ETB.1,250.00.': ['ETB', '.', '1,250.00', '.'],
        'ETB. 500': ['ETB', '.', '500'],
        'ብር.500': ['ብር', '.', '500'],
        'Amt:-500.00': ['Amt', ':', '-', '500.00'],
      };
      for (final entry in written.entries) {
        expect(_words(entry.key), entry.value, reason: entry.key);
      }

      // Dates, ranges, codes and phone numbers stay whole.
      for (final whole in [
        '2026-12-23', 'FT-123', '100-200', '12-AUG-26', 'BR-2026-0042', //
        '+251911000111', '-REF12', '10:30-11:45',
      ]) {
        expect(_words(whole), [whole]);
      }
    });

    test('reads an amount written with a sign or a period', () {
      const messages = {
        'has been debited with ETB-1,250.00 value date': 'ETB-75.50',
        'has been debited with ETB -1,250.00 value date': 'ETB -75.50',
        'has been debited with Br.1,250.00 value date': 'Br.75.50',
        'has been debited with ETB. 1,250.00 value date': 'ETB. 75.50',
        'has been debited with -1,250.00 value date': '-75.50',
      };
      for (final entry in messages.entries) {
        final body = 'Your account 01304xxxxx5678 ${entry.key} 2026-10-27. '
            'Balance: ETB8,420.15.';
        final round = _Round(body, {_amount: '1,250.00', _balance: '8,420.15'});
        final next = body.replaceFirst(
          RegExp(r'(?:ETB\.? ?|Br\.)?-?1,250\.00'),
          entry.value,
        );
        expect(round.amount(next), '75.50', reason: next);
        expect(round.read(next)?.namedGroup('balance'), '8,420.15');
      }

      // The sign can be all that tells money out from money in.
      final out = _Round(
        'Acct 1000****5678 ETB -500.00 on 27/10/2026. Bal ETB 9,000.00.',
        {_amount: '500.00', _balance: '9,000.00'},
      );
      expect(
        out.reads(
            'Acct 1000****5678 ETB 500.00 on 28/10/2026. Bal ETB 9,500.00.'),
        isFalse,
      );
    });

    test('an Ethiopic mark ends a word, with or without a space after it', () {
      const written = {
        '9,250.15፡፡': ['9,250.15', '፡', '፡'],
        'ነው፡፡ቀሪ': ['ነው', '፡', '፡', 'ቀሪ'],
        '9,250.15።ቀሪ': ['9,250.15', '።', 'ቀሪ'],
        'ቁጥር፡CJ1001XK9': ['ቁጥር', '፡', 'CJ1001XK9'],
        // The colon of a time stays.
        '3፡30': ['3፡30'],
        '10፡30፡፡': ['10፡30', '፡', '፡'],
      };
      for (final entry in written.entries) {
        expect(_words(entry.key), entry.value, reason: entry.key);
      }
    });

    test('a comma beside a letter ends a word, also with no space after it',
        () {
      expect(_words('Dear Customer,you bought'),
          ['Dear', 'Customer', ',', 'you', 'bought']);
      expect(_words('at 12:20,Txn ID: 9A1'),
          ['at', '12:20', ',', 'Txn', 'ID', ':', '9A1']);
      expect(_words('to HANA GIRMA,Ref 5'),
          ['to', 'HANA', 'GIRMA', ',', 'Ref', '5']);
      expect(_words('paid 1,250.00,Fee 10'),
          ['paid', '1,250.00', ',', 'Fee', '10']);
      expect(_words('10.00Br.,Txn'), ['10.00', 'Br', '.', ',', 'Txn']);
      expect(_words('1,250.00 and 12,500'), ['1,250.00', 'and', '12,500']);
      const body = 'Dear Customer,you bought 1,250.00Br. at 12:20,Txn ID: 9A1.';
      expect(
          SmsTokenizer.tokenize(body).map((token) => token.text).join(), body);
    });

    test('messages that leave out the space after a comma', () {
      String airtime(String amount, String to, String at, String reference,
              String balance) =>
          'Dear Customer,you bought ${amount}Br. of Airtime for $to on $at,Txn '
          'ID: $reference your Lake Birr account balance is ${balance}Br. '
          'Thank you for choosing Lake Birr!';
      final others = [
        airtime(
            '25.00', '251911000999', '25/10/26 08:11', '9A277QBNHK', '15.50'),
        airtime(
            '5.00', '251911000385', '26/10/26 17:42', '9A377QCNHL', '10.50'),
      ];
      final round = _Round(
        airtime(
            '10.00', '251911000385', '24/10/26 12:20', '9A177QANHJ', '40.50'),
        const {
          _amount: '10.00',
          _balance: '40.50',
          _reference: '9A177QANHJ',
        },
        others: others,
      );
      expect(others.map(round.amount), ['25.00', '5.00']);
      expect(round.read(others.first)!.namedGroup('balance'), '15.50');
      expect(round.read(others.first)!.namedGroup('reference'), '9A277QBNHK');

      // The name on its own, and not with the word glued to it.
      String paid(String amount, String name, String at) =>
          'Dear Abebe,you paid ETB $amount to $name,on $at.Thank you!';
      final named = _Round(
        paid('300.00', 'HANA GIRMA', '24/10/26 12:20'),
        const {_amount: '300.00', _name: 'HANA GIRMA'},
        others: [paid('45.00', 'SELAM CAFE', '25/10/26 09:05')],
      );
      final other = named.read(paid('60.00', 'ABDI TOLA', '27/10/26 10:00'));
      expect(other!.namedGroup('receiver'), 'ABDI TOLA');
    });

    test('a greeting is never what keeps a message from being taught', () {
      for (final greeting in [
        'Dear Abebe/Hana',
        'Dear Abebe:',
        'Dear Mr.Abebe',
        'Dear Customer;',
        'Dear Abebe_K',
        'Hi Abebe!',
        'ውድ አበበ፣',
      ]) {
        String body(String amount) =>
            '$greeting your account has been debited with ETB $amount today.';
        final round = _Round(
          body('120.00'),
          const {_amount: '120.00'},
          others: [body('75.50')],
        );
        expect(round.amount(body('75.50')), '75.50', reason: greeting);
      }
    });

    test('an account number can come after a #', () {
      String alert(String account, String amount) =>
          'Dear Customer, your A/C $account has been debited with ETB $amount '
          'on 27/10/2026. Balance: ETB 8,420.15.';
      for (final (written, account) in [
        ('#1000****5678', '1000****5678'),
        ('#1000123456789', '1000123456789'),
        // Here the # stand for the hidden digits.
        ('####5678', '####5678'),
      ]) {
        final round = _Round(
          alert(written, '1,250.00'),
          {_account: account, _amount: '1,250.00', _balance: '8,420.15'},
          others: [alert(written, '300.00')],
        );
        expect(
          round.read(alert(written, '75.50'))?.namedGroup('account'),
          account,
        );
      }
      // Never the end of a longer one.
      final whole = _Round(
        alert('1000123456789', '1,250.00'),
        {_account: '1000123456789', _amount: '1,250.00'},
      );
      expect(whole.reads(alert('1000##5678', '75.50')), isFalse);
    });

    test('a date with dots is not an amount', () {
      const places = ['Bole', 'Piassa', 'Merkato', 'Sarbet'];
      const people = [
        'Eden Tesfaye',
        'Hana Girma',
        'Dawit Alemu',
        'Liya Haile'
      ];
      // Beside a word that changes: a branch, or a name nobody tapped.
      for (final when in <String Function(int k)>[
        (k) => 'at ${places[k]} 2$k.10.2026',
        (k) => 'for ${people[k]} 2$k.10.2026 03:09',
        (k) => 'on 2$k.10.26 at ${places[k]}',
      ]) {
        String message(int k) =>
            'Dear Customer, ETB ${k + 1}50.00 was debited from your account '
            '1000****5678 ${when(k)}. Balance: ETB ${k + 1},420.15.';
        final round = _Round(
          message(0),
          {_amount: '150.00', _account: '1000****5678', _balance: '1,420.15'},
          others: [message(1), message(2)],
        );
        expect(round.amount(message(3)), '450.00', reason: message(3));
        expect(round.read(message(3))?.namedGroup('balance'), '4,420.15');
      }
    });

    test('a number is never a piece of an account, a date or a time', () {
      final round = _Round(
        'Paid 500 on 27/10/2026',
        {_amount: '500'},
      );
      for (final other in ['1000****5678', '27/10/2026', '10:30', '15%']) {
        expect(round.reads('Paid $other on 27/10/2026'), isFalse,
            reason: other);
      }
      // A colon before it is fine: "Available Balance:14.04".
      const alert = 'Your A/C 00703***70215678 has been Debited with ETB 400. '
          'Available Balance:14.04. Thanks!';
      final taught = _Round(alert, {_amount: '400', _balance: '14.04'});
      expect(taught.result.values[_balance], '14.04');
    });
  });

  group('money in and money out', () {
    // Worded alike but for the verb, so they are one type.
    String wallet(int k, String wording, String fullStop) {
      const names = ['አበበ ከበደ', 'ሰላም ካፌ', 'ዳዊት አለሙ', 'ሃና ግርማ', 'ሙሉ በቀለ'];
      return 'ውድ ደንበኛ በ${k % 28 + 1}/10/2026 ${150 * (k + 1)}.00 ብር '
              '${wording.replaceFirst('*', names[k % names.length])}። የግብይት '
              'ቁጥርዎ CJ${1000 + k}XK9 ነው። ቀሪ ሂሳብዎ ${9000 - 37 * k}.15 ብር ነው። '
          .replaceAll('። ', fullStop)
          .trim();
    }

    // As it's written, typed as two colons, and without a space after it.
    for (final fullStop in ['። ', '፡፡ ', ':: ', '።']) {
      test('90 Amharic messages with three verbs and "$fullStop"', () {
        const wordings = {
          'ከ* ተቀብለዋል': true, // received
          'ለ* በስኬት ልከዋል': false, // sent
          'ለ* ከፍለዋል': false, // paid
        };
        final messages = [
          for (var k = 0; k < 30; k++)
            for (final (at, wording) in wordings.keys.indexed)
              (
                body: wallet(3 * k + at, wording, fullStop),
                credit: wordings[wording]!,
              ),
        ];
        final bodies = [for (final message in messages) message.body];
        expect(SmsMessageGrouper.group(bodies), hasLength(1),
            reason: 'one type on the screen');

        // Taught until every message is read, with and without the name.
        for (final withName in [true, false]) {
          final rounds = <(_Round, bool)>[];
          while (true) {
            final next = messages.indexWhere(
              (message) => !rounds.any((round) => round.$1.reads(message.body)),
            );
            if (next < 0) break;
            final body = bodies[next];
            String after(String from, String to) =>
                RegExp('$from(.+?)$to').firstMatch(body)!.group(1)!;
            rounds.add((
              _Round(
                body,
                {
                  _amount: after(r'2026 ', ' ብር'),
                  if (withName)
                    _name: after(r'\.00 ብር ', r' (?:ተቀብለዋል|በስኬት|ከፍለዋል)'),
                  _reference: after('ቁጥርዎ ', ' ነው'),
                  _balance: after('ሂሳብዎ ', ' ብር'),
                },
                isCredit: messages[next].credit,
                others: [
                  for (final other in bodies)
                    if (other != body) other,
                ],
              ),
              messages[next].credit,
            ));
            expect(rounds.length, lessThan(8));
          }
          for (final message in messages) {
            final (_, credit) =
                rounds.firstWhere((round) => round.$1.reads(message.body));
            expect(credit, message.credit, reason: message.body);
          }
          expect(rounds, hasLength(3), reason: 'one round for each verb');
        }
      });
    }

    test('"sent by" is never read by a round about "sent to"', () {
      String sent(String way, String name, String amount) =>
          'ETB $amount sent $way $name on 27/10/2026 10:30. Ref FT25300XK9. '
          'New balance ETB 9,250.15.';
      final example = sent('by', 'ABEBE KEBEDE', '5,000.00');
      // Whatever else is on the phone: nothing, one message, or a few.
      for (final others in [
        const <String>[],
        [sent('to', 'HANA TESFAYE', '300.00')],
        [
          sent('to', 'HANA TESFAYE', '300.00'),
          sent('to', 'DAWIT ALEMU', '450.00'),
          sent('by', 'SELAM GIRMA', '20.00'),
        ],
      ]) {
        final round = _Round(
          example,
          {_amount: '5,000.00', _name: 'ABEBE KEBEDE', _balance: '9,250.15'},
          isCredit: true,
          others: others,
        );
        final other = sent('by', 'MARTA HAILE', '75.50');
        expect(round.read(other)?.namedGroup('sender'), 'MARTA HAILE');
        expect(round.reads(sent('to', 'MARTA HAILE', '75.50')), isFalse,
            reason: '${others.length} others');
      }

      // Also when nobody tapped the name.
      final nameless = _Round(
        example,
        {_amount: '5,000.00', _balance: '9,250.15'},
        isCredit: true,
        others: [
          sent('to', 'HANA TESFAYE', '300.00'),
          sent('to', 'DAWIT ALEMU', '450.00'),
        ],
      );
      expect(nameless.reads(sent('to', 'MARTA HAILE', '75.50')), isFalse);
    });

    test('ገቢ ተደርጓል is never read by a round about ወጪ ተደርጓል', () {
      String alert(String word, String amount) =>
          'ውድ ደንበኛ ሂሳብዎ 1000****5678 ላይ ብር $amount በ27/10/2026 $word ተደርጓል። '
          'ቀሪ ሂሳብዎ ብር 9,250.15 ነው።';
      const taps = {_amount: '5,000.00', _balance: '9,250.15'};
      final example = alert('ገቢ', '5,000.00');
      for (final others in [
        [alert('ወጪ', '300.00')],
        [alert('ወጪ', '300.00'), alert('ወጪ', '450.00'), alert('ገቢ', '20.00')],
        // A third word before the same verb: "deducted".
        [alert('ወጪ', '300.00'), alert('ተቀናሽ', '450.00')],
        [
          for (var k = 1; k < 9; k++)
            alert(const ['ወጪ', 'ተቀናሽ', 'ገቢ'][k % 3], '${k}00.00'),
        ],
      ]) {
        final round = _Round(example, taps, isCredit: true, others: others);
        expect(round.amount(alert('ገቢ', '75.50')), '75.50');
        expect(round.reads(alert('ወጪ', '75.50')), isFalse);
        expect(round.reads(alert('ተቀናሽ', '75.50')), isFalse);
      }
    });

    test('what comes after a tapped name belongs to the verb', () {
      // One message of each kind is all there is, and the name stands right
      // before the word that decides.
      String wallet(String name, String word) =>
          'ውድ ደንበኛ 300.00 ብር $name $word ተደርጓል። ቀሪ ሂሳብዎ 9,250.15 ብር ነው።';
      final round = _Round(
        wallet('ከአበበ ከበደ', 'ገቢ'),
        {_amount: '300.00', _name: 'ከአበበ ከበደ', _balance: '9,250.15'},
        isCredit: true,
        others: [wallet('ለሰላም ካፌ', 'ወጪ')],
      );
      expect(
          round.read(wallet('ከሃና ግርማ', 'ገቢ'))?.namedGroup('sender'), 'ከሃና ግርማ');
      expect(round.reads(wallet('ለሃና ግርማ', 'ወጪ')), isFalse);

      String line(String name, String code) =>
          'Acct 1000****5678 ETB 300.00 $name $code\nBal ETB 9,250.15';
      final short = _Round(
        line('Abebe Kebede', 'CR'),
        {_amount: '300.00', _name: 'Abebe Kebede', _balance: '9,250.15'},
        isCredit: true,
        others: [line('Selam Cafe', 'DR')],
      );
      expect(short.reads(line('Hana Girma', 'CR')), isTrue);
      expect(short.reads(line('Hana Girma', 'DR')), isFalse);
    });

    test('a verb before a comma, or beside an English word, is one too', () {
      String wallet(String name, String verb) =>
          'ውድ ደንበኛ 300.00 ብር airtime $name $verb፣ ቀሪ ሂሳብዎ 9,250.15 ብር ነው።';
      for (final others in [
        [wallet('ለሰላም ካፌ', 'ልከዋል')],
        [wallet('ለሰላም ካፌ', 'ልከዋል'), wallet('ለዳዊት አለሙ', 'ከፍለዋል')],
      ]) {
        final round = _Round(
          wallet('ከአበበ ከበደ', 'ተቀብለዋል'),
          {_amount: '300.00', _balance: '9,250.15'},
          isCredit: true,
          others: others,
        );
        expect(round.reads(wallet('ለሃና ግርማ', 'ልከዋል')), isFalse);
        expect(round.reads(wallet('ለሃና ግርማ', 'ከፍለዋል')), isFalse);
      }
    });

    test('one of three small words tells the messages apart', () {
      String transfer(String way, String amount) =>
          'ETB $amount has been transferred $way your account 1000****5678 on '
          '27/10/2026. Your balance is ETB 8,420.15.';
      final round = _Round(
        transfer('to', '1,250.00'),
        {_amount: '1,250.00', _balance: '8,420.15'},
        isCredit: true,
        others: [
          transfer('from', '300.00'),
          transfer('within', '450.00'),
          transfer('from', '20.00'),
        ],
      );
      expect(round.reads(transfer('to', '75.50')), isTrue);
      expect(round.reads(transfer('from', '75.50')), isFalse);
      expect(round.reads(transfer('within', '75.50')), isFalse);
    });

    test('a verb stays, however many others there are', () {
      // In Afaan Oromo the verb ends the sentence too.
      String transfer(String verb, String amount) =>
          'Maamila kabajamoo, herrega keessan irraa ETB $amount gara ABEBE '
          'KEBEDE $verb. Haftee herregaa ETB 8,420.15.';
      final round = _Round(
        transfer('ergameera', '1,250.00'),
        {_amount: '1,250.00', _balance: '8,420.15'},
        others: [
          for (final verb in [
            'galii', 'kaffalameera', 'deebiyeera', 'bahii', 'kutameera', //
          ])
            transfer(verb, '300.00'),
        ],
      );
      expect(round.amount(transfer('ergameera', '75.50')), '75.50');
      expect(round.reads(transfer('galii', '75.50')), isFalse);
      expect(round.reads(transfer('kaffalameera', '75.50')), isFalse);
    });

    test('an untapped name at the end of the sentence can still change', () {
      String notice(String name) => 'Please be informed that ETB 500.00 Funds '
          'Transfer is made to your account 1201*****5678 from $name. '
          'Available Balance: 9,000.00.';
      final round = _Round(
        notice('Hana Girma'),
        {_amount: '500.00', _account: '1201*****5678', _balance: '9,000.00'},
        isCredit: true,
        others: [notice('Dawit Alemu'), notice('Selam Tesfaye Bekele')],
      );
      expect(round.reads(notice('Marta Haile')), isTrue);
    });

    test('a payment word stays when the other messages word it differently',
        () {
      // Both say "debited" somewhere, so they are of one type.
      const example = 'Dear Almaz, You have transfered ETB 1,250.00 to Hana '
          'Girma from your account 1*****5678. Your account has been debited '
          'with a fee of ETB 5.00.';
      const others = [
        'Dear Almaz your Account 1*****5678 has been debited with ETB 300.00 '
            'for your account fee.',
        'Dear Almaz your Account 1*****5678 has been debited with ETB 75.00 '
            'for your account fee.',
      ];
      // Only the amount tapped, so little else is asked of a message.
      final round = _Round(example, {_amount: '1,250.00'}, others: others);
      expect(
        round.reads('Dear Almaz, You have received ETB 500.00 from Dawit '
            'Alemu to your account 1*****5678.'),
        isFalse,
      );
    });

    group('worded alike but for one thing', () {
      const people = [
        'YONAS ALEMU',
        'HANA GIRMA',
        'ELIAS TOLA',
        'SELAM',
        'LIYA'
      ];
      const amharicPeople = [
        'አበበ ከበደ', 'ሰላም ካፌ', 'ዳዊት አለሙ', 'ሃና ግርማ', 'ሙሉ በቀለ', //
      ];
      String amount(int k) => '${k + 1}50.00';
      String balance(int k) => '9,${k}00.10';

      // Teaches each of the kinds and hands the round the messages of the
      // others: alone on the phone, beside one of another kind, and with one
      // and three of each. `wording` makes message number k of a kind.
      void neverMixes(
        List<String> kinds,
        String Function(String kind, int k) wording, {
        String Function(String kind, int k)? name,
      }) {
        for (final kind in kinds) {
          final rest = [
            for (final other in kinds)
              if (other != kind) other,
          ];
          for (final others in [
            <String>[],
            [wording(rest.first, 1)],
            for (final each in [1, 3])
              [
                for (var k = 1; k <= each; k++) wording(kind, k),
                for (final (at, other) in rest.indexed)
                  for (var k = 1; k <= each; k++) wording(other, (k + at) % 5),
              ],
          ]) {
            final round = _Round(
              wording(kind, 0),
              {
                _amount: amount(0),
                if (name != null) _name: name(kind, 0),
                _balance: balance(0),
              },
              others: others,
            );
            for (final other in rest) {
              for (var k = 0; k < 5; k++) {
                expect(round.reads(wording(other, k)), isFalse,
                    reason: '${others.length} others: ${wording(other, k)}\n'
                        'taught ${wording(kind, 0)}');
              }
            }
            expect(round.amount(wording(kind, 4)), amount(4),
                reason: '${others.length} others: ${wording(kind, 4)}');
          }
        }
      }

      test('"Cash Deposit" and "Bill Payment", with no verb', () {
        for (final kinds in [
          ['Cash Deposit', 'Bill Payment', 'Fund Transfer'],
          ['cash deposit', 'bill payment', 'fund transfer'],
          ['Cash In', 'Cash Out'],
        ]) {
          for (final wording in <String Function(String kind, int k)>[
            (kind, k) => 'Acct 1000****5678: ETB ${amount(k)} on 2$k/10/2026, '
                '$kind. Balance ETB ${balance(k)}.',
            (kind, k) => 'Dear Customer, your $kind of ETB ${amount(k)} was '
                'successful on 2$k/10/2026. Your balance is ETB ${balance(k)}.',
            // As the last word, after everything that was tapped.
            (kind, k) => 'Acct 1000****5678 ETB ${amount(k)} on 2$k/10/2026. '
                'Balance ETB ${balance(k)}. $kind',
            // A verb that says nothing, and one in the footer.
            (kind, k) => 'Dear Customer, your $kind of ETB ${amount(k)} has '
                'been received on 2$k/10/2026. Balance: ETB ${balance(k)}.',
            (kind, k) => 'Acct 1000****5678: ETB ${amount(k)} on 2$k/10/2026, '
                '$kind. Balance ETB ${balance(k)}. Get a debit card today!',
          ]) {
            neverMixes(kinds, wording);
          }
          // "Br." is short for the currency, not the end of the sentence.
          neverMixes(
            kinds,
            (kind, k) => 'Dear Customer, you made a ${amount(k)}Br. $kind at '
                '${people[k]} on 2$k/10/2026. Your balance is ${balance(k)}Br.',
            name: (_, k) => people[k],
          );
        }
      });

      test('what the message is about, right after the greeting', () {
        for (final kinds in [
          ['Cash In', 'Cash Out'],
          ['Deposit Alert', 'Payment Alert'],
        ]) {
          for (final heading in [
            'Dear Almaz *: ', 'DEAR ALMAZ *: ', 'Dear Almaz *\n', //
            'Dear Almaz *, ',
          ]) {
            neverMixes(
              kinds,
              (kind, k) => '${heading.replaceFirst('*', kind)}ETB ${amount(k)} '
                  'on 2$k/10/2026. Your balance is ETB ${balance(k)}.',
            );
          }
        }
      });

      test('a sign before the currency, or a code after the amount', () {
        for (final kinds in [
          ['+ETB *', '-ETB *'],
          ['ETB * CR', 'ETB * DR'],
          ['Incoming ETB *', 'Outgoing ETB *'],
          ['Transfer Alert: Incoming ETB *', 'Transfer Alert: Outgoing ETB *'],
        ]) {
          neverMixes(
            kinds,
            (kind, k) =>
                'Acct 1000****5678 ${kind.replaceFirst('*', amount(k))} '
                'on 2$k/10/2026. Bal ETB ${balance(k)}.',
          );
        }
      });

      test('one of five words before the same verb', () {
        // Income, expense, payment, transfer and interest in Afaan Oromo.
        neverMixes(
          ['galii', 'baasii', 'kaffaltii', 'dabarsa', 'dhala'],
          (kind, k) => 'Maamila kabajamoo, herrega keessan 1000****5678 '
              "irratti Qarshii ${amount(k)} guyyaa 2$k/10/2026 $kind ta'eera. "
              'Haftee Qarshii ${balance(k)}.',
        );
        neverMixes(
          ['ገቢ', 'ወጪ', 'ተቀናሽ', 'ተመላሽ', 'ክፍያ'],
          (kind, k) => 'ውድ ደንበኛ ${amount(k)} ብር ከ${amharicPeople[k]} $kind '
              'ተደርጓል። ቀሪ ሂሳብዎ ${balance(k)} ብር ነው።',
          name: (_, k) => 'ከ${amharicPeople[k]}',
        );
      });

      test('"from" and "to" as a letter of the name, or as a word', () {
        // All of them say "was transferred".
        for (final wording in <String Function(String way, int k)>[
          (way, k) => 'ውድ ደንበኛ ${amount(k)} ብር $way${amharicPeople[k]} ተላልፏል። '
              'ቀሪ ሂሳብዎ ${balance(k)} ብር ነው።',
          (way, k) => 'ውድ ደንበኛ በ2$k/10/2026 $way${amharicPeople[k]} '
              '${amount(k)} ብር ተላልፏል። ቀሪ ሂሳብዎ ${balance(k)} ብር ነው።',
          (way, k) => 'ውድ ደንበኛ $way${amharicPeople[k]} ${amount(k)} ብር ተላልፏል። '
              'ቀሪ ሂሳብዎ ${balance(k)} ብር ነው።',
        ]) {
          neverMixes(
            ['ከ', 'ለ'],
            wording,
            name: (way, k) => '$way${amharicPeople[k]}',
          );
        }
        neverMixes(
          ['ካብ', 'ናብ'],
          (way, k) => 'ክቡር ዓሚል ${amount(k)} ብር $way ${amharicPeople[k]} '
              'ተሰጋጊሩ። ተረፍ ${balance(k)} ብር እዩ።',
          name: (_, k) => amharicPeople[k],
        );
      });

      test('who did it, before the same verb', () {
        neverMixes(
          ['* has sent you ETB', 'you have sent * ETB'],
          (kind, k) => 'Dear Customer, ${kind.replaceFirst('*', people[k])} '
              '${amount(k)} on 2$k/10/2026. Your balance is ETB ${balance(k)}.',
          name: (_, k) => people[k],
        );
        neverMixes(
          ['to you by *', 'by you to *'],
          (kind, k) => 'ETB ${amount(k)} was paid '
              '${kind.replaceFirst('*', people[k])} on 2$k/10/2026. New balance '
              'ETB ${balance(k)}.',
          name: (_, k) => people[k],
        );
      });
    });

    test('nobody tapped the name: it can change, the word beside it can not',
        () {
      const people = ['አበበ ከበደ', 'ሰላም ካፌ', 'ዳዊት አለሙ', 'ሃና ግርማ', 'ሙሉ በቀለ'];
      String wallet(String way, int k, String said) =>
          'ውድ ደንበኛ ${k + 1}50.00 ብር $way${people[k]} $said። ቀሪ ሂሳብዎ '
          '9,${k}00.10 ብር ነው።';
      const taps = {_amount: '150.00', _balance: '9,000.10'};

      // The verb says it, so anyone's name will do.
      final sent = _Round(wallet('ለ', 0, 'ልከዋል'), taps, others: [
        wallet('ከ', 1, 'ተቀብለዋል'),
        wallet('ለ', 2, 'ከፍለዋል'),
        for (final k in [1, 2, 3]) wallet('ለ', k, 'ልከዋል'),
      ]);
      expect(sent.amount(wallet('ለ', 4, 'ልከዋል')), '550.00');
      expect(sent.reads(wallet('ከ', 4, 'ተቀብለዋል')), isFalse);
      expect(sent.reads(wallet('ለ', 4, 'ከፍለዋል')), isFalse);

      // Here it's the word between the name and the verb.
      final income = _Round(
        wallet('ከ', 0, 'ገቢ ተደርጓል'),
        taps,
        isCredit: true,
        others: [
          for (final k in [1, 2, 3]) wallet('ከ', k, 'ገቢ ተደርጓል'),
          for (final k in [1, 2, 3]) wallet('ለ', k, 'ወጪ ተደርጓል'),
        ],
      );
      expect(income.amount(wallet('ከ', 4, 'ገቢ ተደርጓል')), '550.00');
      expect(income.reads(wallet('ለ', 4, 'ወጪ ተደርጓል')), isFalse);
      // With one other message there's no telling, so nothing else is read.
      final early = _Round(wallet('ከ', 0, 'ገቢ ተደርጓል'), taps,
          isCredit: true, others: [wallet('ለ', 1, 'ወጪ ተደርጓል')]);
      expect(early.reads(wallet('ለ', 1, 'ወጪ ተደርጓል')), isFalse);
    });

    test('a branch, a shop or a reason says nothing about it', () {
      const people = ['HANA GIRMA', 'DAWIT ALEMU', 'LIYA HAILE', 'YONAS TOLA'];
      const places = ['Bole', 'Piassa', 'Ayat', 'Gerji'];
      const reasons = ['rent', 'school fee', 'a gift', 'the wedding'];
      String amount(int k) => '${k + 1}50.00';
      String balance(int k) => '9,${k}00.10';
      for (final (wording, hasName) in <(String Function(int k), bool)>[
        (
          (k) => 'Your account 1000****5678 has been credited with ETB '
              '${amount(k)} by ${people[k]} at ${places[k]} Branch on '
              '2$k/10/2026. Balance: ETB ${balance(k)}.',
          true,
        ),
        (
          (k) => 'Your account 1000****5678 has been debited with ETB '
              '${amount(k)} for ${reasons[k]} on 2$k/10/2026. Balance: ETB '
              '${balance(k)}.',
          false,
        ),
        (
          (k) => 'You have sent ETB ${amount(k)} to ${people[k]} '
              '(${reasons[k]}) on 2$k/10/2026. Reason: ${reasons[3 - k]}. '
              'Your balance is ETB ${balance(k)}.',
          true,
        ),
        // Only a noun says what happened.
        (
          (k) => 'A cash deposit of ETB ${amount(k)} by ${people[k]} at '
              '${places[k]} Branch was made to your account 1000****5678 for '
              '${reasons[k]}. Balance: ETB ${balance(k)}.',
          true,
        ),
      ]) {
        // One other message is enough to see what changes.
        for (final others in [
          [wording(1)],
          [wording(1), wording(2)],
        ]) {
          final round = _Round(
            wording(0),
            {
              _amount: amount(0),
              if (hasName) _name: people[0],
              _balance: balance(0),
            },
            others: others,
          );
          expect(round.amount(wording(3)), amount(3),
              reason: '${others.length} others: ${wording(3)}');
          expect(round.read(wording(3))?.namedGroup('balance'), balance(3));
          if (hasName) {
            expect(round.read(wording(3))?.namedGroup('receiver'), people[3]);
          }
        }
      }
    });
  });

  group('to the end of the sentence', () {
    test('a word after the last tap decides too', () {
      String alert(String amount, String end) =>
          'Acct 1000****5678: ETB $amount $end. Thank you for banking with us.';
      final round = _Round(
        alert('1,250.00', 'has been debited'),
        {_account: '1000****5678', _amount: '1,250.00'},
      );
      expect(round.amount(alert('75.00', 'has been debited')), '75.00');
      expect(round.reads(alert('75.00', 'has been credited')), isFalse);

      String transfer(String amount, String name, String end) =>
          'Your transfer of ETB $amount to $name with Ref FT25301XK9 $end.';
      final sent = _Round(
        transfer('1,250.00', 'ABEBE KEBEDE', 'was successful'),
        {
          _amount: '1,250.00',
          _name: 'ABEBE KEBEDE',
          _reference: 'FT25301XK9',
        },
      );
      expect(sent.reads(transfer('75.50', 'HANA GIRMA', 'was successful')),
          isTrue);
      expect(
          sent.reads(transfer('75.50', 'HANA GIRMA', 'has failed')), isFalse);
      // The sentence has to end where it did.
      final paid =
          _Round('You paid ETB 500.00. Thank you.', {_amount: '500.00'});
      expect(paid.reads('You paid ETB 75.50. Bye.'), isTrue);
      expect(paid.reads('You paid ETB 75.50 and got it back. Bye.'), isFalse);
    });

    test('a period in a number, a name or a link is not its end', () {
      // "A/c No. 1000", "Bal. is", an initial, a link and "350.62" come before
      // the word that decides.
      String notice(String end) => 'From A/c No. 1000****5678 ETB 350.62 to '
          'ABEBE K. BEKELE, see https://bank.example.et/r.php?id=1.2 (Bal. is '
          'ETB 9.50) $end. Thank you.';
      final round = _Round(notice('completed'), {_amount: '350.62'});
      expect(round.reads(notice('completed')), isTrue);
      expect(round.reads(notice('cancelled')), isFalse);

      // Nor is a line break in the middle of it.
      String wrapped(String end) =>
          'You have ETB 350.62 from\nwallet 251911000111\n$end. Thank you.';
      final broken = _Round(wrapped('added'), {_amount: '350.62'});
      expect(broken.reads(wrapped('added')), isTrue);
      expect(broken.reads(wrapped('taken')), isFalse);
    });

    test('a fee the taught message did not have is never lost', () {
      String alert(String amount, [String more = '']) =>
          'Your account 1000****5678 was debited with ETB $amount$more';
      const fee = ' including a fee of ETB 9';
      // The message stops after the amount.
      final plain = _Round(alert('6,980'), {_amount: '6,980'});
      expect(plain.reads(alert('75.50')), isTrue);
      expect(plain.reads(alert('75.50', '.')), isTrue);
      expect(plain.reads(alert('75.50', '\nThank you')), isTrue);
      expect(plain.reads(alert('75.50', fee)), isFalse);

      // It goes on in words that change.
      final branch = _Round(
        alert('91.93', ' at Mexico branch'),
        {_amount: '91.93'},
        others: [
          alert('20.00', ' at Bole branch'),
          alert('30.00', ' by teller seven'),
          alert('40.00', ' by mobile'),
        ],
      );
      expect(branch.reads(alert('75.50', ' at CMC branch')), isTrue);
      expect(branch.reads(alert('75.50', ' at CMC branch$fee')), isFalse);
      // In a footer an amount is fine.
      expect(
        branch.reads(alert('75.50', ' at CMC branch. Win 1,000 Birr!')),
        isTrue,
      );
    });

    test('a footer is left out, and one without a full stop is cut short', () {
      String alert(String footer) =>
          'Your account was debited with ETB 75.50. Balance ETB 9,000.00$footer';
      final round = _Round(
        alert('. Get loans now!'),
        {_amount: '75.50', _balance: '9,000.00'},
      );
      expect(round.reads(alert('. Stay safe, call 951')), isTrue);
      final lines = _Round(
        alert('\nGet loans now!'),
        {_amount: '75.50', _balance: '9,000.00'},
      );
      expect(lines.reads(alert('\nStay safe')), isTrue);

      const long = ' thank you for banking with us and for any help call our '
          'office or visit the branch near';
      final endless = _Round(
        alert('$long you today'),
        {_amount: '75.50', _balance: '9,000.00'},
      );
      expect(endless.reads(alert('$long the old market')), isTrue);
    });
  });

  group('names', () {
    String transfer(String name, {String fee = ''}) =>
        'Dear Customer, you have transferred ETB 1,250.00 to $name$fee on '
        '27/10/2026. Your balance is ETB 8,420.15.';

    test('a shop can have a small number in its name', () {
      final round = _Round(
        transfer('ABEBE KEBEDE'),
        {
          _amount: '1,250.00',
          _name: 'ABEBE KEBEDE',
          _balance: '8,420.15',
        },
      );
      for (final shop in [
        'HILLTOP 22 CAFE', 'SHOP 7', 'ROMINA 4 KILO', '7 DAYS CAFE', //
        '3F FURNITURE', '24 HOUR PHARMACY', 'KEBELE 14 OFFICE',
      ]) {
        final read = round.read(transfer(shop));
        expect(read?.namedGroup('receiver'), shop);
        expect(read?.namedGroup('balance'), '8,420.15', reason: shop);
      }
      // A date, a time, a share or a longer number is something else.
      for (final more in [
        ' 27/10', ' 10:30', ' VAT 15%', ' fee 5', ' fee: 5', ' 994', //
        ' ref 12', ' 5 Birr',
      ]) {
        expect(round.reads(transfer('HANA TESFAYE', fee: more)), isFalse,
            reason: more);
      }
    });

    test('a name takes no fee and no longer number along', () {
      final round = _Round(
        transfer('ABEBE KEBEDE'),
        {
          _amount: '1,250.00',
          _name: 'ABEBE KEBEDE',
          _balance: '8,420.15',
        },
      );
      expect(
        round.read(transfer('SELAM CAFE PLC'))?.namedGroup('receiver'),
        'SELAM CAFE PLC',
      );
      for (final fee in [
        ' with service charge of ETB 5.75', ' with service charge of ETB 5', //
        ' with service charge of 5 Birr', ' with a fee of 5', ' 0911000111',
        '\nfee 5.75',
      ]) {
        expect(round.reads(transfer('HANA TESFAYE', fee: fee)), isFalse,
            reason: fee);
      }

      // A name that has a number itself can have one in other messages.
      final shop = _Round(
        transfer('513055 - Hilltop Cafe'),
        {_amount: '1,250.00', _name: '513055 - Hilltop Cafe'},
      );
      expect(
        shop.read(transfer('771204 - Garden Market'))?.namedGroup('receiver'),
        '771204 - Garden Market',
      );
    });

    test('nor do the words that change after it', () {
      String transfer(String name, String more) =>
          'Dear Customer, you have transferred ETB 1,250.00 to $name$more. '
          'Txn ID: FT25YXTSERVW. Thank you.';
      final round = _Round(
        transfer('ABEBE DESTA', ' by teller 7'),
        {_amount: '1,250.00', _name: 'ABEBE DESTA', _reference: 'FT25YXTSERVW'},
        others: [
          transfer('HANA GIRMA', ' at CMC branch'),
          transfer('SELAM CAFE', ' for house rent'),
          transfer('DAWIT ALEMU', ''),
        ],
      );
      expect(
        round
            .read(transfer('YONAS HAILE', ' at counter 5'))
            ?.namedGroup('receiver'),
        'YONAS HAILE',
      );
      expect(round.reads(transfer('LIYA ASSEFA', ' and commission ETB. 11')),
          isFalse);
      expect(round.reads(transfer('LIYA ASSEFA', ' and fee 9.50')), isFalse);
    });

    test('the name of a bank right after it is not part of it', () {
      // Nothing but the number of words shows where the one stops.
      String transfer(String name, String bank, int k) =>
          'Dear Abebe, you have successfully transferred ETB ${k + 1}50.00 from '
          'your account 5107******011 to $name $bank account 100012345$k on '
          '2026-10-2$k. Your balance is ETB 9,${k}00.10.';
      const people = [
        'Hana Girma', 'Selam Tesfaye Bekele', 'Dawit K. Alemu', 'Liya Haile', //
      ];
      const banks = [
        'Awash Bank', 'Commercial Bank of Ethiopia', 'tele birr', //
        'Bank of Abyssinia',
      ];
      final messages = [
        for (final (k, name) in people.indexed)
          for (final (j, bank) in banks.indexed)
            (name: name, bank: bank, body: transfer(name, bank, (k + j) % 10)),
      ];
      for (final taught in messages) {
        final round = _Round(
          taught.body,
          {
            _amount: RegExp(r'ETB (\S+)').firstMatch(taught.body)!.group(1)!,
            _name: taught.name,
          },
          others: [
            for (final other in messages)
              if (other.body != taught.body) other.body,
          ],
        );
        for (final other in messages) {
          // Two names before a long one can't be told from three.
          if (other.name == 'Liya Haile' || other.name == 'Hana Girma') {
            if (other.bank.split(' ').length > 2 && other.bank != taught.bank) {
              continue;
            }
          }
          expect(round.read(other.body)?.namedGroup('receiver'), other.name,
              reason: '${other.body}\ntaught ${taught.body}');
        }
        // A fee in the place of the bank is still not lost.
        expect(
          round.reads(taught.body
              .replaceFirst(taught.bank, 'with a service fee of ETB 5.00 for')),
          isFalse,
        );
      }
    });

    test('a line break right after the name ends it too', () {
      String notice(String name, String place, int k) =>
          'You sent ETB ${k + 1}50.00 to $name\n$place\nBalance ETB '
          '9,${k}00.10';
      final round = _Round(
        notice('Hana Girma', 'Merkato Branch', 0),
        {_amount: '150.00', _name: 'Hana Girma', _balance: '9,000.10'},
        others: [
          notice('Selam', 'Bole', 1),
          notice('Dawit K. Alemu', 'Ayat', 2)
        ],
      );
      // The place can have fewer words, and the name more.
      for (final (name, place) in [
        ('Liya Haile', 'Gerji Branch'),
        ('Liya Haile Desta', 'Old Airport'),
        ('Selam', 'CMC Branch'),
      ]) {
        expect(
          round.read(notice(name, place, 3))?.namedGroup('receiver'),
          name,
        );
      }
      expect(round.read(notice('Liya Haile', 'CMC', 3))?.namedGroup('receiver'),
          anyOf(isNull, 'Liya Haile'));
    });

    test('the mark right after the name stays', () {
      String notice(String name, String after) =>
          'You sent ETB 1,250.00 to $name$after Service fee ETB 5.00. Thanks.';
      final example = notice('Hana Girma', ', Ref. FT25301XK9.');
      // Some of the others have no comma, so it counts as changing.
      final round = _Round(
        example,
        {_amount: '1,250.00', _name: 'Hana Girma', _fee: '5.00'},
        others: [
          notice('Dawit Alemu', ' Ref. FT25300AB1.'),
          notice('Selam Cafe', ' Ref. FT25299CD2.'),
        ],
      );
      expect(round.result.values[_name], 'Hana Girma');
      expect(
        round
            .read(notice('Marta Haile Desta', ', Ref. FT25298EF3.'))
            ?.namedGroup('receiver'),
        'Marta Haile Desta',
      );
    });
  });

  test('another customer is greeted by another name', () {
    String message(String greeting, String amount) =>
        '$greeting your account 1000****5678 has been debited with ETB '
        '$amount to HANA GIRMA. Balance ETB 8,420.15.';
    const taps = {_amount: '55.00', _name: 'HANA GIRMA', _balance: '8,420.15'};

    final round = _Round(message('Dear Abebe,', '55.00'), taps, others: [
      message('Dear Abebe,', '75.00'),
      message('Dear Abebe,', '95.00'),
    ]);
    for (final greeting in [
      'Dear Abebe,',
      'Dear Sara,',
      'Dear SARA TESFAYE,'
    ]) {
      expect(round.amount(message(greeting, '20.00')), '20.00',
          reason: greeting);
    }
    expect(round.result.skeleton, startsWith('Dear …, your account'));
    expect(round.result.skeleton, isNot(contains('Abebe')));

    // With no comma, a line break, and in Amharic.
    final plain = _Round(message('Dear Abebe', '55.00'), taps);
    expect(plain.reads(message('Dear Sara', '20.00')), isTrue);
    final lines = _Round(message('Dear ABEBE\n', '55.00'), taps);
    expect(lines.reads(message('Dear SARA TESFAYE\n', '20.00')), isTrue);
    String amharic(String name) => 'ውድ $name፣ 500.00 ብር ከሰላም ካፌ ተቀብለዋል።';
    final wallet = _Round(amharic('አበበ'), {_amount: '500.00'}, isCredit: true);
    expect(wallet.reads(amharic('ሳራ')), isTrue);

    // "Dear Customer" in some messages and the name in others.
    final both = _Round(message('Dear Customer,', '55.00'), taps, others: [
      message('Dear Abebe,', '75.00'),
      message('Dear Abebe,', '95.00'),
    ]);
    expect(both.reads(message('Dear Abebe,', '20.00')), isTrue);

    // Only a name: what comes after "Dear Abebe" can say what happened.
    final cash = _Round(
      'Dear Customer cash deposit, ETB 500.00 on 27/10/2026.',
      {_amount: '500.00'},
      isCredit: true,
    );
    expect(cash.reads('Dear Customer cash advance, ETB 500.00 on 27/10/2026.'),
        isFalse);
  });

  test('a transaction number has letters and digits, whatever the first had',
      () {
    String message(String number) => 'You have received ETB 500.00 from HANA '
        'GIRMA. Your transaction number is $number. Your balance is ETB 90.00.';
    // One without a digit, and one without a letter.
    for (final example in ['DHAKOASCFL', '2603092000']) {
      final round = _Round(
        message(example),
        {_amount: '500.00', _reference: example, _balance: '90.00'},
        isCredit: true,
      );
      for (final other in [
        'DHA9OASCFL',
        'CFS07I3GTC',
        '2603092001',
        'QWERTY'
      ]) {
        expect(round.read(message(other))?.namedGroup('reference'), other);
      }
    }
    // All of the number or nothing: payments are told apart by it.
    final last = _Round(
      'Paid ETB 500.00. Ref 12345',
      {_amount: '500.00', _reference: '12345'},
    );
    expect(last.read('Paid ETB 75.50. Ref FT26358XK9')?.namedGroup('reference'),
        'FT26358XK9');
    expect(last.reads('Paid ETB 75.50. Ref TT-26358'), isFalse);
  });

  test('a date in words and a long link stay quick', () {
    String message(String when, String end) =>
        'Dear Almaz, ETB 90.00 was sent from your account 1000****5678 to '
        'MARTA HAILE on $when. Ref FT25301XK9. Balance ETB 8,135.15. $end';
    final example = message('Mon 27 Oct 2026 10:30:15 AM', 'Thank you.');
    final round = _Round(
      example,
      {
        _amount: '90.00',
        _account: '1000****5678',
        _name: 'MARTA HAILE',
        _reference: 'FT25301XK9',
        _balance: '8,135.15',
      },
      others: [
        message('Tue 28 Oct 2026 11:02:44 AM', 'Thank you.'),
        message('Wed 29 Oct 2026 09:12:03 PM', 'Thank you.'),
      ],
    );
    final link = 'https://docs.example.et/forms/${'aB3x9' * 40}';
    final nearly = [
      'Dear Almaz, ETB 90.00 was sent from your account 1000****5678 to MARTA '
          'HAILE. Balance ETB 8,135.15. Get your receipt on $link',
      message('$link $link', link),
      message('Mon 27 Oct 2026 10:30:15 AM', link).replaceAll('Ref', 'No'),
    ];
    final watch = Stopwatch()..start();
    for (final body in nearly) {
      expect(round.reads(body), isFalse);
    }
    // A few milliseconds; it was well over a second.
    expect(watch.elapsedMilliseconds, lessThan(200));
    expect(round.reads(message('Sat 01 Nov 2026 01:02:03 PM', link)), isTrue);
  });

  test('"Br.500" and "ETB. 500" are money when a payment is spotted', () {
    for (final body in [
      'Dear customer, Br.500 has been transferred to HANA.',
      'You have received ETB. 500 from HANA GIRMA.',
      'Your account 1000****5678 was debited with ETB -500 today.',
      'ውድ ደንበኛ 1000****5678 ብር.500 ገቢ ተደርጓል',
      'ውድ ደንበኛ Br.500.00 ገቢ ተደርጓል። ቀሪ ሂሳብዎ Br.1,200.00 ነው።',
      // A small amount, right where the amount goes.
      'You have received ETB. 50 from HANA GIRMA.',
      'Dear customer, ETB. 1,500 has been transferred to HANA.',
    ]) {
      expect(SmsService.looksLikeTransactionMessage(body), isTrue,
          reason: body);
    }
    for (final body in [
      'Pay with telebirr. 24 hours a day, transfer to any account.',
      'Your payment is due 27.10.2026, account fees apply.',
      // The period ends the sentence, and the next one begins with a number.
      'Make any payment with Lakeside Birr. 5% cashback until 30 October!',
      'Transfer money to any account with Lakeside Birr. 24/7 service.',
      'Deposit to your account and win up to one million ETB. 10 winners a day.',
      'Pay your bills in Birr. 3 easy steps: open the app and choose payment.',
      'Send money home in ETB. 0 fees on every transfer to your account.',
      'Payment made easy with Birr. 2026 is your year. Open an account today.',
    ]) {
      expect(SmsService.looksLikeTransactionMessage(body), isFalse,
          reason: body);
      expect(
        SmsService.looksLikeUnreadPayment(body, bankHasBuiltInPatterns: true),
        isFalse,
        reason: body,
      );
    }
  });
}
