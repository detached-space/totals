import 'package:flutter_test/flutter_test.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'bank_wordings.dart';

/// Teaches Totals every made-up bank in `bank_wordings.dart`, the way someone
/// who answers every question does it, and then checks what it reads: the
/// messages on the phone, and the ones the bank sends afterwards.
///
/// It has to read at least as many as the code before these rules did, which
/// got 797 of the messages on the phones and 3,425 of the later ones wrong,
/// and with [trickyWordings] another 1,217 and 5,822: see [_Before]. To see
/// that again, run this file on commit 2802364's `sms_template_builder.dart`,
/// `sms_message_grouper.dart` and `sms_service.dart`, with `variableTokens:
/// SmsTemplateAligner.variableTokenIndices(tokens, others)` in [_teach].
void main() {
  for (final (count, phones, before, tricky) in const [
    (
      3,
      12,
      _Before(read: 1063, later: 9918),
      _Before(read: 504 - 130, later: 5396 - 2365),
    ),
    (
      6,
      10,
      _Before(read: 1766, later: 10413),
      _Before(read: 840 - 183, later: 5228 - 1466),
    ),
    (
      12,
      8,
      _Before(read: 2844, later: 9145),
      _Before(read: 1344 - 299, later: 4437 - 1151),
    ),
    (
      30,
      6,
      _Before(read: 5329, later: 7066),
      _Before(read: 2520 - 605, later: 3360 - 840),
    ),
  ]) {
    test('$count messages on the phone: all read, and none of them wrong', () {
      for (final (wordings, before) in [
        (bankWordings, before),
        (trickyWordings, tricky),
      ]) {
        final now = _Tally();
        final later = _Tally();
        for (final bank in wordings.values) {
          for (var seed = 1; seed <= phones; seed++) {
            final messages = madeUpInbox(bank, count + _later, seed);
            final phone = messages.take(count).toList();
            final rounds = _teachAll(phone);
            now.addAll(phone, rounds);
            later.addAll(messages.skip(count), rounds);
          }
        }
        // ignore: avoid_print
        print('RESULT ${wordings.length} banks, $count messages: $now; '
            'afterwards $later');

        expect(now.wrong + later.wrong, isEmpty);
        expect((now.names, later.names), (now.read, later.read));
        expect(now.read, now.messages);
        expect(now.read, greaterThanOrEqualTo(before.read));
        expect(later.read, greaterThanOrEqualTo(before.later));
      }
    });
  }

  test('30 of each: whoever skips the name or taps only the amount', () {
    for (final skipped in [
      {SmsTemplateField.counterparty},
      SmsTemplateField.values.toSet()..remove(SmsTemplateField.amount),
    ]) {
      final tally = _Tally();
      for (final bank in allWordings.values) {
        final phone = madeUpMix(bank, 30, 7);
        tally.addAll(phone, _teachAll(phone, skipped: skipped),
            skipped: skipped);
      }
      // ignore: avoid_print
      print('RESULT without ${skipped.length} answers: $tally');
      expect(tally.wrong, isEmpty);
      expect(tally.read, tally.messages);
    }
  });

  test('taught from one type, no message of another type is read wrong', () {
    // The bank's other types come in after teaching: there was nothing on the
    // phone to compare with.
    for (final (count, before) in const [
      (1, 3576), (2, 4000), (3, 4131), (6, 4166), //
    ]) {
      for (final skipped in [
        const <SmsTemplateField>{},
        {SmsTemplateField.counterparty},
      ]) {
        final same = _Tally();
        final others = _Tally();
        for (final bank in allWordings.values) {
          List<MadeUpMessage> only(int type, int count, int seed) =>
              madeUpInbox(
                  BankWording(bank.account, [bank.types[type]]), count, seed);
          for (var type = 0; type < bank.types.length; type++) {
            for (var seed = 1; seed <= 3; seed++) {
              final rounds =
                  _teachAll(only(type, count, seed), skipped: skipped);
              same.addAll(only(type, 10, seed + 100), rounds, skipped: skipped);
              for (var other = 0; other < bank.types.length; other++) {
                if (other == type) continue;
                others.addAll(only(other, 6, seed + 200 + other), rounds,
                    skipped: skipped);
              }
            }
          }
        }
        // ignore: avoid_print
        print('RESULT $count of one type, ${skipped.length} skipped: $same; '
            'other types $others');
        expect(same.wrong + others.wrong, isEmpty);
        // As many of its own type as before these rules, at least.
        if (skipped.isEmpty) {
          expect(same.read, greaterThanOrEqualTo(before));
        }
      }
    }
  });

  test('30 received, 30 sent and 30 paid in Amharic, in one type', () {
    for (final name in [
      'Amharic wallet, three verbs',
      'Amharic wallet, name not tapped',
    ]) {
      final phone = madeUpMix(bankWordings[name]!, 30, 1);
      final bodies = [for (final message in phone) message.body];
      expect(SmsMessageGrouper.group(bodies), hasLength(1));
      final rounds = _teachAll(phone);
      final tally = _Tally()..addAll(phone, rounds);
      expect(tally.wrong, isEmpty);
      expect(tally.read, 90);
      expect(rounds.length, 3, reason: 'one round for each verb');
    }
  });
}

/// How many messages were read before these rules. With [bankWordings] the
/// wrong ones count too; with [trickyWordings] that would be no measure: there
/// a message was read because nobody looked at the word that decides.
class _Before {
  const _Before({required this.read, required this.later});

  final int read;
  final int later;
}

/// How many messages come in after teaching, on each phone.
const int _later = 40;

class _Round {
  _Round(this.regex, this.isCredit);

  final RegExp regex;
  final bool isCredit;

  PatternMatchPreview? read(MadeUpMessage message) =>
      CustomPatternService.preview(
          regex, InboxSms(address: 'BANK', body: message.body));
}

/// Goes through the types the way the bank's page leads: always the first
/// type with a message nothing reads yet, taught from the newest of those.
List<_Round> _teachAll(
  List<MadeUpMessage> phone, {
  Set<SmsTemplateField> skipped = const {},
}) {
  final types = [
    for (final group in SmsMessageGrouper.group([
      for (final message in phone) message.body,
    ]))
      if (SmsService.looksLikeTransactionMessage(phone[group.first].body))
        [for (final index in group) phone[index]],
  ];
  final rounds = <_Round>[];
  final stuck = <MadeUpMessage>{};
  final read = <MadeUpMessage>{};
  for (final type in types) {
    for (final message in type) {
      if (stuck.contains(message) || read.contains(message)) continue;
      final round = _teach(message, type, skipped);
      if (round == null) {
        stuck.add(message);
        continue;
      }
      rounds.add(round);
      read.addAll(phone.where((other) => round.read(other) != null));
    }
  }
  return rounds;
}

/// A round from [message], every part of it tapped except the [skipped].
/// Null when it can't be done: the amount can't be tapped, or the answers
/// make no pattern.
_Round? _teach(
  MadeUpMessage message,
  List<MadeUpMessage> type,
  Set<SmsTemplateField> skipped,
) {
  final tokens = SmsTokenizer.tokenize(message.body);
  final fields = <SmsTemplateField, SmsTokenRange>{};
  for (final MapEntry(key: field, value: part) in message.parts.entries) {
    if (skipped.contains(field)) continue;
    final words = [
      for (var i = 0; i < tokens.length; i++)
        if (!tokens[i].isSpace &&
            tokens[i].start < part.end &&
            tokens[i].end > part.start)
          i,
    ];
    final range = SmsTokenRange(words.first, words.last);
    // The screen takes a number only when it's a word of its own.
    if (field.isNumeric &&
        !_plainNumber.hasMatch(SmsTemplateBuilder.rangeText(tokens, range))) {
      if (field == SmsTemplateField.amount) return null;
      continue;
    }
    fields[field] = range;
  }
  try {
    final result = SmsTemplateBuilder.build(
      tokens: tokens,
      fields: fields,
      isCredit: message.isCredit,
      others: [
        for (final other in type)
          if (!identical(other, message)) other.body,
      ],
    );
    return _Round(SmsTemplateBuilder.compile(result.regex), message.isCredit);
  } on SmsTemplateException {
    return null;
  }
}

final RegExp _plainNumber = RegExp(r'^\d[\d,]*(?:\.\d+)?$');

/// What came out, against the right answers.
class _Tally {
  int messages = 0;
  int read = 0;
  int names = 0;

  /// Every message that was read with the wrong direction or a wrong number
  /// in it, and what was wrong.
  final List<String> wrong = [];

  void addAll(
    Iterable<MadeUpMessage> phone,
    List<_Round> rounds, {
    Set<SmsTemplateField> skipped = const {},
  }) {
    for (final message in phone) {
      messages++;
      for (final round in rounds) {
        final preview = round.read(message);
        if (preview == null) continue;
        read++;
        _check(message, round, preview, skipped);
        break;
      }
    }
  }

  void _check(
    MadeUpMessage message,
    _Round round,
    PatternMatchPreview got,
    Set<SmsTemplateField> skipped,
  ) {
    String? answer(SmsTemplateField field) =>
        skipped.contains(field) ? null : message.valueOf(field);
    double? number(String? text) =>
        text == null ? null : double.parse(text.replaceAll(',', ''));

    final serviceFee = number(answer(SmsTemplateField.fee));
    final otherFee = number(answer(SmsTemplateField.otherFee));
    final fee = serviceFee == null && otherFee == null
        ? null
        : (serviceFee ?? 0) + (otherFee ?? 0);
    final mistakes = [
      if (round.isCredit != message.isCredit) 'direction',
      if (got.amount != number(answer(SmsTemplateField.amount)))
        'amount ${got.amount}',
      if (number(got.balance) != number(answer(SmsTemplateField.balance)))
        'balance ${got.balance}',
      if (got.fee != fee) 'fee ${got.fee}',
      if (got.vat != number(answer(SmsTemplateField.vat))) 'VAT ${got.vat}',
      if (got.account != answer(SmsTemplateField.account))
        'account ${got.account}',
      if (got.reference != answer(SmsTemplateField.reference))
        'number ${got.reference}',
    ];
    if (mistakes.isNotEmpty) {
      wrong.add('${mistakes.join(', ')}: ${message.body}');
    }
    if (got.counterparty == answer(SmsTemplateField.counterparty)) names++;
  }

  @override
  String toString() => 'read $read of $messages, ${wrong.length} wrong, '
      'the name right in $names';
}
