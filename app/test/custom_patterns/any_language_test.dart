import 'package:flutter_test/flutter_test.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_hint_cues.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

const _amharicDebit = 'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 1,250.00 ለአበበ ከበደ '
    'ተልኳል። ቀሪ ሂሳብዎ ብር 8,420.15 ነው። ማጣቀሻ FT25301XK9';

const _amharicCredit = 'ውድ ደንበኛ ሂሳብዎ 1000****5678 ከሰላም ካፌ ብር 300.00 ገቢ '
    'ተደርጓል። ቀሪ ሂሳብዎ ብር 9,670.15 ነው። ማጣቀሻ FT25300AB12';

const _oromo = 'Maamila kabajamoo, herrega keessan 1000****5678 irraa '
    'ETB 1,250.00 gara ABEBE KEBEDE ergameera. Haftee herregaa ETB 8,420.15.';

/// Amharic glues "of" (የ), "on" (በ) and "to" (ለ) to the number after it.
const _amharicBundle = 'ውድ ደንበኛ፣ የ2,000.00 ብር ጥቅል ለ251700112233 በ17/1/26 '
    'በ8:48 PM ላይ ገዝተዋል። የገንዘብ ዝውውር መለያ ቁጥር UAH0DO5B0M ነው። '
    'የአገልግሎት ክፍያ 0.00 ብር ነው። አሁን ያለዎት ቀሪ ሒሳብ 400.00 ብር ነው።';

const _amharicBundleNext = 'ውድ ደንበኛ፣ የ675.00 ብር ጥቅል ለ251700445566 '
    'በ18/1/26 በ9:05 AM ላይ ገዝተዋል። የገንዘብ ዝውውር መለያ ቁጥር UAJ1XY2Z3Q ነው። '
    'የአገልግሎት ክፍያ 0.00 ብር ነው። አሁን ያለዎት ቀሪ ሒሳብ 1,325.00 ብር ነው።';

int _indexOf(List<SmsToken> tokens, String text) =>
    tokens.indexWhere((token) => token.text == text);

void main() {
  test('words in any script are words, and Ethiopic punctuation comes off', () {
    final tokens = SmsTokenizer.tokenize('ለአበበ ከበደ ተልኳል። ቀሪ፣ ሂሳብዎ');
    final texts = [
      for (final token in tokens)
        if (!token.isSpace) token.text,
    ];
    expect(texts, ['ለአበበ', 'ከበደ', 'ተልኳል', '።', 'ቀሪ', '፣', 'ሂሳብዎ']);
    expect(SmsTokenizer.hasAlnum('ለአበበ'), isTrue);
    expect(SmsTokenizer.hasAlnum('።'), isFalse);
  });

  test('takes a non-Latin word off a number glued to it', () {
    final texts = [
      for (final token in SmsTokenizer.tokenize(
        'የ2,000.00 ብር ለ251700112233 በ17/1/26 በ8:48 PM 100,000ብር፣ 2ተኛ '
        'UAH0DO5B0M FT25301XK9 ETB1,250.00',
      ))
        if (!token.isSpace) token.text,
    ];
    expect(texts, [
      'የ', '2,000.00', 'ብር', 'ለ', '251700112233', 'በ', '17/1/26', //
      'በ', '8:48', 'PM', '100,000', 'ብር', '፣', '2', 'ተኛ',
      // Latin letters and digits stay together: they're references.
      'UAH0DO5B0M', 'FT25301XK9', 'ETB', '1,250.00',
    ]);
  });

  test('reads an amount glued to the Amharic word before it', () {
    final tokens = SmsTokenizer.tokenize(_amharicBundle);
    int at(String text) => _indexOf(tokens, text);
    SmsTokenRange word(String text) => SmsTokenRange(at(text), at(text));
    final result = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        SmsTemplateField.amount: word('2,000.00'),
        SmsTemplateField.reference: word('UAH0DO5B0M'),
        SmsTemplateField.fee: word('0.00'),
        SmsTemplateField.balance: word('400.00'),
      },
      isCredit: false,
      variableTokens: SmsTemplateAligner.variableTokenIndices(tokens, [
        _amharicBundleNext,
      ]),
    );
    final match =
        SmsTemplateBuilder.compile(result.regex).firstMatch(_amharicBundleNext);
    expect(match, isNotNull);
    expect(match!.namedGroup('amount'), '675.00');
    expect(match.namedGroup('reference'), 'UAJ1XY2Z3Q');
    expect(match.namedGroup('serviceCharge'), '0.00');
    expect(match.namedGroup('balance'), '1,325.00');
  });

  test('spots payment messages by their shape, in any language', () {
    expect(SmsService.looksLikeTransactionMessage(_amharicDebit), isTrue);
    expect(SmsService.looksLikeTransactionMessage(_amharicCredit), isTrue);
    expect(SmsService.looksLikeTransactionMessage(_oromo), isTrue);
    // One amount with a hidden account number is enough.
    expect(
      SmsService.looksLikeTransactionMessage(
        'ሂሳብዎ 1000****5678 ብር 500.00 ገቢ ተደርጓል',
      ),
      isTrue,
    );

    // Codes and promotions aren't.
    expect(
      SmsService.looksLikeTransactionMessage(
        'የማረጋገጫ ኮድዎ 482913 ነው። ለማንም አያጋሩ።',
      ),
      isFalse,
    );
    expect(
      SmsService.looksLikeTransactionMessage(
        'እንኳን ደስ አለዎት! 100 ብር የአየር ሰዓት ስጦታ አግኝተዋል። *847# ይደውሉ',
      ),
      isFalse,
    );
    // A date isn't an amount.
    expect(
      SmsService.looksLikeTransactionMessage('ስብሰባው 27.10.2026 ይካሄዳል'),
      isFalse,
    );
    // Round amounts alone are promotions, not payments.
    expect(
      SmsService.looksLikeTransactionMessage(
        'ከ100 ብር ጀምሮ በካርድዎ ይገበያዩ፣ እስከ 10,000 ብር የሚደርስ ሽልማት ያግኙ!',
      ),
      isFalse,
    );
    // An amount that ends the sentence still counts.
    expect(
      SmsService.looksLikeTransactionMessage(
        'Congratulations! You have got ETB 15.00 bonus. Your current bonus '
        'account balance is ETB 15.00.',
      ),
      isTrue,
    );
  });

  test('payment words count where a word starts, and need an amount', () {
    expect(
      SmsService.looksLikeTransactionMessage(
        'Dear Customer, your account 1000****5678 has been debited with '
        'ETB 1,250.00.',
      ),
      isTrue,
    );
    // "sent" in "consent", "br" in "telebirr", "ac" in "back".
    expect(
      SmsService.looksLikeTransactionMessage(
        'Your name on account 1000****1 was changed. If this was done '
        'without your consent, call us back.',
      ),
      isFalse,
    );
    expect(
      SmsService.looksLikeTransactionMessage(
        'Dear customer, You have received Monthly voice 150 Min from '
        'telebirr to be expired after 30 days.',
      ),
      isFalse,
    );
    // Failures have the words but no amount.
    expect(
      SmsService.looksLikeTransactionMessage(
        'Sorry, You have insufficient balance for the requested transaction. '
        'Please deposit additional amount and try again.',
      ),
      isFalse,
    );
    // A whole amount with "Br" after it counts; "5 branches" isn't one.
    expect(
      SmsService.looksLikeTransactionMessage(
        'You have received 500 Br from ABEBE',
      ),
      isTrue,
    );
    expect(
      SmsService.looksLikeTransactionMessage(
        'Payment services are open at 5 branches near you.',
      ),
      isFalse,
    );
  });

  test('a plain number right after a payment word is an amount', () {
    // No "ETB" or "Birr" anywhere.
    const payments = [
      'Your account has been credited with 5000, Ref FT123',
      'You have received 5000 from ABEBE to your account 1000123456.',
      'You have received 5,000 from ABEBE',
      'Transfer successful. Amount: 5000. Ref: FT123',
      'Your payment of 2500 to Ethio Telecom was successful. Ref 123',
      'Your account was debited by the sum of 12,500 on 27/10/2026.',
      'You have withdrawn 2000 from ATM.Your balance is 300',
    ];
    for (final body in payments) {
      expect(SmsService.looksLikeTransactionMessage(body), isTrue,
          reason: body);
      // A bank Totals already reads reports it too: it says it's a payment.
      expect(
        SmsService.looksLikeUnreadPayment(body, bankHasBuiltInPatterns: true),
        isTrue,
        reason: body,
      );
    }

    const others = [
      // A count of something else.
      'Dear customer, You have received 150 Min from telebirr in your account.',
      'You have sent 2 messages to your account manager.',
      'You have received 3 new offers on your account.',
      'You have received 2GB from telebirr, valid for 30 days.',
      // A code, a request number, a time, a date and a phone number.
      'Your OTP for the card payment is 123456. Do not share it.',
      'Your request 4521 has been received. Ref: ABC12',
      'Your card payment was sent 12:30 today.',
      'Your statement was sent 12/10/2026 to your account email.',
      'Money request sent 0911234567, reply 1 to accept the payment.',
    ];
    for (final body in others) {
      expect(SmsService.looksLikeTransactionMessage(body), isFalse,
          reason: body);
    }
  });

  test(
      'a bank with built-in patterns only reports unread messages that say '
      "they're payments", () {
    bool reported(String body, {required bool builtIn}) =>
        SmsService.looksLikeUnreadPayment(body, bankHasBuiltInPatterns: builtIn);

    // No payment word: an amount and an account number aren't enough.
    const noPaymentWord = [
      'Your account 1000****5678 balance is ETB 5,000.00',
      'Today: USD buying 57.50 selling 58.65. Visit us.',
      'Your loan installment of 1,250.00 is due. Outstanding 9,000.00.',
    ];
    for (final body in noPaymentWord) {
      expect(reported(body, builtIn: true), isFalse, reason: body);
      // Still a kind to look at when teaching a bank.
      expect(SmsService.looksLikeTransactionMessage(body), isTrue,
          reason: body);
    }
    expect(
      reported(
        'Dear Customer, your account 1000****5678 has been debited with ETB '
        '1,250.00 in a way no pattern knows.',
        builtIn: true,
      ),
      isTrue,
    );

    // A bank read only by what the user taught may write in any language.
    expect(reported(_amharicDebit, builtIn: true), isFalse);
    expect(reported(_amharicDebit, builtIn: false), isTrue);
    expect(reported(noPaymentWord.first, builtIn: false), isTrue);
    // Never for codes and greetings.
    expect(
      reported('የማረጋገጫ ኮድዎ 482913 ነው። ለማንም አያጋሩ።', builtIn: false),
      isFalse,
    );
  });

  test('learns where a bank puts each part from the messages taught before',
      () {
    final tokens = SmsTokenizer.tokenize(_amharicDebit);
    final taught = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        for (final entry in {
          SmsTemplateField.account: '1000****5678',
          SmsTemplateField.amount: '1,250.00',
          SmsTemplateField.balance: '8,420.15',
          SmsTemplateField.reference: 'FT25301XK9',
        }.entries)
          entry.key: SmsTokenRange(
            _indexOf(tokens, entry.value),
            _indexOf(tokens, entry.value),
          ),
      },
      isCredit: false,
    );
    final cues = SmsHintCues.learn([
      TaughtExample(body: _amharicDebit, regex: taught.regex, isCredit: false),
    ]);
    expect(cues.isEmpty, isFalse);

    // A money-in message, worded differently: the amount and the balance
    // both come after "ብር", but the two words before tell them apart.
    final next = SmsTokenizer.tokenize(_amharicCredit);
    final amount = _indexOf(next, '300.00');
    final balance = _indexOf(next, '9,670.15');
    expect(cues.score(SmsTemplateField.balance, next, balance), 2);
    expect(cues.score(SmsTemplateField.balance, next, amount), 0);
    expect(
        cues.score(
            SmsTemplateField.reference, next, _indexOf(next, 'FT25300AB12')),
        2);

    expect(SmsHintCues.none.isEmpty, isTrue);
    expect(SmsHintCues.none.score(SmsTemplateField.amount, next, amount), 0);
  });

  test('learns each part from its own spot when two parts read the same', () {
    // Everything in the account went out, so the amount and the balance are
    // both 500.00.
    const body = 'Dear Customer, your account 1000****5678 has been debited '
        'with ETB 500.00 on 27/10/2026. Your available balance is ETB 500.00. '
        'Ref FT25301XK9';
    final tokens = SmsTokenizer.tokenize(body);
    final first = _indexOf(tokens, '500.00');
    final second =
        tokens.indexWhere((token) => token.text == '500.00', first + 1);
    final taught = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        SmsTemplateField.amount: SmsTokenRange(first, first),
        SmsTemplateField.balance: SmsTokenRange(second, second),
      },
      isCredit: false,
    );

    // The bank's other kind of message.
    final next = SmsTokenizer.tokenize(
      'Dear Customer, your account 1000****5678 has been credited with '
      'ETB 1,200.00 from ABEBE KEBEDE. Your available balance is '
      'ETB 9,670.15.',
    );
    final amount = _indexOf(next, '1,200.00');
    final balance = _indexOf(next, '9,670.15');

    void expectLearned(String regex) {
      final cues = SmsHintCues.learn([
        TaughtExample(body: body, regex: regex, isCredit: false),
      ]);
      expect(cues.score(SmsTemplateField.amount, next, amount), 2);
      expect(cues.score(SmsTemplateField.amount, next, balance), 0);
      expect(cues.score(SmsTemplateField.balance, next, balance), 2);
      expect(cues.score(SmsTemplateField.balance, next, amount), 0);
    }

    expectLearned(taught.regex);
    // A pattern whose parts aren't one after another: the balance sits
    // inside a part that may be missing.
    expectLearned(
      r'debited with ETB\s*(?<amount>[\d,]+\.\d\d)'
      r'(?:.*?balance is ETB\s*(?<balance>[\d,]+\.\d\d))?',
    );
  });

  test('learns a part from its own spot when its number comes earlier too', () {
    // The amount is written twice, and the user picked the second one.
    const body = 'Transfer of ETB 750.00 requested. Your account 1000****5678 '
        'has been debited with ETB 750.00 on 27/10/2026. Your available '
        'balance is ETB 4,250.00.';
    final tokens = SmsTokenizer.tokenize(body);
    final picked = tokens.indexWhere(
      (token) => token.text == '750.00',
      _indexOf(tokens, '750.00') + 1,
    );
    final balance = _indexOf(tokens, '4,250.00');
    final taught = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        SmsTemplateField.amount: SmsTokenRange(picked, picked),
        SmsTemplateField.balance: SmsTokenRange(balance, balance),
      },
      isCredit: false,
    );
    final cues = SmsHintCues.learn([
      TaughtExample(body: body, regex: taught.regex, isCredit: false),
    ]);

    final next = SmsTokenizer.tokenize(
      'Dear Customer, your account 1000****5678 has been credited with '
      'ETB 1,200.00 from ABEBE KEBEDE.',
    );
    // "with ETB" came before the amount, not "of ETB".
    expect(
      cues.score(SmsTemplateField.amount, next, _indexOf(next, '1,200.00')),
      2,
    );
  });

  test('a template taught from an Amharic message reads the next one', () {
    final tokens = SmsTokenizer.tokenize(_amharicDebit);
    int at(String text) => _indexOf(tokens, text);
    final sibling = _amharicDebit
        .replaceAll('1,250.00', '75.50')
        .replaceAll('ለአበበ ከበደ', 'ለቶሞካ ቡና')
        .replaceAll('8,420.15', '8,344.65')
        .replaceAll('FT25301XK9', 'FT25302ZZ7');
    final result = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        SmsTemplateField.amount: SmsTokenRange(at('1,250.00'), at('1,250.00')),
        SmsTemplateField.counterparty: SmsTokenRange(at('ለአበበ'), at('ከበደ')),
        SmsTemplateField.balance: SmsTokenRange(at('8,420.15'), at('8,420.15')),
      },
      isCredit: false,
      variableTokens: SmsTemplateAligner.variableTokenIndices(tokens, [
        _amharicDebit
            .replaceAll('1,250.00', '300.00')
            .replaceAll('ለአበበ ከበደ', 'ለሰላም ካፌ'),
      ]),
    );
    final match = SmsTemplateBuilder.compile(result.regex).firstMatch(sibling);
    expect(match, isNotNull);
    expect(match!.namedGroup('amount'), '75.50');
    expect(match.namedGroup('receiver'), 'ለቶሞካ ቡና');
    expect(match.namedGroup('balance'), '8,344.65');
  });

  test('keeps Amharic money-out and money-in messages apart', () {
    final bodies = [
      _amharicDebit,
      _amharicCredit,
      _amharicDebit.replaceAll('ለአበበ ከበደ', 'ለሰላም ካፌ'),
      _amharicCredit.replaceAll('ከሰላም ካፌ', 'ከመሮን ታደሰ'),
      _amharicDebit.replaceAll('ለአበበ ከበደ', 'ለቶሞካ ቡና'),
    ];
    // Without English words like "debited", only the wording tells them
    // apart: ተልኳል in every money-out message, ገቢ in every money-in one.
    expect(SmsMessageGrouper.group(bodies), [
      [0, 2, 4],
      [1, 3],
    ]);

    // A repeated name doesn't split a kind.
    final english = [
      for (final name in ['ABEBE', 'SELAM', 'ABEBE', 'TOMOCA'])
        'Your account was debited with ETB 10.00 to $name on 27/10/2026.',
    ];
    expect(SmsMessageGrouper.group(english), [
      [0, 1, 2, 3],
    ]);

    // Nor does sending only ever to the same two people.
    final twoPeople = [
      for (final name in [
        'ABEBE KEBEDE ALEMU', 'SELAM TESFAYE BEKELE', 'ABEBE KEBEDE ALEMU', //
        'SELAM TESFAYE BEKELE', 'ABEBE KEBEDE ALEMU',
      ])
        'You have transferred ETB 10.00 from your account 5107******011 to '
            '$name tele birr account on 27/10/2026.',
    ];
    expect(SmsMessageGrouper.group(twoPeople), [
      [0, 1, 2, 3, 4],
    ]);
  });

  test('reads the whole name when the next word changes in some messages', () {
    final tokens = SmsTokenizer.tokenize(_amharicDebit);
    int at(String text) => _indexOf(tokens, text);
    // A kind that mixes in a money-in message, so ተልኳል after the name
    // counts as a word that changes.
    final result = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: {
        SmsTemplateField.amount: SmsTokenRange(at('1,250.00'), at('1,250.00')),
        SmsTemplateField.counterparty: SmsTokenRange(at('ለአበበ'), at('ከበደ')),
        SmsTemplateField.balance: SmsTokenRange(at('8,420.15'), at('8,420.15')),
      },
      isCredit: false,
      variableTokens: SmsTemplateAligner.variableTokenIndices(tokens, [
        _amharicCredit,
        _amharicCredit.replaceAll('ከሰላም ካፌ', 'ከመሮን ታደሰ'),
        _amharicDebit.replaceAll('ለአበበ ከበደ', 'ለሰላም ካፌ'),
      ]),
    );
    expect(result.values[SmsTemplateField.counterparty], 'ለአበበ ከበደ');
    final next = SmsTemplateBuilder.compile(result.regex).firstMatch(
      _amharicDebit.replaceAll('ለአበበ ከበደ', 'ለቶሞካ ቡና'),
    );
    expect(next?.namedGroup('receiver'), 'ለቶሞካ ቡና');
  });
}
