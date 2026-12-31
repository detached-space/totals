import 'dart:math' as math;

import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_answer_candidates.dart';
import 'package:totals/utils/sms_hint_cues.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// What "Show me" says, and the words of the message it points at.
class TeachHint {
  const TeachHint(
    this.sentence, {
    this.words = const <int>{},
    this.blanks = const <String, Object>{},
  });

  /// For `l10nFilled`, with [blanks].
  final String sentence;
  final Map<String, Object> blanks;

  /// Empty when there is nothing to point at.
  final Set<int> words;
}

/// Finds the likely answer to a question, for "Show me". It only points:
/// nothing is picked.
///
/// A word is only named when it is in the message. "Look near “balance”" is
/// no help to someone whose SMS is in Amharic.
class TeachHints {
  TeachHints({
    required this.body,
    required this.tokens,
    required this.candidates,
    required this.hasOthers,
  });

  /// The trimmed message, as [tokens] are of it.
  final String body;
  final List<SmsToken> tokens;
  final SmsAnswerCandidates candidates;

  /// Whether there are other messages to compare this one with.
  final bool hasOthers;

  /// Where the parts were in the messages already taught for this bank.
  SmsHintCues cues = SmsHintCues.none;

  /// Words that end a name: "to ABEBE KEBEDE on 27/10" stops at "on".
  static const Set<String> _nameStops = <String>{
    'on', 'at', 'with', 'via', 'using', 'for', 'ref', 'reference', //
    'account', 'acc', 'acct', 'your', 'the', 'has', 'have', 'is', 'was',
    'and', 'through', 'from', 'to', 'by', 'in', 'of', 'txn', 'transaction',
    'id', 'no', 'number', 'etb', 'birr', 'br', 'successfully', 'balance',
  };

  /// A word of a name, in any script.
  static final RegExp _nameWord =
      RegExp(r"^[\p{L}\p{M}][\p{L}\p{M}.'&-]*$", unicode: true);
  static const String _marked = "It's probably the marked one.";

  late final List<int> _words = [
    for (var i = 0; i < tokens.length; i++)
      if (candidates.isWord(i)) i,
  ];

  TeachHint forDirection() {
    final found = CustomPatternService.directionWords(body);
    if (found == null) {
      return const TeachHint(
        'Did your account have more money after this, or less? More means '
        'money in. Less means money out.',
      );
    }
    final words = found.words;
    return TeachHint(
      found.isCredit
          ? 'It says “{word}”, so money came in.'
          : 'It says “{word}”, so money went out.',
      blanks: {'word': words.group(0)!.replaceAll(RegExp(r'\s+'), ' ')},
      words: {
        for (final i in _words)
          if (tokens[i].start < words.end && tokens[i].end > words.start) i,
      },
    );
  }

  /// The hint for the question about [field]; for the fees any of the three.
  /// [taken] are the words that already answer another question.
  TeachHint forField(
    SmsTemplateField field, {
    required bool isCredit,
    required Set<int> taken,
  }) {
    final search = _Search(this, taken);
    return switch (field) {
      SmsTemplateField.account => search.account(),
      SmsTemplateField.amount => search.amount(),
      SmsTemplateField.counterparty => search.name(isCredit),
      SmsTemplateField.balance => search.balance(),
      SmsTemplateField.reference => search.reference(),
      _ => search.fees(),
    };
  }

  /// The kind of fee the words right before the number at [index] name, if
  /// any: "Service charge of ETB 5.00" is a fee, "VAT (15%) ETB 0.75" is VAT,
  /// and "Disaster Recovery (5%) of ETB 0.25" is another fee. VAT "including"
  /// in a fee isn't VAT of its own, and a balance or "a total of ETB" isn't a
  /// fee.
  SmsTemplateField? feeNamedBefore(int index) {
    final position = _words.indexOf(index);
    String wordAt(int at) => tokens[_words[at]].text.toLowerCase();
    for (var back = 1; back <= 6 && position - back >= 0; back++) {
      final word = wordAt(position - back);
      // What comes before another number is about that one.
      if (candidates.isAmount(_words[position - back])) return null;
      if (word.contains('bal') || word == 'total') return null;
      if (word == 'vat') {
        final included = [
          for (var k = 1; k <= 2 && position - back - k >= 0; k++)
            wordAt(position - back - k),
        ].any((before) => before.startsWith('incl'));
        if (included) continue;
        return SmsTemplateField.vat;
      }
      if (word == 'fee' ||
          word == 'fees' ||
          word.endsWith('charge') ||
          word.endsWith('charges') ||
          word.startsWith('commission')) {
        return SmsTemplateField.fee;
      }
      if (const {'disaster', 'recovery', 'levy', 'tax', 'stamp', 'duty'}
          .contains(word)) {
        return SmsTemplateField.otherFee;
      }
    }
    return null;
  }

  String _wordsBefore(int position, int count) => _words
      .sublist(math.max(0, position - count), position)
      .map((i) => tokens[i].text.toLowerCase())
      .join(' ');

  int? _wordBefore(int index) {
    final position = _words.indexOf(index);
    return position <= 0 ? null : _words[position - 1];
  }

  /// Whether anything but spaces stands between two words, or a line break.
  bool _isParted(int word, int next) {
    final between = [
      for (var i = word + 1; i < next; i++) tokens[i].text,
    ].join();
    return between.contains('\n') || between.trim().isNotEmpty;
  }
}

/// Looks for the answer to one question. First by the English words before
/// it, then by what the user's earlier answers for this bank came after, then
/// by its shape or its place.
class _Search {
  const _Search(this.hints, this.taken);

  final TeachHints hints;
  final Set<int> taken;

  static final RegExp _currencyBefore = RegExp(r'(etb|birr|br)$');
  static final RegExp _accountBefore = RegExp(r'\b(account|acc|acct|a/c)\b');
  static final RegExp _codeBefore =
      RegExp(r'(transaction|txn|trx|number|\bid\b)');
  static final RegExp _latin = RegExp('[A-Za-z]');

  List<SmsToken> get tokens => hints.tokens;
  SmsAnswerCandidates get candidates => hints.candidates;
  List<int> get words => hints._words;

  bool _isFree(int index) => !taken.contains(index);

  /// 5.00 or ETB 5, and not just any number.
  bool _isMoney(int index) =>
      candidates.isNextToCurrency(index) || tokens[index].text.contains('.');

  Iterable<int> _lit(SmsTemplateField field) =>
      words.where((i) => _isFree(i) && candidates.lightsUp(field, i));

  // ── The questions ─────────────────────────────────────────────────────

  TeachHint account() {
    final byWords = _firstWord(
      (position, index) =>
          candidates.lightsUp(SmsTemplateField.account, index) &&
          _accountBefore.hasMatch(hints._wordsBefore(position, 2)) &&
          // "to Dashen Bank account number 5107..." is someone else's.
          hints._wordsBefore(position, 4).split(' ').contains('your'),
    );
    return _marking(byWords) ??
        _learned(SmsTemplateField.account) ??
        _marking(_hiddenNumber()) ??
        const TeachHint(
          "Look for a number with stars or x's in it, like 1000****5678. If "
          "there is none, tap “Mine isn't here”.",
        );
  }

  TeachHint amount() {
    final byWords = _firstWord(
      (position, index) =>
          candidates.isAmount(index) &&
          _currencyBefore.hasMatch(hints._wordsBefore(position, 1)) &&
          !hints._wordsBefore(position, 3).contains('bal') &&
          hints.feeNamedBefore(index) == null,
    );
    if (byWords != null) return _besideCurrency(byWords);
    if (_learned(SmsTemplateField.amount) case final hint?) return hint;

    final others = _lit(SmsTemplateField.amount)
        .where((i) => hints.feeNamedBefore(i) == null)
        .toList();
    final first = others.where(_isMoney).firstOrNull ?? others.firstOrNull;
    if (first == null) {
      return const TeachHint(
        'Look for the number that was paid, without the fees.',
      );
    }
    return _besideCurrency(first);
  }

  TeachHint name(bool isCredit) {
    if (_nameAfterWord(isCredit) case (final run, final before)?) {
      return TeachHint(
        'Look right after “{word}”.',
        words: run,
        blanks: {'word': tokens[before].text},
      );
    }
    final run = _nameThatChanges();
    if (run.isNotEmpty) {
      return TeachHint(
        'These words change from one message to the next, so they are likely '
        'the name.',
        words: run,
      );
    }
    return const TeachHint('Look for the person or shop, not your own name.');
  }

  TeachHint balance() {
    if (_balanceByWords() case (final index, final word)?) {
      return TeachHint(
        'Look for the number near “{word}”.',
        words: {index},
        blanks: {'word': tokens[word].text},
      );
    }
    if (_learned(SmsTemplateField.balance) case final hint?) return hint;
    // It's the last amount in every message Totals reads, in any language.
    final numbers = _lit(SmsTemplateField.balance).toList();
    final last = numbers.where(_isMoney).lastOrNull ?? numbers.lastOrNull;
    if (last != null) {
      return TeachHint(
        "It's probably the marked one. The balance usually comes last.",
        words: {last},
      );
    }
    return const TeachHint(
      "If it isn't in the message, tap “There's no balance”.",
    );
  }

  TeachHint fees() {
    final found = <int>{};
    var isLearned = false;
    for (final field in SmsTemplateField.values.where((f) => f.isFee)) {
      final byWords = _firstWord(
        (_, index) =>
            candidates.isAmount(index) && hints.feeNamedBefore(index) == field,
      );
      final index = byWords ?? _learnedWord(field);
      if (index == null) continue;
      found.add(index);
      isLearned = isLearned || byWords == null;
    }
    if (found.isEmpty) {
      return const TeachHint(
        'Fees are small amounts the bank takes. If there are none, tap “There '
        'are no fees”.',
      );
    }
    if (isLearned) {
      return TeachHint(
        'That is where the fees were in the messages you taught before.',
        words: found,
      );
    }
    return TeachHint(
      found.length == 1
          ? TeachHints._marked
          : 'The marked ones are probably the fees.',
      words: found,
    );
  }

  TeachHint reference() {
    final byWords = _firstWord((position, index) {
      final token = tokens[index];
      return token.hasDigit &&
          token.text.length >= 6 &&
          !candidates.isPartlyHidden(index) &&
          !candidates.isInMostOthers(index) &&
          (hints._wordsBefore(position, 2).contains('ref') ||
              _latin.hasMatch(token.text) &&
                  _codeBefore.hasMatch(hints._wordsBefore(position, 3)));
    });
    if (byWords != null) {
      final before = hints._wordBefore(byWords);
      if (before != null && !tokens[before].hasDigit) {
        return TeachHint(
          "It's probably the code after “{word}”.",
          words: {byWords},
          blanks: {'word': tokens[before].text},
        );
      }
      return _marking(byWords)!;
    }
    return _learned(SmsTemplateField.reference) ??
        _marking(_lit(SmsTemplateField.reference).firstOrNull) ??
        const TeachHint(
          "If it isn't in the message, tap “There's no number”.",
        );
  }

  // ── Ways to find it ───────────────────────────────────────────────────

  static TeachHint? _marking(int? index) =>
      index == null ? null : TeachHint(TeachHints._marked, words: {index});

  /// The first free word [test] is true for, by its place among the words.
  int? _firstWord(bool Function(int position, int index) test) {
    for (var position = 0; position < words.length; position++) {
      final index = words[position];
      if (_isFree(index) && test(position, index)) return index;
    }
    return null;
  }

  TeachHint _besideCurrency(int index) {
    final currency = [
      SmsWording.previousToken(tokens, index),
      SmsWording.nextToken(tokens, index),
      hints._wordBefore(index),
    ]
        .nonNulls
        .where((i) => SmsTokenizer.isCurrency(tokens[i].text))
        .firstOrNull;
    if (currency == null) return _marking(index)!;
    return TeachHint(
      "It's usually the number next to “{word}”.",
      words: {index},
      blanks: {'word': tokens[currency].text},
    );
  }

  /// The first free word shaped like [field] with the same words before it as
  /// in the messages already taught for this bank, in any language.
  int? _learnedWord(SmsTemplateField field) {
    if (hints.cues.isEmpty) return null;
    int? best;
    var bestScore = 0;
    for (final index in _lit(field)) {
      final score = hints.cues.score(field, tokens, index);
      if (score > bestScore) {
        best = index;
        bestScore = score;
      }
    }
    return best;
  }

  TeachHint? _learned(SmsTemplateField field) {
    final index = _learnedWord(field);
    if (index == null) return null;
    final before = hints._wordBefore(index);
    if (before == null || tokens[before].hasDigit) {
      return TeachHint(
        'That is where it was in the messages you taught before.',
        words: {index},
      );
    }
    return TeachHint(
      'It came right after “{word}” in the messages you taught before.',
      words: {index},
      blanks: {'word': tokens[before].text},
    );
  }

  /// A number like 1000****5678, but not one in brackets after a name, "ABEBE
  /// (2519****1234)": that's the other party's phone.
  int? _hiddenNumber() {
    String? textAt(int? index) => index == null ? null : tokens[index].text;
    return _lit(SmsTemplateField.account).where((index) {
      if (!candidates.isPartlyHidden(index)) return false;
      final before = textAt(SmsWording.previousToken(tokens, index));
      final after = textAt(SmsWording.nextToken(tokens, index));
      return !((before == '(' || before == '[') &&
          (after == ')' || after == ']'));
    }).firstOrNull;
  }

  /// The number closest after "balance", and that word: "The available balance
  /// in the account is ETB 131.32" has it six words back.
  (int, int)? _balanceByWords() {
    (int, int)? best;
    var bestDistance = 9;
    for (var at = 0; at < words.length; at++) {
      final index = words[at];
      if (!_isFree(index) || !candidates.isAmount(index)) continue;
      for (var back = 1; back < bestDistance && at - back >= 0; back++) {
        final before = words[at - back];
        if (!tokens[before].text.toLowerCase().contains('bal')) continue;
        best = (index, before);
        bestDistance = back;
        break;
      }
    }
    return best;
  }

  /// The words after "to" (money out) or "from" or "by" (money in), up to the
  /// next fixed word, when they change between messages of this kind.
  (Set<int>, int)? _nameAfterWord(bool isCredit) {
    final starters = isCredit ? const {'from', 'by'} : const {'to'};
    for (var p = 0; p < words.length - 1; p++) {
      if (!starters.contains(tokens[words[p]].text.toLowerCase())) continue;
      final run = <int>{};
      for (var q = p + 1; q < words.length && run.length < 6; q++) {
        final index = words[q];
        final text = tokens[index].text;
        if (!TeachHints._nameWord.hasMatch(text) ||
            TeachHints._nameStops.contains(text.toLowerCase()) ||
            !_isFree(index)) {
          break;
        }
        // Anything but plain spaces between the words ends the name, and so
        // does a word that nearly every message has: "tele birr account".
        if (run.isNotEmpty &&
            (hints._isParted(words[q - 1], index) ||
                candidates.isInMostOthers(index))) {
          break;
        }
        run.add(index);
      }
      if (run.isEmpty ||
          hints.hasOthers && !run.any(candidates.changing.contains)) {
        continue;
      }
      return (run, words[p]);
    }
    return null;
  }

  /// The first run of words that change between messages of this kind and
  /// read like a name, in any language. Needs other messages to compare.
  Set<int> _nameThatChanges() {
    if (!hints.hasOthers) return const <int>{};
    bool isName(int index) =>
        _isFree(index) &&
        candidates.lightsUp(SmsTemplateField.counterparty, index);
    for (var p = 0; p < words.length; p++) {
      if (!isName(words[p])) continue;
      final run = <int>{words[p]};
      for (var q = p + 1; q < words.length && run.length < 6; q++) {
        if (!isName(words[q]) || hints._isParted(words[q - 1], words[q])) break;
        run.add(words[q]);
      }
      // The greeting ("Dear ABEBE,", "ውድ አበበ፣") names the user, even when
      // two people share the phone and it changes.
      if (p <= 1 && _endsGreeting(run.last)) {
        p = words.indexOf(run.last);
        continue;
      }
      return run;
    }
    return const <int>{};
  }

  /// Whether a comma or a line break follows [index], as after a greeting.
  bool _endsGreeting(int index) {
    for (var i = index + 1; i < tokens.length; i++) {
      final text = tokens[i].text;
      if (tokens[i].isSpace) {
        if (text.contains('\n')) return true;
        continue;
      }
      return text == ',' || text == '፣' || text == ':';
    }
    return true;
  }
}
