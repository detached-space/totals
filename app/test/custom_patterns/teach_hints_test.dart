import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_hints.dart';
import 'package:totals/utils/sms_answer_candidates.dart';
import 'package:totals/utils/sms_hint_cues.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'teach_questions.dart';

/// "Show me": what it points at, and that it never names a word that isn't in
/// the message.
class _Message {
  _Message(this.body, [List<String> others = const []])
      : tokens = SmsTokenizer.tokenize(body) {
    hints = TeachHints(
      body: body,
      tokens: tokens,
      candidates: SmsAnswerCandidates(tokens: tokens, others: others),
      hasOthers: others.isNotEmpty,
    );
  }

  final String body;
  final List<SmsToken> tokens;
  late final TeachHints hints;

  int indexOf(String word) => tokens.indexWhere((token) => token.text == word);

  /// What it says, and the words it points at.
  (String, String) said(TeachHint hint) {
    final sentence = hint.blanks.entries.fold(
      hint.sentence,
      (text, blank) => text.replaceAll('{${blank.key}}', '${blank.value}'),
    );
    final words = hint.words.toList()..sort();
    return (sentence, [for (final i in words) tokens[i].text].join(' '));
  }

  (String, String) direction() => said(hints.forDirection());

  (String, String) on(
    SmsTemplateField field, {
    bool isCredit = false,
    List<String> taken = const [],
  }) =>
      said(
        hints.forField(
          field,
          isCredit: isCredit,
          taken: {for (final word in taken) indexOf(word)},
        ),
      );
}

void main() {
  const amount = SmsTemplateField.amount;
  const balance = SmsTemplateField.balance;
  const account = SmsTemplateField.account;
  const name = SmsTemplateField.counterparty;
  const reference = SmsTemplateField.reference;
  const fee = SmsTemplateField.fee;

  test('money in or out: the word that says so, as the message has it', () {
    expect(
      _Message(example).direction(),
      ('It says “debited”, so money went out.', 'debited'),
    );
    expect(
      _Message('ABEBE has transferred ETB 5.00 to  your account.').direction(),
      ('It says “to your account”, so money came in.', 'to your account'),
    );
    // Also when a mark is glued to it.
    expect(
      _Message('ETB 500.00 Debited.Your balance is ETB 20.00').direction(),
      ('It says “Debited”, so money went out.', 'Debited.Your'),
    );
  });

  test('no word says it: how to tell', () {
    for (final body in [
      amharicType.first,
      'POS transaction ETB 500.00 at SELAM CAFE',
      'ETB 5.00 debited, then credited again.',
    ]) {
      expect(
        _Message(body).direction(),
        (
          'Did your account have more money after this, or less? More means '
              'money in. Less means money out.',
          '',
        ),
      );
    }
  });

  test('an English message: by the words before each part', () {
    final message = _Message(longType.first, longType.skip(1).toList());
    expect(message.on(account), (
      "It's probably the marked one.",
      '5107******011',
    ));
    expect(message.on(amount), (
      "It's usually the number next to “ETB”.",
      '1,300.00',
    ));
    expect(message.on(name, taken: ['5107******011']), (
      'Look right after “to”.',
      'SELAM TESFAYE BEKELE',
    ));
    expect(message.on(balance, taken: ['1,300.00']), (
      'Look for the number near “balance”.',
      '86.91',
    ));
    expect(message.on(fee, taken: ['1,300.00', '86.91']), (
      'The marked ones are probably the fees.',
      '5 0.75',
    ));
    expect(message.on(reference), (
      "It's probably the code after “reference”.",
      '107LTWS2634800WQ',
    ));
  });

  test('an Amharic message: by shape and place, with no English word', () {
    final message = _Message(amharicType.first, amharicType.skip(1).toList());
    expect(message.on(account), (
      "It's probably the marked one.",
      '1000****5678',
    ));
    expect(message.on(amount), (
      "It's usually the number next to “ብር”.",
      '1,250.00',
    ));
    expect(message.on(name), (
      'These words change from one message to the next, so they are likely the '
          'name.',
      'ለአበበ ከበደ',
    ));
    // The last amount that isn't answered yet.
    expect(message.on(balance, taken: ['1,250.00']), (
      "It's probably the marked one. The balance usually comes last.",
      '8,420.15',
    ));
    expect(message.on(balance, taken: ['8,420.15']), (
      "It's probably the marked one. The balance usually comes last.",
      '1,250.00',
    ));
    expect(message.on(reference), (
      "It's probably the marked one.",
      'FT25301XK9',
    ));
    expect(message.on(fee, taken: ['1,250.00', '8,420.15']), (
      'Fees are small amounts the bank takes. If there are none, tap “There '
          'are no fees”.',
      '',
    ));
  });

  test('nothing to point at: it says so, and names the button', () {
    final message = _Message('Paid 500 to HANA');
    expect(message.on(account, taken: ['500']).$2, '');
    expect(
      message.on(account, taken: ['500']).$1,
      contains("“Mine isn't here”"),
    );
    expect(message.on(balance, taken: ['500']), (
      "If it isn't in the message, tap “There's no balance”.",
      '',
    ));
    expect(message.on(reference, taken: ['500']), (
      "If it isn't in the message, tap “There's no number”.",
      '',
    ));
    expect(_Message('ተልኳል 500').on(name), (
      'Look for the person or shop, not your own name.',
      '',
    ));
  });

  test('the balance is never a hotline, also with little to compare', () {
    final message = _Message(
      'ገንዘብ 500.00 ተልኳል። ቀሪ 900.00 ነው። 6333 ይደውሉ',
    );
    expect(message.on(balance, taken: ['500.00']).$2, '900.00');
  });

  test('what was taught before comes first, in any language', () {
    final taught = SmsTokenizer.tokenize(
      'ከሂሳብዎ ወጪ ብር 40.00 ቀሪ ብር 900.00',
    );
    SmsTokenRange at(String text) {
      final index = taught.indexWhere((token) => token.text == text);
      return SmsTokenRange(index, index);
    }

    final result = SmsTemplateBuilder.build(
      tokens: taught,
      fields: {amount: at('40.00'), balance: at('900.00')},
      isCredit: false,
    );
    // Here the balance comes first.
    final message = _Message('ሂሳብዎ ቀሪ ብር 860.00 ነው። ወጪ ብር 55.00');
    message.hints.cues = SmsHintCues.learn([
      TaughtExample(
        body: taught.map((token) => token.text).join(),
        regex: result.regex,
        isCredit: false,
      ),
    ]);
    expect(message.on(amount), (
      'It came right after “ብር” in the messages you taught before.',
      '55.00',
    ));
    expect(message.on(balance), (
      'It came right after “ብር” in the messages you taught before.',
      '860.00',
    ));
  });

  group('which charge is VAT', () {
    SmsTemplateField? named(String body, String number) {
      final message = _Message(body);
      return message.hints.feeNamedBefore(message.indexOf(number));
    }

    test('only the number right after the word', () {
      const body = 'The service charge is ETB 5, VAT (15%) ETB 0.75 and DRRF '
          '(5%) ETB 0.25. Your balance is ETB 86.91.';
      expect(named(body, '5'), fee);
      expect(named(body, '0.75'), SmsTemplateField.vat);
      expect(named(body, '0.25'), isNull);
      expect(named(body, '86.91'), isNull);
    });

    test('not when it is part of the fee', () {
      const body =
          'Commission including VAT ETB 5.75 and a total of ETB 100.00';
      expect(named(body, '5.75'), fee);
      expect(named(body, '100.00'), isNull);
    });
  });
}
