import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

const _cbeExample =
    'Dear Eyosias, You have transfered ETB 1,250.00 to Abebe Kebede on '
    '27/10/2026 at 10:30:15 from your account 1*********5678. Your account '
    'has been debited with a S.charge of ETB 0.00 and 15% VAT of ETB 0.00, '
    'with a total of ETB 1,250.00. Your Current Balance is ETB 8,420.15. '
    'Thank you for Banking with CBE! '
    'https://apps.cbe.com.et:100/?id=FT25301XK9Q5678';

const _cbeSibling =
    'Dear Eyosias, You have transfered ETB 300.00 to Selam Cafe Plc on '
    '26/10/2026 at 09:01:02 from your account 1*********5678. Your account '
    'has been debited with a S.charge of ETB 0.00 and 15% VAT of ETB 0.00, '
    'with a total of ETB 300.00. Your Current Balance is ETB 9,670.15. '
    'Thank you for Banking with CBE! Stay safe. '
    'https://apps.cbe.com.et:100/?id=FT25300AB1C5678';

const _telebirrExample = 'Dear EYOSIAS\n'
    'You have received ETB 500.00 from ABEBE KEBEDE(2519****1234) on '
    '27/10/2026 10:30:15. Your transaction number is CJR4ABC123. Your current '
    'balance is ETB 1,090.82.\nThank you for using telebirr';

const _telebirrSibling = 'Dear EYOSIAS\n'
    'You have received ETB 75.50 from SELAM TESFAYE ALEMU(2519****9876) on '
    '26/10/2026 08:01:09. Your transaction number is CJQ9XYZ789. Your current '
    'balance is ETB 590.82.\nThank you for using telebirr';

const _dashenExample =
    'Dear Customer, You have received ETB 51,450.00 from\n'
    'telebirr account number 251943685872 Ref No:2603092000308528 on '
    "09/03/2026\nat 08:23:58 AM to your bank account '5107******011'. Your "
    'account balance\nis ETB 51,509.06.';

const _dashenSibling =
    'Dear Customer, You have received ETB 2,000.00 from\n'
    'telebirr account number 251911223344 Ref No:2603101000412233 on '
    "10/03/2026\nat 06:05:10 PM to your bank account '5107******011'. Your "
    'account balance\nis ETB 53,509.06.';

const _cbeFeesExample =
    'Dear Eyosias, You have transferred ETB 1,250.00 to Abebe Kebede on '
    '27/10/2026 at 10:30:15 from your account 1*********5678. Your account '
    'has been debited with a S.charge of ETB 10.00 and VAT(15%) of ETB 1.50 '
    'and Disaster Recovery (5%) of ETB 0.50 with a total of ETB 1,262.00. '
    'Your Current Balance is ETB 8,408.15.';

const _cbeFeesSibling =
    'Dear Eyosias, You have transferred ETB 300.00 to Selam Cafe Plc on '
    '26/10/2026 at 09:01:02 from your account 1*********5678. Your account '
    'has been debited with a S.charge of ETB 5.00 and VAT(15%) of ETB 0.75 '
    'and Disaster Recovery (5%) of ETB 0.25 with a total of ETB 306.00. '
    'Your Current Balance is ETB 9,670.15.';

int _indexOf(List<SmsToken> tokens, String text, {int occurrence = 1}) {
  var seen = 0;
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i].text == text) {
      seen++;
      if (seen == occurrence) return i;
    }
  }
  throw StateError('Token "$text" not found');
}

SmsTokenRange _single(List<SmsToken> tokens, String text) {
  final index = _indexOf(tokens, text);
  return SmsTokenRange(index, index);
}

SmsTokenRange _span(List<SmsToken> tokens, String from, String to) {
  return SmsTokenRange(_indexOf(tokens, from), _indexOf(tokens, to));
}

List<String> _words(String body) => SmsTokenizer.tokenize(body)
    .where((token) => !token.isSpace)
    .map((token) => token.text)
    .toList();

void main() {
  group('SmsTokenizer', () {
    test('peels punctuation, glued currencies, labels and brackets', () {
      expect(
        _words(
          "Paid ETB1,250.00. Ref No:2603 to ABEBE(2519****1234) "
          "'5107******011'.",
        ),
        [
          'Paid',
          'ETB',
          '1,250.00',
          '.',
          'Ref',
          'No',
          ':',
          '2603',
          'to',
          'ABEBE',
          '(',
          '2519****1234',
          ')',
          "'",
          '5107******011',
          "'",
          '.',
        ],
      );
    });

    test('keeps links whole but drops a trailing period', () {
      expect(
        _words('See https://x.et/receipt/CFS07I3GTC.'),
        ['See', 'https://x.et/receipt/CFS07I3GTC', '.'],
      );
    });

    test('rebuilds the original text exactly', () {
      for (final body in [_cbeExample, _telebirrExample, _dashenExample]) {
        expect(
          SmsTokenizer.tokenize(body).map((token) => token.text).join(),
          body,
        );
      }
    });
  });

  group('SmsTemplateBuilder', () {
    test('reads siblings with new names, amounts and footers', () {
      final tokens = SmsTokenizer.tokenize(_cbeExample.trim());
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '1,250.00'),
          SmsTemplateField.counterparty: _span(tokens, 'Abebe', 'Kebede'),
          SmsTemplateField.account: _single(tokens, '1*********5678'),
          SmsTemplateField.balance: _single(tokens, '8,420.15'),
        },
        isCredit: false,
        variableTokens: SmsTemplateAligner.variableTokenIndices(
          tokens,
          const [_cbeSibling],
        ),
      );

      expect(result.values[SmsTemplateField.counterparty], 'Abebe Kebede');
      expect(result.values[SmsTemplateField.amount], '1,250.00');

      final match =
          SmsTemplateBuilder.compile(result.regex).firstMatch(_cbeSibling);
      expect(match, isNotNull);
      expect(match!.namedGroup('amount'), '300.00');
      expect(match.namedGroup('receiver'), 'Selam Cafe Plc');
      expect(match.namedGroup('account'), '1*********5678');
      expect(match.namedGroup('balance'), '9,670.15');

      expect(result.skeleton, contains('ETB {amount} to {name}'));
      expect(result.skeleton, isNot(contains('Abebe')));
      expect(result.skeleton, isNot(contains('1,250.00')));
    });

    test('handles names glued to a phone number, and references', () {
      final tokens = SmsTokenizer.tokenize(_telebirrExample.trim());
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '500.00'),
          SmsTemplateField.counterparty: _span(tokens, 'ABEBE', 'KEBEDE'),
          SmsTemplateField.reference: _single(tokens, 'CJR4ABC123'),
          SmsTemplateField.balance: _single(tokens, '1,090.82'),
        },
        isCredit: true,
        variableTokens: SmsTemplateAligner.variableTokenIndices(
          tokens,
          const [_telebirrSibling],
        ),
      );

      final match = SmsTemplateBuilder.compile(result.regex)
          .firstMatch(_telebirrSibling);
      expect(match, isNotNull);
      expect(match!.namedGroup('sender'), 'SELAM TESFAYE ALEMU');
      expect(match.namedGroup('reference'), 'CJQ9XYZ789');
      expect(match.namedGroup('balance'), '590.82');
    });

    test('reads a reference after a label, a quoted account and AM/PM', () {
      final tokens = SmsTokenizer.tokenize(_dashenExample.trim());
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '51,450.00'),
          SmsTemplateField.reference: _single(tokens, '2603092000308528'),
          SmsTemplateField.account: _single(tokens, '5107******011'),
          SmsTemplateField.balance: _single(tokens, '51,509.06'),
        },
        isCredit: true,
        variableTokens: SmsTemplateAligner.variableTokenIndices(
          tokens,
          const [_dashenSibling],
        ),
      );

      final match =
          SmsTemplateBuilder.compile(result.regex).firstMatch(_dashenSibling);
      expect(match, isNotNull);
      expect(match!.namedGroup('amount'), '2,000.00');
      expect(match.namedGroup('reference'), '2603101000412233');
      expect(match.namedGroup('balance'), '53,509.06');
    });

    test('a name at the end of a message stops before a trailing date', () {
      const example = 'You received ETB 50.00 from ABEBE KEBEDE 27/10/2026';
      final tokens = SmsTokenizer.tokenize(example);
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '50.00'),
          SmsTemplateField.counterparty: _span(tokens, 'ABEBE', 'KEBEDE'),
        },
        isCredit: true,
      );

      final match = SmsTemplateBuilder.compile(result.regex)
          .firstMatch('You received ETB 9.00 from HANA 01/11/2026');
      expect(match?.namedGroup('sender'), 'HANA');
    });

    test('a word that changes after a number never takes its last digit', () {
      // Only some messages of the kind say who the money came from, so
      // "from ABEBE KEBEDE" is matched loosely, right after the amount.
      const example = 'Your account 1000****5678 is credited with ETB 2,000.00 '
          'from ABEBE KEBEDE on 22/10/2026 at 11:05:34 AM. Your current '
          'balance is ETB 8,420.15.';
      const siblings = [
        'Your account 1000****5678 is credited with ETB 300.00 on 21/10/2026 '
            'at 09:01:02 AM. Your current balance is ETB 6,420.15.',
        'Your account 1000****5678 is credited with ETB 52.10 on 20/10/2026 '
            'at 07:15:44 PM. Your current balance is ETB 6,120.15.',
        'Your account 1000****5678 is credited with ETB 9.00 from HANA on '
            '19/10/2026 at 10:00:00 AM. Your current balance is ETB 6,068.05.',
      ];
      final tokens = SmsTokenizer.tokenize(example);
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '2,000.00'),
          SmsTemplateField.balance: _single(tokens, '8,420.15'),
        },
        isCredit: true,
        variableTokens:
            SmsTemplateAligner.variableTokenIndices(tokens, siblings),
      );
      final regex = SmsTemplateBuilder.compile(result.regex);

      expect(
        regex.firstMatch(siblings.last)?.namedGroup('amount'),
        '9.00',
      );
      // Without a name, the pattern could only match by splitting the amount
      // ("104,575.7" and "1"). Better to leave the message unread.
      final match = regex.firstMatch(
        'Your account 1000****5678 is credited with ETB 104,575.71 on '
        '22/10/2026 at 11:05:34 AM. Your current balance is ETB 104,702.76.',
      );
      expect(match?.namedGroup('amount'), anyOf(isNull, '104,575.71'));
      expect(match?.namedGroup('balance'), anyOf(isNull, '104,702.76'));
    });

    test('a fee between two loose stretches still reads the right number', () {
      const example = 'Dear Customer your Account 1*********1234 has been '
          'debited with ETB2,000.00. Service charge of  ETB 10.00 and '
          'VAT(15%) of ETB1.50 with a total of ETB 2011.50. Your Current '
          'Balance is ETB 77.34.';
      final tokens = SmsTokenizer.tokenize(example);
      // Other messages of the kind word the VAT and the total differently,
      // so everything from "and" to the total changes.
      final from = _indexOf(tokens, 'and');
      final to = _indexOf(tokens, '2011.50');
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '2,000.00'),
          SmsTemplateField.fee: _single(tokens, '10.00'),
          SmsTemplateField.vat: _single(tokens, '1.50'),
          SmsTemplateField.balance: _single(tokens, '77.34'),
        },
        isCredit: false,
        variableTokens: {
          for (var i = from; i <= to; i++)
            if (!tokens[i].isSpace && tokens[i].text != '1.50') i,
        },
      );
      // Not the "15" of "VAT(15%)".
      expect(result.values[SmsTemplateField.vat], '1.50');
      final match = SmsTemplateBuilder.compile(result.regex).firstMatch(
        'Dear Customer your Account 1*********1234 has been debited with '
        'ETB 300.00. Service charge of ETB 5.00 and VAT(15%) of ETB0.75 with '
        'a total of ETB 305.75. Your Current Balance is ETB 1,000.00.',
      );
      expect(match?.namedGroup('vat'), '0.75');
      expect(match?.namedGroup('balance'), '1,000.00');
    });

    test("words that change don't swallow fees worded in other messages", () {
      const example = 'Dear Customer your Account 1*********1234 has been '
          'debited with ETB 500.00 for an account transfer. Your Current '
          'Balance is ETB 9,000.00.';
      const withFees = 'Dear Customer your Account 1*********1234 has been '
          'debited with ETB 2008.05 including Service charge ETB7.00 and '
          'VAT(15%) ETB1.05. Your Current Balance is ETB 518.04.';
      const alike = 'Dear Customer your Account 1*********1234 has been '
          'debited with ETB 300.00 for a bill payment. Your Current Balance '
          'is ETB 8,700.00.';
      final tokens = SmsTokenizer.tokenize(example);
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '500.00'),
          SmsTemplateField.account: _single(tokens, '1*********1234'),
          SmsTemplateField.balance: _single(tokens, '9,000.00'),
        },
        isCredit: false,
        variableTokens: SmsTemplateAligner.variableTokenIndices(
          tokens,
          const [withFees, alike],
        ),
      );
      final regex = SmsTemplateBuilder.compile(result.regex);
      expect(regex.firstMatch(alike)?.namedGroup('amount'), '300.00');
      // Left for its own pattern, with the fees, rather than read without.
      expect(regex.firstMatch(withFees), isNull);
    });

    test('reads messages that leave out a phrase that changes', () {
      const example = 'Dear Customer your Account ****1234 has been Credited '
          'with ETB  10.00 Ref: FT23345ABC5W from  Head Office desk ON 11 DEC '
          '2023 10:02 BY Inter- Bank Settlement. Your Current Balance is ETB '
          '60. Get loans now!';
      // No "from ..." here.
      const sibling = 'Dear Customer your Account ****1234 has been Credited '
          'with ETB  50.00 Ref: FT23343XYZ8 ON 09 DEC 2023 15:51 BY Temporary '
          'Deposit Customer Account. Your Current Balance is ETB 50. Get loans '
          'now!';
      final tokens = SmsTokenizer.tokenize(example);
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '10.00'),
          SmsTemplateField.account: _single(tokens, '****1234'),
          SmsTemplateField.reference: _single(tokens, 'FT23345ABC5W'),
          SmsTemplateField.balance: _single(tokens, '60'),
        },
        isCredit: true,
        variableTokens:
            SmsTemplateAligner.variableTokenIndices(tokens, const [sibling]),
      );
      final match = SmsTemplateBuilder.compile(result.regex).firstMatch(sibling);
      expect(match?.namedGroup('amount'), '50.00');
      expect(match?.namedGroup('reference'), 'FT23343XYZ8');
      expect(match?.namedGroup('balance'), '50');
    });

    test('a name after words that change, with a time glued to a sentence',
        () {
      // Other messages of the kind say "for package ... purchase made for"
      // or "for Service Fee from" where this one says "for goods purchased
      // from", and the time runs into the next sentence.
      const example = 'Dear Customer You have paid ETB 1,500.00 for goods '
          'purchased from 513055 - Ethiopian Electric Utility on 19/05/2026 '
          '10:46:52.The service fee is  ETB 2.00. Your transaction number is  '
          'DEJ660MMJC. Your current balance is ETB 294.75.';
      final tokens = SmsTokenizer.tokenize(example);
      final from = _indexOf(tokens, 'goods');
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '1,500.00'),
          SmsTemplateField.counterparty: _span(tokens, '513055', 'Utility'),
          SmsTemplateField.reference: _single(tokens, 'DEJ660MMJC'),
          SmsTemplateField.balance: _single(tokens, '294.75'),
        },
        isCredit: false,
        variableTokens: {
          from,
          _indexOf(tokens, 'purchased'),
          _indexOf(tokens, 'from'),
          _indexOf(tokens, 'The'),
        },
      );
      expect(
        result.values[SmsTemplateField.counterparty],
        '513055 - Ethiopian Electric Utility',
      );
    });

    test('a balance glued to the next sentence can be picked', () {
      const example = 'You have paid ETB 25.00 for package purchase. Your '
          'transaction number is DI22DZ4U3M. Your current balance is ETB '
          '350.62.To download your payment information please click this '
          'link.';
      final tokens = SmsTokenizer.tokenize(example);
      final words = _words(example);
      final at = words.indexOf('350.62');
      expect(
        words.sublist(at - 2, at + 4),
        ['is', 'ETB', '350.62', '.', 'To', 'download'],
      );
      // A decimal number or a version keeps its period.
      expect(_words('1.5GB v2.3'), ['1.5GB', 'v2.3']);

      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '25.00'),
          SmsTemplateField.reference: _single(tokens, 'DI22DZ4U3M'),
          SmsTemplateField.balance: _single(tokens, '350.62'),
        },
        isCredit: false,
      );
      final match = SmsTemplateBuilder.compile(result.regex).firstMatch(
        'You have paid ETB 9.00 for package purchase. Your transaction '
        'number is DJ01AB2C3D. Your current balance is ETB 1,341.62.To '
        'download your payment information please click this link.',
      );
      expect(match?.namedGroup('amount'), '9.00');
      expect(match?.namedGroup('reference'), 'DJ01AB2C3D');
      expect(match?.namedGroup('balance'), '1,341.62');
    });

    test('needs an amount, and numbers for amounts', () {
      final tokens = SmsTokenizer.tokenize('Paid ETB 20.00 to HANA');
      expect(
        () => SmsTemplateBuilder.build(
          tokens: tokens,
          fields: {SmsTemplateField.counterparty: _single(tokens, 'HANA')},
          isCredit: false,
        ),
        throwsA(isA<SmsTemplateException>()),
      );
      expect(
        () => SmsTemplateBuilder.build(
          tokens: tokens,
          fields: {SmsTemplateField.amount: _single(tokens, 'HANA')},
          isCredit: false,
        ),
        throwsA(isA<SmsTemplateException>()),
      );
    });

    test('names the part it could not follow', () {
      Object? failure(String body, Map<SmsTemplateField, SmsTokenRange> fields) {
        try {
          SmsTemplateBuilder.build(
            tokens: SmsTokenizer.tokenize(body),
            fields: fields,
            isCredit: false,
          );
          return null;
        } on SmsTemplateException catch (error) {
          return error.field;
        }
      }

      const body = 'Paid ETB 20.00 to HANA on SHIP on 27/10/2026';
      final tokens = SmsTokenizer.tokenize(body);
      final amount = _single(tokens, '20.00');
      // The name can't have the word in it that comes after it.
      expect(
        failure(body, {
          SmsTemplateField.amount: amount,
          SmsTemplateField.counterparty: _span(tokens, 'HANA', 'SHIP'),
        }),
        SmsTemplateField.counterparty,
      );
      expect(
        failure(body, {
          SmsTemplateField.amount: amount,
          SmsTemplateField.fee: _single(tokens, 'HANA'),
        }),
        SmsTemplateField.fee,
      );
      expect(failure(body, const {}), SmsTemplateField.amount);
      expect(failure(body, {SmsTemplateField.amount: amount}), isNull);
    });

    test('reads fees, VAT and other charges, and counts them as fees',
        () async {
      final tokens = SmsTokenizer.tokenize(_cbeFeesExample.trim());
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '1,250.00'),
          SmsTemplateField.counterparty: _span(tokens, 'Abebe', 'Kebede'),
          SmsTemplateField.fee: _single(tokens, '10.00'),
          SmsTemplateField.vat: _single(tokens, '1.50'),
          SmsTemplateField.otherFee: _single(tokens, '0.50'),
          SmsTemplateField.balance: _single(tokens, '8,408.15'),
        },
        isCredit: false,
        variableTokens: SmsTemplateAligner.variableTokenIndices(
          tokens,
          const [_cbeFeesSibling],
        ),
      );

      final match = SmsTemplateBuilder.compile(result.regex)
          .firstMatch(_cbeFeesSibling);
      expect(match, isNotNull);
      expect(match!.namedGroup('serviceCharge'), '5.00');
      expect(match.namedGroup('vat'), '0.75');
      expect(match.namedGroup('extraFee'), '0.25');

      final bank = Bank(
        id: 10001,
        name: 'Test Bank',
        shortName: 'Test',
        codes: const ['TESTBANK'],
        image: '',
      );
      final details = await PatternParser.extractTransactionDetails(
        _cbeFeesSibling,
        'TESTBANK',
        DateTime(2026, 10, 26, 9, 1, 2),
        [
          SmsPattern(
            bankId: bank.id,
            senderId: 'TESTBANK',
            regex: result.regex,
            type: 'DEBIT',
            refRequired: false,
            hasAccount: false,
          ),
        ],
        banks: [bank],
      );
      expect(details?['amount'], 300.0);
      expect(details?['serviceCharge'], 5.25);
      expect(details?['vat'], 0.75);
    });

    test('runs through PatternParser like a built-in pattern', () async {
      final tokens = SmsTokenizer.tokenize(_cbeExample.trim());
      final result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: {
          SmsTemplateField.amount: _single(tokens, '1,250.00'),
          SmsTemplateField.counterparty: _span(tokens, 'Abebe', 'Kebede'),
          SmsTemplateField.account: _single(tokens, '1*********5678'),
          SmsTemplateField.balance: _single(tokens, '8,420.15'),
        },
        isCredit: false,
        variableTokens: SmsTemplateAligner.variableTokenIndices(
          tokens,
          const [_cbeSibling],
        ),
      );

      final bank = Bank(
        id: 10001,
        name: 'Test Bank',
        shortName: 'Test',
        codes: const ['TESTBANK'],
        image: '',
        maskPattern: 4,
        uniformMasking: true,
      );
      final pattern = SmsPattern(
        bankId: bank.id,
        senderId: 'TESTBANK',
        regex: result.regex,
        type: 'DEBIT',
        description: 'Custom: ${result.skeleton}',
        refRequired: false,
        hasAccount: true,
      );

      final details = await PatternParser.extractTransactionDetails(
        _cbeSibling,
        'TESTBANK',
        DateTime(2026, 10, 26, 9, 1, 2),
        [pattern],
        banks: [bank],
      );

      expect(details, isNotNull);
      expect(details!['type'], 'DEBIT');
      expect(details['amount'], 300.0);
      expect(details['receiver'], 'Selam Cafe Plc');
      expect(details['accountNumber'], '5678');
      expect(details['currentBalance'], '9670.15');
      expect(details['reference'], isNotNull);
    });
  });

  group('SmsMessageGrouper', () {
    test('groups by kind, not by who the money went to', () {
      final groups = SmsMessageGrouper.group(const [
        'Your account 1000****5678 has been debited with ETB 1,250.00 to '
            'ABEBE KEBEDE on 27/10/2026. Balance: ETB 8,420.15',
        'Your account 1000****5678 has been credited with ETB 5,000.00 by '
            'SELAM TESFAYE on 26/10/2026. Balance: ETB 9,670.15',
        'Your account 1000****5678 has been debited with ETB 300.00 to '
            'SELAM CAFE PLC on 25/10/2026. Balance: ETB 4,670.15',
        'Your one-time code is 482913. Do not share it with anyone.',
        'Your account 1000****5678 has been credited with ETB 120.00 by '
            'HANA on 24/10/2026. Balance: ETB 4,970.15',
      ]);

      expect(groups, [
        [0, 2],
        [1, 4],
        [3],
      ]);
    });

    test('outlines hide numbers', () {
      expect(
        SmsMessageGrouper.outline(
          'Your account 1000****5678 has been debited with ETB 1,250.00',
        ),
        'Your account # has been debited with ETB #',
      );
    });
  });
}
