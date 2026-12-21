import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_check_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_hint_cues.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// How teaching a message ended.
enum TeachMessageOutcome {
  saved,

  /// The user said the message isn't money moving.
  notTransaction,
}

/// The questions, in order. A question the message has no answer
/// for, like the fees when no number is left, is skipped.
enum _Step {
  type,
  account,
  amount,
  counterparty,
  balance,
  fees,
  reference,
  check
}

/// Teaching one kind of message, one question per screen: money in or out,
/// then a tap on the account, the amount, the name and so on, then a look at
/// what Totals reads from every message like it. Nothing is picked for the
/// user; "Show me" points at the likely answer.
///
/// Pops with a [TeachMessageOutcome], or null when the user stops.
class TeachMessagePage extends StatefulWidget {
  const TeachMessagePage({
    super.key,
    required this.source,
    required this.bank,
    required this.example,
    required this.siblings,
    this.stepLabel,
  });

  final TeachSource source;
  final Bank bank;
  final InboxSms example;

  /// Other messages of the same kind, used to spot the words that change.
  final List<InboxSms> siblings;

  /// Shown above each question, e.g. "Siinqee Bank · type 1 of 3".
  final String? stepLabel;

  @override
  State<TeachMessagePage> createState() => _TeachMessagePageState();
}

class _TeachMessagePageState extends State<TeachMessagePage> {
  static final RegExp _amountLike = RegExp(r'^\d[\d,]*(?:\.\d+)?$');
  static final RegExp _decimalAmount = RegExp(r'^\d[\d,]*\.\d+$');
  static final RegExp _accountLike = RegExp(r'^[0-9*xX#-]+$');

  /// Digits with some hidden, like 1000****5678 or ****5157.
  static final RegExp _maskedNumber = RegExp(r'^\d*[*xX#]{2,}\d*$');
  static final RegExp _dateOrTime =
      RegExp(r'^\d{1,4}[/.-]\d{1,2}(?:[/.-]\d{1,4})?$|^\d{1,2}:\d{2}');
  static final RegExp _digit = RegExp(r'\d');

  /// A word of a name, in any script.
  static final RegExp _nameWord =
      RegExp(r"^[\p{L}\p{M}][\p{L}\p{M}.'&-]*$", unicode: true);
  static const int _syncCheckLimit = 400;
  static const Duration _advanceDelay = Duration(milliseconds: 800);
  static const List<SmsTemplateField> _feeFields = [
    SmsTemplateField.fee,
    SmsTemplateField.vat,
    SmsTemplateField.otherFee,
  ];

  /// The words [CustomPatternService.guessCredit] goes by, for the hint.
  static const Set<String> _creditWords = {
    'credited', 'received', 'deposited', 'refund', 'refunded', 'reversed', //
  };
  static const Set<String> _debitWords = {
    'debited', 'sent', 'paid', 'transferred', 'transfered', 'withdrawn', //
    'withdrawal', 'purchase', 'purchased',
  };

  /// Words that end a name: "to ABEBE KEBEDE on 27/10" stops at "on".
  static const Set<String> _nameStops = <String>{
    'on', 'at', 'with', 'via', 'using', 'for', 'ref', 'reference', //
    'account', 'acc', 'acct', 'your', 'the', 'has', 'have', 'is', 'was',
    'and', 'through', 'from', 'to', 'by', 'in', 'of', 'txn', 'transaction',
    'id', 'no', 'number', 'etb', 'birr', 'br', 'successfully', 'balance',
  };

  late final List<SmsToken> _tokens;
  late final Set<int> _variable;
  late final List<InboxSms> _group;

  /// For each word with a digit: how many other messages of the kind have
  /// it, out of [_othersCompared]. Filled when first needed.
  Map<String, int>? _wordsInOthers;
  int _othersCompared = 0;
  final Map<SmsTemplateField, SmsTokenRange> _fields = {};
  final NumberFormat _amountFormat = NumberFormat('#,##0.00');

  bool? _isCredit;
  _Step _step = _Step.type;
  final List<_Step> _history = [];

  /// Came here from the check to change an answer: go straight back after.
  bool _returnToCheck = false;

  /// What a tap picked, or why it didn't count.
  _Feedback? _feedback;

  /// Bumped to cancel a pending move to the next question.
  int _advanceTicket = 0;

  bool _hintShown = false;
  int _hintRun = 0;
  int? _shakeIndex;
  int _shakeTick = 0;

  /// A number tapped on the fees question, waiting to be told its kind.
  int? _pendingFee;

  /// Where the parts were in the messages already taught for this bank.
  SmsHintCues _cues = SmsHintCues.none;

  _LiveCheck? _check;
  int _checkRun = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _tokens = SmsTokenizer.tokenize(widget.example.body.trim());
    _variable = SmsTemplateAligner.variableTokenIndices(
      _tokens,
      widget.siblings.map((sms) => sms.body),
    );
    _group = [widget.example, ...widget.siblings];
    _loadCues();
  }

  Future<void> _loadCues() async {
    final cues = await CustomPatternService.instance.hintCues(widget.bank.id);
    if (mounted && !cues.isEmpty) setState(() => _cues = cues);
  }

  bool get _credit => _isCredit ?? false;

  // ── Questions ─────────────────────────────────────────────────────────

  static SmsTemplateField? _fieldOf(_Step step) => switch (step) {
        _Step.account => SmsTemplateField.account,
        _Step.amount => SmsTemplateField.amount,
        _Step.counterparty => SmsTemplateField.counterparty,
        _Step.balance => SmsTemplateField.balance,
        _Step.reference => SmsTemplateField.reference,
        _ => null,
      };

  static _Step _stepOf(SmsTemplateField field) => switch (field) {
        SmsTemplateField.account => _Step.account,
        SmsTemplateField.amount => _Step.amount,
        SmsTemplateField.counterparty => _Step.counterparty,
        SmsTemplateField.balance => _Step.balance,
        SmsTemplateField.reference => _Step.reference,
        SmsTemplateField.fee ||
        SmsTemplateField.vat ||
        SmsTemplateField.otherFee =>
          _Step.fees,
      };

  bool _isWord(int index) =>
      !_tokens[index].isSpace && SmsTokenizer.hasAlnum(_tokens[index].text);

  SmsTemplateField? _ownerOf(int index) {
    for (final entry in _fields.entries) {
      if (entry.value.contains(index)) return entry.key;
    }
    return null;
  }

  /// Whether [index] could answer [step]. These words are lit up as
  /// tappable; nothing is picked until the user taps.
  bool _looksLike(int index, _Step step) {
    if (!_isWord(index)) return false;
    final token = _tokens[index];
    final text = token.text;
    switch (step) {
      case _Step.amount:
      case _Step.balance:
      case _Step.fees:
        return _amountLike.hasMatch(text);
      case _Step.account:
        return _accountLike.hasMatch(text) &&
            _digit.allMatches(text).length >= 3 &&
            !_dateOrTime.hasMatch(text);
      case _Step.reference:
        return token.hasDigit &&
            text.length >= 5 &&
            !_decimalAmount.hasMatch(text) &&
            !_dateOrTime.hasMatch(text) &&
            !text.contains('%') &&
            !text.contains('*') &&
            !_sameInOtherMessages(index);
      case _Step.counterparty:
        return _nameWord.hasMatch(text) &&
            _variable.contains(index) &&
            !SmsTokenizer.isMonthOrDayWord(text);
      case _Step.type:
      case _Step.check:
        return false;
    }
  }

  /// Whether the word at [index] is in most of the other messages of this
  /// kind too. A transaction number never is: it's different every time,
  /// and Totals tells payments apart by it, so one that repeats would make
  /// it keep a single payment and drop the rest as copies.
  bool _sameInOtherMessages(int index) {
    final counts = _wordsInOthers ??= _countWordsInOthers();
    // One other message isn't enough to tell.
    if (_othersCompared < 2) return false;
    return (counts[_tokens[index].text] ?? 0) * 2 > _othersCompared;
  }

  /// For each word with a digit in it, how many other messages have it.
  Map<String, int> _countWordsInOthers() {
    final own = widget.example.body.trim();
    // The same message twice (some banks send it twice) says nothing.
    final bodies = <String>{
      for (final sms in widget.siblings)
        if (sms.body.trim() != own) sms.body.trim(),
    }.toList(growable: false);
    const limit = 60;
    final picked = bodies.length <= limit
        ? bodies
        : [
            for (var k = 0; k < limit; k++) bodies[k * bodies.length ~/ limit],
          ];
    final counts = <String, int>{};
    for (final body in picked) {
      final words = <String>{
        for (final token in SmsTokenizer.tokenize(body))
          if (token.hasDigit) token.text,
      };
      for (final word in words) {
        counts[word] = (counts[word] ?? 0) + 1;
      }
    }
    _othersCompared = picked.length;
    return counts;
  }

  bool _hasFree(_Step step) {
    for (var i = 0; i < _tokens.length; i++) {
      if (_ownerOf(i) == null && _looksLike(i, step)) return true;
    }
    return false;
  }

  bool _applies(_Step step) => switch (step) {
        _Step.account ||
        _Step.balance ||
        _Step.reference =>
          _fields.containsKey(_fieldOf(step)) || _hasFree(step),
        _Step.fees => _feeFields.any(_fields.containsKey) || _hasFree(step),
        _ => true,
      };

  /// The questions this message gets, for the progress bar.
  List<_Step> get _plan => [
        for (final step in _Step.values)
          if (step == _step || _applies(step)) step,
      ];

  void _goTo(_Step step) {
    _advanceTicket++;
    setState(() {
      _history.add(_step);
      _step = step;
      _feedback = null;
      _hintShown = false;
      _pendingFee = null;
    });
    if (step == _Step.check) _runCheck();
  }

  void _next() {
    if (_returnToCheck) {
      _returnToCheck = false;
      _goTo(_Step.check);
      return;
    }
    _goTo(
      _Step.values
          .skip(_step.index + 1)
          .firstWhere(_applies, orElse: () => _Step.check),
    );
  }

  void _back() {
    if (_history.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    _advanceTicket++;
    final previous = _history.removeLast();
    setState(() {
      _step = previous;
      _returnToCheck = false;
      _feedback = null;
      _hintShown = false;
      _pendingFee = null;
    });
    if (previous == _Step.check) _runCheck();
  }

  /// From the check: answer one question again.
  void _change(_Step step) {
    _returnToCheck = true;
    _goTo(step);
  }

  Future<void> _stop() async {
    if (_history.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    final stop = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.l10nText('Stop teaching this message?')),
        content: Text(
          dialogContext.l10nText("Your answers so far won't be saved."),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.l10nText('Keep going')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dialogContext.l10nText('Stop')),
          ),
        ],
      ),
    );
    if (stop == true && mounted) Navigator.of(context).pop();
  }

  // ── Answers ───────────────────────────────────────────────────────────

  void _setType(bool isCredit) {
    setState(() => _isCredit = isCredit);
    _confirm(
      context.l10nTextRead(isCredit ? 'Money in' : 'Money out'),
      advance: true,
    );
  }

  void _onTokenTap(int index) {
    if (!_isWord(index)) return;
    switch (_step) {
      case _Step.type:
      case _Step.check:
        return;
      case _Step.fees:
        _tapFee(index);
      case _Step.counterparty:
        _tapName(index);
      case _Step.account:
      case _Step.amount:
      case _Step.balance:
      case _Step.reference:
        _tapSingle(_fieldOf(_step)!, index);
    }
  }

  void _tapSingle(SmsTemplateField field, int index) {
    final text = _tokens[index].text;
    if (field.isNumeric && !_amountLike.hasMatch(text)) {
      _nudge(
        index,
        context.l10nTextRead("That's not a number"),
        context.l10nTextRead('Tap a number, like 1,250.00.'),
      );
      return;
    }
    final owner = _ownerOf(index);
    if (owner == field) {
      // Tapping the answer again takes it back.
      HapticFeedback.selectionClick();
      _advanceTicket++;
      setState(() {
        _fields.remove(field);
        _feedback = null;
      });
      return;
    }
    if (owner != null) {
      _nudgeTaken(index, owner);
      return;
    }
    if (field == SmsTemplateField.reference && _sameInOtherMessages(index)) {
      _nudge(
        index,
        context.l10nTextRead("That's in your other messages too"),
        context.l10nTextRead('A transaction number is different every time.'),
      );
      return;
    }
    setState(() => _fields[field] = SmsTokenRange(index, index));
    _confirm('${_fieldName(field, read: true)}: $text', advance: true);
  }

  /// Names run over several words: each tap adds a word, or takes the last
  /// one back.
  void _tapName(int index) {
    const field = SmsTemplateField.counterparty;
    final owner = _ownerOf(index);
    if (owner != null && owner != field) {
      _nudgeTaken(index, owner);
      return;
    }
    final current = _fields[field];
    SmsTokenRange? next;
    if (current == null) {
      next = SmsTokenRange(index, index);
    } else if (current.contains(index)) {
      if (index == current.start && index == current.end) {
        next = null;
      } else if (index == current.start) {
        next = SmsTokenRange(_wordAfter(index), current.end);
      } else if (index == current.end) {
        next = SmsTokenRange(current.start, _wordBefore(index));
      } else {
        next = SmsTokenRange(current.start, index);
      }
    } else {
      final start = math.min(index, current.start);
      final end = math.max(index, current.end);
      var crossesOther = false;
      for (var i = start; i <= end; i++) {
        final other = _ownerOf(i);
        if (other != null && other != field) {
          crossesOther = true;
          break;
        }
      }
      next = crossesOther
          ? SmsTokenRange(index, index)
          : SmsTokenRange(start, end);
    }

    if (next == null) {
      HapticFeedback.selectionClick();
      _advanceTicket++;
      setState(() {
        _fields.remove(field);
        _feedback = null;
      });
      return;
    }
    final range = next;
    setState(() => _fields[field] = range);
    _confirm(
      '${_fieldName(field, read: true)}: '
      '${SmsTemplateBuilder.rangeText(_tokens, range)}',
      detail: context.l10nTextRead('Tap more words if the name is longer.'),
      advance: false,
    );
  }

  int _wordAfter(int index) {
    for (var i = index + 1; i < _tokens.length; i++) {
      if (_isWord(i)) return i;
    }
    return index;
  }

  int _wordBefore(int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (_isWord(i)) return i;
    }
    return index;
  }

  void _tapFee(int index) {
    if (!_amountLike.hasMatch(_tokens[index].text)) {
      _nudge(
        index,
        context.l10nTextRead("That's not a number"),
        context.l10nTextRead('Tap a number, like 5.00.'),
      );
      return;
    }
    final owner = _ownerOf(index);
    if (owner != null && !owner.isFee) {
      _nudgeTaken(index, owner);
      return;
    }
    HapticFeedback.selectionClick();
    _advanceTicket++;
    setState(() {
      _pendingFee = _pendingFee == index ? null : index;
      _feedback = null;
    });
  }

  /// Labels the pending number as [kind], or as no fee at all when null.
  void _setFeeKind(SmsTemplateField? kind) {
    final index = _pendingFee;
    if (index == null) return;
    final owner = _ownerOf(index);
    setState(() {
      if (owner != null) _fields.remove(owner);
      // One number per kind: a new VAT replaces the old one.
      if (kind != null) _fields[kind] = SmsTokenRange(index, index);
      _pendingFee = null;
      _feedback = null;
    });
    if (kind != null) {
      _confirm(
        '${_fieldName(kind, read: true)}: ${_tokens[index].text}',
        advance: false,
      );
    }
  }

  void _skip() {
    final field = _fieldOf(_step);
    setState(() {
      if (field != null) _fields.remove(field);
      if (_step == _Step.fees) _feeFields.forEach(_fields.remove);
    });
    _next();
  }

  /// Shows what a tap picked, and moves on after a moment when [advance].
  void _confirm(String text, {String? detail, required bool advance}) {
    HapticFeedback.selectionClick();
    final ticket = ++_advanceTicket;
    setState(() {
      _feedback = _Feedback(
        text: text,
        detail: detail,
        positive: true,
        id: ticket,
      );
    });
    if (!advance) return;
    Future.delayed(_advanceDelay, () {
      if (mounted && ticket == _advanceTicket) _next();
    });
  }

  void _nudge(int index, String text, String detail) {
    HapticFeedback.mediumImpact();
    final ticket = ++_advanceTicket;
    setState(() {
      _shakeIndex = index;
      _shakeTick++;
      _feedback = _Feedback(
        text: text,
        detail: detail,
        positive: false,
        id: ticket,
      );
    });
  }

  void _nudgeTaken(int index, SmsTemplateField owner) {
    _nudge(
      index,
      '${context.l10nTextRead("That's the")} '
      '${_fieldName(owner, read: true).toLowerCase()}',
      context.l10nTextRead('Pick another one.'),
    );
  }

  // ── Hints ─────────────────────────────────────────────────────────────

  List<int> get _wordIndices => [
        for (var i = 0; i < _tokens.length; i++)
          if (_isWord(i)) i,
      ];

  /// What "Show me" lights up for this question, and what it says.
  (Set<int>, String) _hint() {
    Set<int> one(int? index) => index == null ? <int>{} : {index};
    switch (_step) {
      case _Step.type:
        // The tokens are of the trimmed body, so the offsets line up.
        final body = widget.example.body.trim();
        final guess = CustomPatternService.guessCredit(body);
        if (guess == null) {
          return (
            <int>{},
            context.l10nText(
              'Did you get this money, or did you pay or send it?',
            ),
          );
        }
        Set<int> lit;
        String word;
        // "to your account" decides it, whatever the verb.
        if (CustomPatternService.directionPhrase(body) case final phrase?) {
          lit = {
            for (final i in _wordIndices)
              if (_tokens[i].start >= phrase.start &&
                  _tokens[i].end <= phrase.end)
                i,
          };
          word = phrase.group(0)!.replaceAll(RegExp(r'\s+'), ' ');
        } else {
          final words = guess ? _creditWords : _debitWords;
          int? index;
          for (final i in _wordIndices) {
            if (words.contains(_tokens[i].text.toLowerCase())) {
              index = i;
              break;
            }
          }
          lit = one(index);
          word = index == null ? '' : _tokens[index].text;
        }
        return (
          lit,
          guess
              ? '${context.l10nText('It says')} “$word”, '
                  '${context.l10nText('so money came in.')}'
              : '${context.l10nText('It says')} “$word”, '
                  '${context.l10nText('so money went out.')}',
        );
      case _Step.account:
        return _hintFor(
          SmsTemplateField.account,
          context.l10nText(
            "Look for a number with stars or x's in it, like 1000****5678.",
          ),
        );
      case _Step.amount:
        return _hintFor(
          SmsTemplateField.amount,
          context.l10nText(
            "It's usually the number right after “ETB” or “Birr”.",
          ),
        );
      case _Step.counterparty:
        final byWords = _guessCounterpartyByWords();
        final range = byWords ?? _guessCounterpartyByChange();
        return (
          {
            if (range != null)
              for (var i = range.start; i <= range.end; i++)
                if (_isWord(i)) i,
          },
          byWords == null && range != null
              ? context.l10nText(
                  'These words change from one message to the next, so they are likely the name.',
                )
              : _credit
                  ? context.l10nText('Look right after “from” or “by”.')
                  : context.l10nText('Look right after “to”.'),
        );
      case _Step.balance:
        return _hintFor(
          SmsTemplateField.balance,
          context.l10nText('Look for the number near “balance”.'),
        );
      case _Step.fees:
        final targets = <int>{};
        var learned = false;
        for (final field in _feeFields) {
          final byWords = _guessByWords(field);
          final index = byWords ?? _learnedToken(field);
          if (index == null) continue;
          targets.add(index);
          if (byWords == null) learned = true;
        }
        return (
          targets,
          learned
              ? context.l10nText(
                  'That is where the fees were in the messages you taught before.',
                )
              : context.l10nText(
                  'Look for words like “charge”, “fee”, “VAT” or “levy”.',
                ),
        );
      case _Step.reference:
        return _hintFor(
          SmsTemplateField.reference,
          context.l10nText(
            'Look for a code with letters and numbers, often after “Ref”.',
          ),
        );
      case _Step.check:
        return (<int>{}, '');
    }
  }

  /// The hint for a one-word answer: the word this message's own wording
  /// points at, else the one the user's earlier answers for this bank point
  /// at, else one shaped like the answer.
  (Set<int>, String) _hintFor(SmsTemplateField field, String tip) {
    final byWords = _guessByWords(field);
    if (byWords != null) return ({byWords}, tip);
    final learned = _learnedToken(field);
    if (learned != null) {
      final before = _wordBefore(learned);
      return (
        {learned},
        before == learned
            ? context.l10nText(
                'That is where it was in the messages you taught before.',
              )
            : '${context.l10nText('Right after')} “${_tokens[before].text}”, '
                '${context.l10nText('like in the messages you taught before.')}',
      );
    }
    final byShape = _guessByShape(field);
    return (byShape == null ? <int>{} : {byShape}, tip);
  }

  /// The first free word shaped like [field] with the same words before it
  /// as in the messages already taught for this bank, in any language.
  int? _learnedToken(SmsTemplateField field) {
    if (_cues.isEmpty) return null;
    final step = _stepOf(field);
    int? best;
    var bestScore = 0;
    for (var i = 0; i < _tokens.length; i++) {
      if (_ownerOf(i) != null || !_looksLike(i, step)) continue;
      final score = _cues.score(field, _tokens, i);
      if (score > bestScore) {
        best = i;
        bestScore = score;
        if (score == 2) break;
      }
    }
    return best;
  }

  /// A word shaped like [field] when no wording points at one: the first
  /// amount with decimals that isn't a fee, a hidden account number, or a
  /// code of letters and digits.
  int? _guessByShape(SmsTemplateField field) {
    switch (field) {
      case SmsTemplateField.amount:
        final words = _wordIndices;
        for (var position = 0; position < words.length; position++) {
          final index = words[position];
          final text = _tokens[index].text;
          if (_ownerOf(index) == null &&
              _amountLike.hasMatch(text) &&
              text.contains('.') &&
              _feeNamedBefore(words, position) == null) {
            return index;
          }
        }
        return null;
      case SmsTemplateField.account:
        // A hidden number like 1000****5678, but not one in brackets after
        // a name, "ABEBE (2519****1234)": that's the other party's phone.
        // Dates, codes and plain numbers are left alone.
        for (var i = 0; i < _tokens.length; i++) {
          if (_ownerOf(i) != null || !_looksLike(i, _Step.account)) continue;
          if (!_maskedNumber.hasMatch(_tokens[i].text)) continue;
          final before = _neighbour(i, -1);
          final after = _neighbour(i, 1);
          final bracketed =
              (before == '(' || before == '[') && (after == ')' || after == ']');
          if (!bracketed) return i;
        }
        return null;
      case SmsTemplateField.reference:
        return _firstFree(_Step.reference);
      default:
        return null;
    }
  }

  /// The next token that isn't a space, before (-1) or after (1) [index].
  String? _neighbour(int index, int direction) {
    for (var i = index + direction;
        i >= 0 && i < _tokens.length;
        i += direction) {
      if (!_tokens[i].isSpace) return _tokens[i].text;
    }
    return null;
  }

  int? _firstFree(_Step step) {
    for (var i = 0; i < _tokens.length; i++) {
      if (_ownerOf(i) == null && _looksLike(i, step)) return i;
    }
    return null;
  }

  /// A likely single token for [field], from English words before it like
  /// "ETB", "balance" or "Ref".
  int? _guessByWords(SmsTemplateField field) {
    final words = _wordIndices;
    String wordsBefore(int position, int count) => words
        .sublist(math.max(0, position - count), position)
        .map((i) => _tokens[i].text.toLowerCase())
        .join(' ');

    for (var position = 0; position < words.length; position++) {
      final index = words[position];
      if (_ownerOf(index) != null) continue;
      final text = _tokens[index].text;
      switch (field) {
        case SmsTemplateField.amount:
          if (_amountLike.hasMatch(text) &&
              RegExp(r'(etb|birr|br)$').hasMatch(wordsBefore(position, 1)) &&
              !wordsBefore(position, 3).contains('bal') &&
              _feeNamedBefore(words, position) == null) {
            return index;
          }
        case SmsTemplateField.fee:
        case SmsTemplateField.vat:
        case SmsTemplateField.otherFee:
          if (_amountLike.hasMatch(text) &&
              _feeNamedBefore(words, position) == field) {
            return index;
          }
        case SmsTemplateField.balance:
          // The number closest after "balance": "The available balance in
          // the account is ETB 131.32" has it six words back.
          if (!_amountLike.hasMatch(text)) break;
          int? best;
          var bestDistance = 9;
          for (var at = position; at < words.length; at++) {
            final candidate = words[at];
            if (_ownerOf(candidate) != null ||
                !_amountLike.hasMatch(_tokens[candidate].text)) {
              continue;
            }
            for (var back = 1; back < bestDistance && at - back >= 0; back++) {
              final word = _tokens[words[at - back]].text.toLowerCase();
              if (word.contains('bal')) {
                best = candidate;
                bestDistance = back;
                break;
              }
            }
          }
          return best;
        case SmsTemplateField.account:
          // "your account 1000****5678", "from your telebirr account
          // 2519...": the user's own account. Not "to Dashen Bank account
          // number 5107...", which is someone else's.
          if (_looksLike(index, _Step.account) &&
              RegExp(r'\b(account|acc|acct|a/c)\b')
                  .hasMatch(wordsBefore(position, 2)) &&
              wordsBefore(position, 4).split(' ').contains('your')) {
            return index;
          }
        case SmsTemplateField.reference:
          final hasLetters = RegExp(r'[A-Za-z]').hasMatch(text);
          if (_tokens[index].hasDigit &&
              text.length >= 6 &&
              !text.contains('*') &&
              !_sameInOtherMessages(index) &&
              (wordsBefore(position, 2).contains('ref') ||
                  (hasLetters &&
                      RegExp(r'(transaction|txn|trx|number|\bid\b)')
                          .hasMatch(wordsBefore(position, 3))))) {
            return index;
          }
        case SmsTemplateField.counterparty:
          return null;
      }
    }
    return null;
  }

  /// The kind of fee the words just before a number name, if any: "Service
  /// charge of ETB 5.00" is a fee, "VAT of ETB 0.75" is VAT, and "Disaster
  /// Recovery (5%) of ETB 0.25" is another fee. VAT "including" in a fee
  /// isn't VAT of its own, and a balance or "a total of ETB" isn't a fee.
  SmsTemplateField? _feeNamedBefore(List<int> words, int position) {
    String wordAt(int at) => _tokens[words[at]].text.toLowerCase();
    for (var back = 1; back <= 6 && position - back >= 0; back++) {
      final word = wordAt(position - back);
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

  /// The words after "to" (money out) or "from"/"by" (money in), up to the
  /// next fixed word, when they change between messages of this kind.
  SmsTokenRange? _guessCounterpartyByWords() {
    final words = _wordIndices;
    final starters = _credit ? const {'from', 'by'} : const {'to'};
    for (var p = 0; p < words.length - 1; p++) {
      if (!starters.contains(_tokens[words[p]].text.toLowerCase())) continue;
      final run = <int>[];
      for (var q = p + 1; q < words.length && run.length < 6; q++) {
        final index = words[q];
        final text = _tokens[index].text;
        if (!_nameWord.hasMatch(text) ||
            _nameStops.contains(text.toLowerCase()) ||
            _ownerOf(index) != null) {
          break;
        }
        // Anything but plain spaces between the words ends the name.
        final between = _tokens
            .sublist(words[q - 1] + 1, index)
            .map((token) => token.text)
            .join();
        if (q > p + 1 &&
            (between.contains('\n') || between.trim().isNotEmpty)) {
          break;
        }
        run.add(index);
      }
      if (run.isEmpty) continue;
      if (widget.siblings.isNotEmpty && !run.any(_variable.contains)) continue;
      return SmsTokenRange(run.first, run.last);
    }
    return null;
  }

  /// The first run of words that change between messages of this kind and
  /// read like a name, in any language. Needs other messages to compare.
  SmsTokenRange? _guessCounterpartyByChange() {
    if (widget.siblings.isEmpty) return null;
    bool isName(int index) =>
        _ownerOf(index) == null && _looksLike(index, _Step.counterparty);
    final words = _wordIndices;
    for (var p = 0; p < words.length; p++) {
      if (!isName(words[p])) continue;
      var end = words[p];
      for (var q = p + 1; q < words.length && q - p < 6; q++) {
        final index = words[q];
        if (!isName(index)) break;
        // Anything but plain spaces between the words ends the name.
        final between = _tokens
            .sublist(words[q - 1] + 1, index)
            .map((token) => token.text)
            .join();
        if (between.contains('\n') || between.trim().isNotEmpty) break;
        end = index;
      }
      // The greeting ("Dear ABEBE,", "ውድ አበበ፣") names the user, even when
      // two people share the phone and it changes.
      if (p <= 1 && _endsGreeting(end)) {
        p = words.indexOf(end);
        continue;
      }
      return SmsTokenRange(words[p], end);
    }
    return null;
  }

  /// Whether a comma or a line break follows [index], as after a greeting.
  bool _endsGreeting(int index) {
    for (var i = index + 1; i < _tokens.length; i++) {
      final text = _tokens[i].text;
      if (_tokens[i].isSpace) {
        if (text.contains('\n')) return true;
        continue;
      }
      return text == ',' || text == '፣' || text == ':';
    }
    return true;
  }

  // ── Check and save ────────────────────────────────────────────────────

  void _runCheck() {
    setState(() {
      _checkRun++;
      _check = _evaluate();
    });
    _countInBackground();
  }

  _LiveCheck _evaluate() {
    final SmsTemplateBuildResult result;
    try {
      result = SmsTemplateBuilder.build(
        tokens: _tokens,
        fields: Map.of(_fields),
        isCredit: _credit,
        variableTokens: _variable,
      );
    } on SmsTemplateException catch (error) {
      return _LiveCheck(error: error.message, total: _group.length);
    }
    if (_group.length > _syncCheckLimit) {
      return _LiveCheck(result: result, total: _group.length, counting: true);
    }

    final regex = SmsTemplateBuilder.compile(result.regex);
    var read = 0;
    final previews = <PatternMatchPreview>[];
    final references = _ReferenceTally();
    for (final sms in _group) {
      final preview = CustomPatternService.preview(regex, sms);
      if (preview == null) continue;
      read++;
      references.add(preview);
      if (previews.length < 3) previews.add(preview);
    }
    return _LiveCheck(
      result: result,
      read: read,
      total: _group.length,
      previews: previews,
      repeatedReference: references.repeated,
    );
  }

  /// From the check: save without a transaction number.
  void _dropReference() {
    setState(() => _fields.remove(SmsTemplateField.reference));
    _runCheck();
  }

  /// Counts large kinds off the main thread.
  Future<void> _countInBackground() async {
    final check = _check;
    final result = check?.result;
    if (check == null || !check.counting || result == null) return;
    final run = _checkRun;
    final flags = await CustomPatternService.instance.readable(
      [result.regex],
      [for (final sms in _group) sms.body],
    );
    if (!mounted || run != _checkRun) return;

    final regex = SmsTemplateBuilder.compile(result.regex);
    final previews = <PatternMatchPreview>[];
    final references = _ReferenceTally();
    var looked = 0;
    // A few hundred are plenty to see a transaction number that repeats.
    for (var i = 0; i < flags.length && looked < _syncCheckLimit; i++) {
      if (!flags[i]) continue;
      final preview = CustomPatternService.preview(regex, _group[i]);
      if (preview == null) continue;
      looked++;
      references.add(preview);
      if (previews.length < 3) previews.add(preview);
    }
    setState(() {
      _check = _LiveCheck(
        result: result,
        read: flags.where((isRead) => isRead).length,
        total: _group.length,
        previews: previews,
        repeatedReference: references.repeated,
      );
    });
  }

  Future<void> _save() async {
    final result = _check?.result;
    if (result == null || _saving) return;
    setState(() => _saving = true);
    try {
      await CustomPatternService.instance.savePattern(
        source: widget.source,
        bank: widget.bank,
        result: result,
        isCredit: _credit,
        exampleBody: widget.example.body.trim(),
      );
      if (mounted) Navigator.of(context).pop(TeachMessageOutcome.saved);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('${context.l10nTextRead("Couldn't save")}: $error'),
          ),
        );
    }
  }

  Future<void> _seeEveryMessage() async {
    final result = _check?.result;
    if (result == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TeachCheckPage(
          source: widget.source,
          bank: widget.bank,
          example: widget.example,
          groupMessages: _group,
          result: result,
          isCredit: _credit,
        ),
      ),
    );
    if (saved == true && mounted) {
      Navigator.of(context).pop(TeachMessageOutcome.saved);
    }
  }

  // ── Labels ────────────────────────────────────────────────────────────

  String _fieldName(SmsTemplateField field, {bool read = false}) {
    final label = switch (field) {
      SmsTemplateField.amount => 'Amount',
      SmsTemplateField.balance => 'Balance',
      SmsTemplateField.account => 'Account',
      SmsTemplateField.counterparty => _credit ? 'From' : 'To',
      SmsTemplateField.reference => 'Transaction no.',
      SmsTemplateField.fee => 'Fee',
      SmsTemplateField.vat => 'VAT',
      SmsTemplateField.otherFee => 'Other fee',
    };
    return read ? context.l10nTextRead(label) : context.l10nText(label);
  }

  /// The short label on a picked word.
  String _stickerLabel(SmsTemplateField field) {
    final label = field == SmsTemplateField.reference
        ? context.l10nText('Ref')
        : _fieldName(field);
    return label.toUpperCase();
  }

  (String, String) _question() {
    final (title, subtitle) = switch (_step) {
      _Step.type => (
          'Did money come in or go out?',
          'Read the message, then pick one.',
        ),
      _Step.account => (
          'Which account is it?',
          'Tap your account number in the message.',
        ),
      _Step.amount => ('How much money?', 'Tap the amount in the message.'),
      _Step.counterparty => _credit
          ? ('Who sent you the money?', 'Tap their name.')
          : ('Who got the money?', 'Tap their name.'),
      _Step.balance => ("What's left?", 'Tap your balance after this.'),
      _Step.fees => (
          'Any fees?',
          'Tap each fee or VAT the bank charged.',
        ),
      _Step.reference => (
          'Is there a transaction number?',
          'Tap the receipt or reference number.',
        ),
      _Step.check => (
          'Does this look right?',
          'This is what Totals will save from the message. Tap anything to change it.',
        ),
    };
    return (context.l10nText(title), context.l10nText(subtitle));
  }

  String _skipLabel() => context.l10nText(switch (_step) {
        _Step.account => "There's no account number",
        _Step.counterparty => "There's no name",
        _Step.balance => "There's no balance",
        _Step.fees => 'There are no fees',
        _Step.reference => "There's no number",
        _ => 'Skip',
      });

  // ── UI ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.background(context),
        body: SafeArea(
          child: Column(
            children: [
              _buildTopBar(),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.06, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(_step),
                    child:
                        _step == _Step.check ? _buildCheck() : _buildQuestion(),
                  ),
                ),
              ),
              _buildBottom(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final plan = _plan;
    final position = plan.indexOf(_step);
    final progress =
        plan.length <= 1 ? 1.0 : math.max(0, position) / (plan.length - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: context.l10nText('Back'),
            onPressed: _back,
            icon: Icon(
              AppIcons.arrow_back_rounded,
              color: AppColors.textPrimary(context),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: progress),
                duration: const Duration(milliseconds: 450),
                curve: Curves.easeOutCubic,
                builder: (context, value, _) => LinearProgressIndicator(
                  value: math.max(0.04, value),
                  minHeight: 8,
                  color: AppColors.accent(context),
                  backgroundColor: AppColors.mutedFill(context),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: context.l10nText('Stop'),
            onPressed: _stop,
            icon: Icon(
              AppIcons.close_rounded,
              color: AppColors.textSecondary(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeading() {
    final (title, subtitle) = _question();
    final label = widget.stepLabel ?? context.l10nText(widget.bank.name);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
            color: AppColors.accent(context),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 24,
            height: 1.2,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 14,
            height: 1.35,
            color: AppColors.textSecondary(context),
          ),
        ),
      ],
    );
  }

  /// The question and the message it's about. This part scrolls. What the
  /// question is answered with when it isn't a word of the message (the
  /// hint, money in or out, the kind of fee) stays put under it, in
  /// [_buildBottom], so it's in reach however long the message is.
  Widget _buildQuestion() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      children: [
        _buildHeading(),
        const SizedBox(height: 16),
        _buildBubble(),
      ],
    );
  }

  Widget _buildBubble() {
    final date = widget.example.date;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.cardColor(context),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
          bottomRight: Radius.circular(18),
          bottomLeft: Radius.circular(4),
        ),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TeachBankAvatar(
                bank: widget.bank,
                label: widget.bank.shortName,
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.source.address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary(context),
                  ),
                ),
              ),
              if (date != null)
                Text(
                  DateFormat('MMM d').format(date),
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textTertiary(context),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _buildTokens(),
        ],
      ),
    );
  }

  Widget _buildTokens() {
    final hinted = _hintShown ? _hint().$1 : const <int>{};
    final children = <Widget>[];
    for (var i = 0; i < _tokens.length; i++) {
      final token = _tokens[i];
      if (token.isSpace) {
        children.add(
          token.text.contains('\n')
              ? const SizedBox(width: double.infinity, height: 4)
              : const SizedBox(width: 3),
        );
        continue;
      }
      children.add(_buildToken(i, hinted: hinted.contains(i)));
    }
    return Wrap(
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: children,
    );
  }

  Widget _buildToken(int index, {required bool hinted}) {
    final token = _tokens[index];
    final owner = _ownerOf(index);
    final isWord = _isWord(index);
    final interactive = _step != _Step.type && _step != _Step.check;
    final current = owner != null && _stepOf(owner) == _step;
    final candidate = interactive && owner == null && _looksLike(index, _step);

    var background = Colors.transparent;
    var foreground = AppColors.textPrimary(context);
    var weight = FontWeight.w400;
    if (current) {
      background = AppColors.accentFill(context);
      foreground = AppColors.onAccent(context);
      weight = FontWeight.w700;
    } else if (owner != null) {
      // Answered on another question: still labeled, but grey and with no
      // chip behind it, so only what this question can be answered with
      // stands out.
      foreground = AppColors.textTertiary(context);
      weight = FontWeight.w500;
    } else if (_pendingFee == index) {
      background = AppColors.accent(context).withValues(alpha: 0.3);
      weight = FontWeight.w700;
    } else if (candidate) {
      background = AppColors.accent(context)
          .withValues(alpha: AppColors.isDark(context) ? 0.16 : 0.09);
      weight = FontWeight.w600;
    }
    final showLabel = owner != null && _fields[owner]!.start == index;

    Widget chip = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: EdgeInsets.symmetric(horizontal: isWord ? 3 : 0.5, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showLabel)
            Text(
              _stickerLabel(owner),
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: current ? foreground.withValues(alpha: 0.75) : foreground,
              ),
            ),
          Text(
            token.text,
            style: TextStyle(
              fontSize: 15,
              height: 1.3,
              color: foreground,
              fontWeight: weight,
            ),
          ),
        ],
      ),
    );
    if (owner != null) {
      chip = TweenAnimationBuilder<double>(
        key: ValueKey('pop-$index-${owner.name}'),
        tween: Tween(begin: 0.92, end: 1),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: chip,
      );
    }
    if (hinted) {
      chip = _HintGlow(key: ValueKey('hint-$_hintRun-$index'), child: chip);
    }
    if (index == _shakeIndex) {
      chip = _Shake(key: ValueKey('shake-$_shakeTick'), child: chip);
    }
    if (!interactive || !isWord) return chip;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _onTokenTap(index),
      child: chip,
    );
  }

  Widget _buildHint() {
    final (_, text) = _hint();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: () {
            HapticFeedback.selectionClick();
            setState(() {
              _hintShown = !_hintShown;
              _hintRun++;
            });
          },
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            foregroundColor: AppColors.textSecondary(context),
          ),
          icon: Icon(
            _hintShown ? AppIcons.lightbulb : AppIcons.lightbulb_outline,
            size: 18,
            color: AppColors.amber,
          ),
          label: Text(
            _hintShown
                ? context.l10nText('Hide hint')
                : context.l10nText('Show me'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topLeft,
          child: _hintShown
              ? Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _buildFeeKinds(int index) {
    final owner = _ownerOf(index);
    Widget option(SmsTemplateField? kind, String label) {
      final selected = kind != null && owner == kind;
      return ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => _setFeeKind(kind),
        showCheckmark: false,
        labelStyle: TextStyle(
          fontWeight: FontWeight.w700,
          color: selected
              ? AppColors.onAccent(context)
              : AppColors.textPrimary(context),
        ),
        selectedColor: AppColors.accentFill(context),
        backgroundColor: AppColors.cardColor(context),
        side: BorderSide(color: AppColors.borderColor(context)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      );
    }

    return TeachCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${context.l10nText('What is')} ${_tokens[index].text}?',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary(context),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              option(SmsTemplateField.fee, context.l10nText('Service fee')),
              option(SmsTemplateField.vat, context.l10nText('VAT')),
              option(
                  SmsTemplateField.otherFee, context.l10nText('Other charge')),
              if (owner != null) option(null, context.l10nText('Not a fee')),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            context.l10nText(
              'Other charges, like a disaster recovery levy, count as fees too.',
            ),
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: AppColors.textTertiary(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeChoices() {
    Widget choice({
      required bool credit,
      required IconData icon,
      required Color color,
      required String title,
      required String subtitle,
    }) {
      final selected = _isCredit == credit;
      return AnimatedScale(
        scale: selected ? 1.02 : 1,
        duration: const Duration(milliseconds: 200),
        child: Material(
          color: selected
              ? color.withValues(alpha: 0.12)
              : AppColors.cardColor(context),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: () => _setType(credit),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              // A little tighter than a card in a list: the two of them
              // stay on screen under the message.
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected ? color : AppColors.borderColor(context),
                  width: selected ? 2 : 1,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, color: color, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    transitionBuilder: (child, animation) =>
                        ScaleTransition(scale: animation, child: child),
                    child: selected
                        ? Icon(
                            AppIcons.check_circle_rounded,
                            key: const ValueKey('selected'),
                            color: color,
                          )
                        : const SizedBox(key: ValueKey('none'), width: 24),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        choice(
          credit: true,
          icon: AppIcons.south_west,
          color: AppColors.incomeSuccess,
          title: context.l10nText('Money in'),
          subtitle: context.l10nText('I got this money'),
        ),
        const SizedBox(height: 10),
        choice(
          credit: false,
          icon: AppIcons.north_east,
          color: AppColors.red,
          title: context.l10nText('Money out'),
          subtitle: context.l10nText('I paid or sent this money'),
        ),
        const SizedBox(height: 2),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(TeachMessageOutcome.notTransaction),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textSecondary(context),
          ),
          child: Text(
            context.l10nText("It's not a payment or transfer"),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _buildCheck() {
    final check = _check;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      children: [
        _buildHeading(),
        const SizedBox(height: 16),
        _buildReceipt(),
        const SizedBox(height: 12),
        if (check != null) _buildReadCard(check),
      ],
    );
  }

  /// What Totals saves from this message, like a transaction.
  Widget _buildReceipt() {
    final amount = _fields[SmsTemplateField.amount];
    final amountText =
        amount == null ? '' : SmsTemplateBuilder.rangeText(_tokens, amount);
    final rows = [
      for (final field in [
        SmsTemplateField.counterparty,
        SmsTemplateField.account,
        SmsTemplateField.balance,
        ..._feeFields,
        SmsTemplateField.reference,
      ])
        if (_fields[field] case final range?)
          _buildReceiptRow(
            label: _fieldName(field),
            value: SmsTemplateBuilder.rangeText(_tokens, range),
            onTap: () => _change(_stepOf(field)),
          ),
    ];
    final color = _credit ? AppColors.incomeSuccess : AppColors.red;

    return TeachCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          InkWell(
            onTap: () => _change(_Step.amount),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_credit ? '+' : '−'}$amountText',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: _credit
                            ? AppColors.incomeSuccess
                            : AppColors.textPrimary(context),
                      ),
                    ),
                  ),
                  ActionChip(
                    onPressed: () => _change(_Step.type),
                    avatar: Icon(
                      _credit ? AppIcons.south_west : AppIcons.north_east,
                      size: 16,
                      color: color,
                    ),
                    label: Text(
                      _credit
                          ? context.l10nText('Money in')
                          : context.l10nText('Money out'),
                    ),
                    labelStyle: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(context),
                    ),
                    backgroundColor: color.withValues(alpha: 0.1),
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final row in rows) ...[
            Divider(height: 1, color: AppColors.borderColor(context)),
            row,
          ],
        ],
      ),
    );
  }

  Widget _buildReceiptRow({
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 112,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary(context),
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary(context),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              AppIcons.editOutlined,
              size: 14,
              color: AppColors.textTertiary(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadCard(_LiveCheck check) {
    if (check.error != null) {
      return TeachCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  AppIcons.info_outline_rounded,
                  size: 18,
                  color: AppColors.amber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10nText("Totals couldn't follow this one"),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              context.l10nText(
                'Try tapping the amount again, or leave out the name.',
              ),
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: AppColors.textSecondary(context),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              check.error!,
              style: TextStyle(
                fontSize: 11,
                color: AppColors.textTertiary(context),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => _change(_Step.amount),
              style: teachSecondaryButtonStyle(context),
              child: Text(context.l10nText('Tap the amount again')),
            ),
          ],
        ),
      );
    }

    if (check.repeatedReference case (final value, final count)?) {
      return TeachCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  AppIcons.info_outline_rounded,
                  size: 18,
                  color: AppColors.amber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10nText('Check the transaction number'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '“$value” ${context.l10nText('is in')} $count '
              '${context.l10nText('of these messages. A transaction number is different for every payment, so Totals would keep only one of them.')}',
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: AppColors.textSecondary(context),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _change(_Step.reference),
                    style: teachSecondaryButtonStyle(context),
                    child: Text(context.l10nText('Pick another')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextButton(
                    onPressed: _dropReference,
                    child: Text(context.l10nText('Leave it out')),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final share = check.total == 0 ? 0.0 : check.read / check.total;
    final allRead = check.read == check.total && check.total > 0;
    return TeachCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            check.counting
                ? context.l10nText('Checking your other messages…')
                : '${context.l10nText('Reads')} ${check.read} '
                    '${context.l10nText('of')} ${check.total} '
                    '${context.l10nText(check.total == 1 ? 'message like this one' : 'messages like this one')}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary(context),
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: share),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => LinearProgressIndicator(
                value: check.counting ? null : value,
                minHeight: 6,
                color: allRead ? AppColors.incomeSuccess : AppColors.amber,
                backgroundColor: AppColors.mutedFill(context),
              ),
            ),
          ),
          if (!check.counting && !allRead) ...[
            const SizedBox(height: 8),
            Text(
              context.l10nText(
                'Some are worded a little differently. You can teach those next.',
              ),
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: AppColors.textSecondary(context),
              ),
            ),
          ],
          if (check.previews.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final preview in check.previews) _buildPreviewRow(preview),
          ],
          const SizedBox(height: 4),
          TextButton(
            onPressed: check.result == null ? null : _seeEveryMessage,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 36),
            ),
            child: Text(context.l10nText('See every message')),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewRow(PatternMatchPreview preview) {
    final date = preview.message.date;
    final amount = _amountFormat.format(preview.amount);
    final fees = (preview.fee ?? 0) + (preview.vat ?? 0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              [
                preview.counterparty ??
                    (_credit
                        ? context.l10nText('Money in')
                        : context.l10nText('Money out')),
                if (date != null) DateFormat('MMM d').format(date),
                if (fees > 0)
                  '${_amountFormat.format(fees)} ${context.l10nText('fees')}',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textPrimary(context),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _credit ? '+$amount' : '−$amount',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: _credit
                  ? AppColors.incomeSuccess
                  : AppColors.textPrimary(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottom() {
    final feedback = _feedback;
    Widget? action;
    switch (_step) {
      case _Step.type:
        action = null;
      case _Step.check:
        final check = _check;
        final canSave = !_saving && (check?.canSave ?? false);
        action = ElevatedButton(
          onPressed: canSave ? _save : null,
          style: teachPrimaryButtonStyle(context),
          child: _saving
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.onAccent(context),
                  ),
                )
              : Text(context.l10nText('Save')),
        );
      case _Step.fees:
        action =
            _feeFields.any(_fields.containsKey) ? _nextButton() : _skipButton();
      case _Step.account:
      case _Step.amount:
      case _Step.counterparty:
      case _Step.balance:
      case _Step.reference:
        final field = _fieldOf(_step)!;
        if (_fields.containsKey(field)) {
          action = _nextButton();
        } else if (!field.isRequired) {
          action = _skipButton();
        }
    }

    // What a question is answered with when it isn't a word of the message.
    final Widget? options = switch (_step) {
      _Step.type => _buildTypeChoices(),
      _Step.fees when _pendingFee != null => _buildFeeKinds(_pendingFee!),
      _ => null,
    };
    final isQuestion = _step != _Step.check;

    return Container(
      // The message keeps most of a short screen: past this, it's these
      // that scroll.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.62,
      ),
      decoration: BoxDecoration(
        color: AppColors.background(context),
        border: Border(
          top: BorderSide(color: AppColors.borderColor(context)),
        ),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, isQuestion ? 2 : 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isQuestion) _buildHint(),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: options == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: options,
                    ),
            ),
            if (feedback != null) const SizedBox(height: 6),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.3),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: feedback == null
                  ? const SizedBox(width: double.infinity)
                  : _FeedbackBanner(
                      key: ValueKey(feedback.id),
                      feedback: feedback,
                    ),
            ),
            if (action != null) ...[
              if (isQuestion || feedback != null) const SizedBox(height: 10),
              action,
            ],
          ],
        ),
      ),
    );
  }

  Widget _nextButton() {
    return ElevatedButton(
      onPressed: _next,
      style: teachPrimaryButtonStyle(context),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(context.l10nText('Next')),
          const SizedBox(width: 8),
          const Icon(AppIcons.arrow_forward, size: 18),
        ],
      ),
    );
  }

  Widget _skipButton() {
    return OutlinedButton(
      onPressed: _skip,
      style: teachSecondaryButtonStyle(context),
      child: Text(_skipLabel()),
    );
  }
}

class _Feedback {
  const _Feedback({
    required this.text,
    required this.detail,
    required this.positive,
    required this.id,
  });

  final String text;
  final String? detail;
  final bool positive;
  final int id;
}

/// "Amount: 1,250.00" after a tap, or why a tap didn't count.
class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({super.key, required this.feedback});

  final _Feedback feedback;

  @override
  Widget build(BuildContext context) {
    final color = feedback.positive ? AppColors.incomeSuccess : AppColors.amber;
    final detail = feedback.detail;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            feedback.positive
                ? AppIcons.check_circle_rounded
                : AppIcons.info_outline_rounded,
            size: 22,
            color: color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  feedback.text,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary(context),
                  ),
                ),
                if (detail != null)
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A short side-to-side wobble for a wrong tap.
class _Shake extends StatelessWidget {
  const _Shake({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      builder: (context, t, child) => Transform.translate(
        offset: Offset(math.sin(t * math.pi * 6) * 5 * (1 - t), 0),
        child: child,
      ),
      child: child,
    );
  }
}

/// A ring that pulses a few times around a hinted word, then stays.
class _HintGlow extends StatelessWidget {
  const _HintGlow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 3),
      duration: const Duration(milliseconds: 2400),
      builder: (context, t, child) {
        final glow = 0.5 - 0.5 * math.cos(2 * math.pi * t);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.amber.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: AppColors.amber.withValues(alpha: 0.65 + 0.35 * glow),
              width: 2,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.amber.withValues(alpha: 0.4 * glow),
                blurRadius: 12,
                spreadRadius: 1,
              ),
            ],
          ),
          child: child,
        );
      },
      child: child,
    );
  }
}

class _LiveCheck {
  const _LiveCheck({
    this.result,
    this.error,
    this.read = 0,
    this.total = 0,
    this.previews = const <PatternMatchPreview>[],
    this.counting = false,
    this.repeatedReference,
  });

  final SmsTemplateBuildResult? result;
  final String? error;
  final int read;
  final int total;
  final List<PatternMatchPreview> previews;

  /// Still counting a large kind in the background.
  final bool counting;

  /// The picked transaction number and how many different messages have it,
  /// when it isn't different every time.
  final (String, int)? repeatedReference;

  bool get canSave =>
      result != null && repeatedReference == null && (counting || read > 0);
}

/// Counts how often each transaction number shows up in the messages a
/// pattern reads. Totals tells payments apart by that number, so if the
/// picked one repeats, all but one of those payments would be dropped as
/// copies.
class _ReferenceTally {
  final Set<String> _bodies = <String>{};
  final Map<String, int> _counts = <String, int>{};
  int _total = 0;

  void add(PatternMatchPreview preview) {
    final reference = preview.reference;
    if (reference == null) return;
    // The same message twice (some banks send it twice) says nothing.
    if (!_bodies.add(preview.message.body.trim())) return;
    _total++;
    _counts[reference] = (_counts[reference] ?? 0) + 1;
  }

  /// The number that repeats most and in how many messages, when at least
  /// one in ten messages shares its number with another.
  (String, int)? get repeated {
    final shared = _total - _counts.length;
    if (shared <= 0 || shared * 10 < _total) return null;
    final worst = _counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return (worst.key, worst.value);
  }
}
