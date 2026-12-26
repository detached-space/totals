import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_arrival.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_hints.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_last_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_view.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_question_scroll.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_round_check.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/sms_answer_candidates.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// How teaching a message ended.
sealed class TeachMessageResult {
  const TeachMessageResult();
}

/// Saved. Bringing the bank's old payments in is up to whoever opened the
/// page: `TaughtHistoryService.bringIn` takes [saved].
class TeachSaved extends TeachMessageResult {
  const TeachSaved(this.saved);

  final SavedPattern saved;
}

/// The user said no money came in or went out.
class TeachNotAPayment extends TeachMessageResult {
  const TeachNotAPayment();
}

/// The questions, in order. A question the message has no answer for, like
/// the fees when no number is left, doesn't come.
enum _Step {
  type(null),
  account(SmsTemplateField.account),
  amount(SmsTemplateField.amount),
  name(SmsTemplateField.counterparty),
  balance(SmsTemplateField.balance),
  fees(SmsTemplateField.fee),
  reference(SmsTemplateField.reference),
  check(null);

  const _Step(this.field);

  /// What it asks for. The three kinds of fees are one question.
  final SmsTemplateField? field;

  static _Step of(SmsTemplateField field) =>
      field.isFee ? fees : values.firstWhere((step) => step.field == field);
}

/// Teaching one kind of message, one question per screen: money in or out,
/// then a tap on the account, the amount, the name and so on, then a last
/// look at what was answered. Nothing is picked for the user; "Show me"
/// points at the likely answer.
///
/// Pops with a [TeachMessageResult], or null when the user stops.
class TeachMessagePage extends StatefulWidget {
  const TeachMessagePage({
    super.key,
    required this.source,
    required this.bank,
    required this.example,
    required this.siblings,
    this.leftOver = false,
    this.unreadElsewhere = const <InboxSms>[],
  });

  final TeachSource source;
  final Bank bank;
  final InboxSms example;

  /// Other messages of the same kind, used to spot the words that change.
  final List<InboxSms> siblings;

  /// Whether an earlier round already reads the rest of this type, and these
  /// are the ones it left: worded differently.
  final bool leftOver;

  /// Messages of the bank's other types that nothing reads yet. The last page
  /// says when this round would read some of them too.
  final List<InboxSms> unreadElsewhere;

  @override
  State<TeachMessagePage> createState() => _TeachMessagePageState();
}

class _TeachMessagePageState extends State<TeachMessagePage> {
  /// From an answer that takes one tap to the next question.
  static const Duration _untilNext = Duration(milliseconds: 800);

  static const List<SmsTemplateField> _feeKinds = [
    SmsTemplateField.fee,
    SmsTemplateField.vat,
    SmsTemplateField.otherFee,
  ];

  late final List<SmsToken> _tokens;

  /// Which words can answer each question.
  late final SmsAnswerCandidates _candidates;
  late final TeachHints _hints;

  /// The example and the other messages of its kind.
  late final List<InboxSms> _group;

  /// The account numbers the user tapped in earlier rounds for this bank.
  Set<String> _knownAccounts = const <String>{};

  /// Their accounts at this bank in Totals.
  List<String> _ownAccounts = const <String>[];

  // The answers so far.
  bool? _isCredit;
  final Map<SmsTemplateField, SmsTokenRange> _fields = {};

  /// Questions that were answered with "There's no name" and the like.
  final Set<_Step> _skipped = {};

  /// Questions that have been on the screen. One that never came has no line
  /// on the last page.
  final Set<_Step> _asked = {_Step.type};

  _Step _step = _Step.type;

  /// Counts the questions shown, so that each of them comes up new.
  int _visit = 0;

  /// The answers from when this question was opened. Going back without a new
  /// one leaves everything as it was.
  Map<SmsTemplateField, SmsTokenRange> _before = const {};
  bool _wasAnswered = false;

  /// Came here from the last page to change an answer: go back there after.
  bool _fromCheck = false;

  /// What a tap picked, or why it didn't count.
  _Note? _note;
  int _notes = 0;

  /// Runs while the page is about to move on by itself.
  Timer? _movingOn;
  final TeachTapGuard _taps = TeachTapGuard();
  Timer? _wentBackNow;

  /// Runs while nothing on the page takes a tap.
  Timer? _resting;

  bool _hintShown = false;
  int _hintRun = 0;
  int? _shaken;
  int _shakeRun = 0;

  /// Words to scroll to when they can't be seen.
  Set<int> _inView = const <int>{};
  int _inViewRun = 0;

  TeachRoundCheck? _check;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final body = widget.example.body.trim();
    _tokens = SmsTokenizer.tokenize(body);
    _candidates = SmsAnswerCandidates(
      tokens: _tokens,
      others: widget.siblings.map((sms) => sms.body),
    );
    _hints = TeachHints(
      body: body,
      tokens: _tokens,
      candidates: _candidates,
      hasOthers: widget.siblings.isNotEmpty,
    );
    _group = [widget.example, ...widget.siblings];
    _loadWhatWasTaught();
  }

  /// What the user's earlier answers for this bank say about this message.
  Future<void> _loadWhatWasTaught() async {
    final service = CustomPatternService.instance;
    // First what the first question needs.
    final cues = await service.hintCues(widget.bank.id);
    if (!mounted) return;
    setState(() => _hints.cues = cues);
    _knownAccounts = await service.taughtAccountNumbers(widget.bank.id);
    if (!mounted) return;
    _ownAccounts = await service.accountNumbers(widget.bank.id);
  }

  @override
  void dispose() {
    _movingOn?.cancel();
    _taps.dispose();
    _wentBackNow?.cancel();
    _resting?.cancel();
    super.dispose();
  }

  bool get _credit => _isCredit ?? false;

  /// With a screen reader on, no page moves by itself: the note about the
  /// answer would be cut off, and nobody could tell where they are.
  bool get _isRead => MediaQuery.accessibleNavigationOf(context);

  bool get _isMovingOn => _movingOn?.isActive ?? false;

  // ── Questions ─────────────────────────────────────────────────────────

  static List<SmsTemplateField> _partsOf(_Step step) =>
      step == _Step.fees ? _feeKinds : [step.field].nonNulls.toList();

  SmsTemplateField? _ownerOf(int index) {
    for (final entry in _fields.entries) {
      if (entry.value.contains(index)) return entry.key;
    }
    return null;
  }

  bool _isAnswered(_Step step) => step == _Step.type
      ? _isCredit != null
      : _partsOf(step).any(_fields.containsKey);

  bool _isDone(_Step step) => _isAnswered(step) || _skipped.contains(step);

  /// The words that answer another question than [step].
  Set<int> _takenFrom(_Step step) => {
        for (final MapEntry(key: field, value: range) in _fields.entries)
          if (_Step.of(field) != step)
            for (var i = range.start; i <= range.end; i++) i,
      };

  /// Whether the message has anything [step] can be answered with.
  bool _applies(_Step step) {
    final field = step.field;
    return field == null || _candidates.asks(field, taken: _takenFrom(step));
  }

  void _open(_Step step) {
    _movingOn?.cancel();
    setState(() {
      _step = step;
      _visit++;
      _before = Map.of(_fields);
      _wasAnswered = _isAnswered(step);
      _note = null;
      _hintShown = false;
      _shaken = null;
      if (step != _Step.check) _asked.add(step);
      // An old answer can be further down the message.
      _inView = {
        for (final part in _partsOf(step))
          if (_fields[part] case final range?) range.start,
      };
      _inViewRun++;
    });
    if (step == _Step.check) _runCheck();
  }

  /// On to the first question that isn't answered yet. Someone who went back
  /// to change an answer doesn't have to go through the ones after it again.
  void _next() {
    if (_step == _Step.type) _labelKnownAccount();
    if (_fromCheck) {
      if (_isAnswered(_Step.amount)) {
        _fromCheck = false;
        _open(_Step.check);
      } else {
        _open(_Step.amount);
      }
      return;
    }
    _open(
      _Step.values.firstWhere((step) => !_isDone(step) && _applies(step)),
    );
  }

  /// The number the user tapped in an earlier round is their account in this
  /// message too, when it's there to the letter: no need to ask again. The
  /// last page shows it, and a tap there changes it.
  void _labelKnownAccount() {
    if (_isDone(_Step.account) || _asked.contains(_Step.account)) return;
    final found = [
      for (var i = 0; i < _tokens.length; i++)
        if (_knownAccounts.contains(_tokens[i].text) &&
            _ownerOf(i) == null &&
            _candidates.canAnswer(SmsTemplateField.account, i) &&
            !_candidates.isNextToCurrency(i))
          i,
    ];
    // Two of their own accounts in one message: which one it's about is a
    // question again.
    if ({for (final i in found) _tokens[i].text}.length != 1) return;
    _fields[SmsTemplateField.account] = SmsTokenRange(found.first, found.first);
  }

  void _back() {
    if (_saving || (_wentBackNow?.isActive ?? false)) return;
    _wentBackNow = Timer(TeachTapGuard.window, () {});
    _putBack();
    if (_fromCheck) {
      _fromCheck = false;
      _open(_Step.check);
      return;
    }
    final previous =
        _Step.values.take(_step.index).where(_asked.contains).lastOrNull;
    if (previous != null) {
      _open(previous);
    } else {
      _leave(hasWork: _hasTappedWords);
    }
  }

  /// Puts back an answer that was taken away and not given again.
  void _putBack() {
    if (_isAnswered(_step)) return;
    for (final part in _partsOf(_step)) {
      final range = _before[part];
      if (range == null) continue;
      final isFree = [
        for (var i = range.start; i <= range.end; i++) _ownerOf(i),
      ].nonNulls.isEmpty;
      if (isFree) _fields[part] = range;
    }
  }

  /// From the last page: answer one question again.
  void _change(_Step step) {
    if (_saving || _taps.isSecond(step)) return;
    _fromCheck = true;
    _open(step);
  }

  /// Not counting an account number that was filled in from an earlier round.
  bool get _hasTappedWords => _asked.expand(_partsOf).any(_fields.containsKey);

  /// Closes the page. With [hasWork], asks first: answers are lost for good.
  Future<void> _leave({
    required bool hasWork,
    TeachMessageResult? result,
  }) async {
    if (hasWork) {
      setState(() => _movingOn?.cancel());
      final stop = await showDialog<bool>(
        context: context,
        // It would close with the second of two quick taps.
        barrierDismissible: false,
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
      if (!mounted) return;
      if (stop != true) {
        _rest();
        return;
      }
    }
    Navigator.of(context).pop(result);
  }

  /// Something has just gone from over the page or from its middle. A second
  /// tap on it would land on what is there now.
  void _rest() {
    _resting?.cancel();
    setState(() {
      _resting = Timer(TeachTapGuard.window, () {
        if (mounted) setState(() => _resting = null);
      });
    });
  }

  // ── Answers ───────────────────────────────────────────────────────────

  void _setType(bool isCredit) {
    if (_taps.isSecond(isCredit) || _isMovingOn && _isCredit == isCredit) {
      return;
    }
    HapticFeedback.selectionClick();
    _movingOn?.cancel();
    // No note here: the border and the tick are on the card itself, and one
    // more thing between the two would push them from under the finger.
    setState(() {
      _isCredit = isCredit;
      if (!_isRead) _movingOn = Timer(_untilNext, _next);
    });
  }

  void _onWordTap(int index) {
    if (_taps.isSecond(index)) return;
    final owner = _ownerOf(index);
    if (owner != null && _Step.of(owner) != _step) {
      _sayTaken(index, owner);
      return;
    }
    switch (_step) {
      case _Step.type || _Step.check:
        return;
      case _Step.fees:
        _tapFee(index);
      case _Step.name:
        _tapName(index);
      case _Step.account || _Step.amount || _Step.balance || _Step.reference:
        _tapWord(_step.field!, index);
    }
  }

  void _tapWord(SmsTemplateField field, int index) {
    if (_fields[field]?.contains(index) ?? false) {
      // Tapping the answer again takes it back.
      _takeBack(field);
      return;
    }
    if (!_candidates.canAnswer(field, index)) {
      final (text, detail) = switch (field) {
        SmsTemplateField.account => (
            "That's not an account number.",
            "If yours isn't in the message, tap “Mine isn't here”.",
          ),
        SmsTemplateField.reference when _candidates.isInMostOthers(index) => (
            "That's in your other messages too.",
            'A transaction number is different every time.',
          ),
        SmsTemplateField.reference => (
            "That's not a transaction number.",
            'It is a number or a code, and different every time.',
          ),
        _ => ("That's not a number.", 'Tap a number, like 1,250.00.'),
      };
      _refuse(
        index,
        context.l10nTextRead(text),
        detail: context.l10nTextRead(detail),
      );
      return;
    }
    _answer(field, SmsTokenRange(index, index));
    _confirm(_noteOn(field), movesOn: true);
  }

  /// A name runs over several words: the first tap is on its first word, the
  /// second on its last. A tap on either end takes that word off again.
  void _tapName(int index) {
    const field = SmsTemplateField.counterparty;
    final current = _fields[field];
    final SmsTokenRange next;
    if (current == null) {
      next = SmsTokenRange(index, index);
    } else if (!current.contains(index)) {
      final whole = SmsTokenRange(
        math.min(index, current.start),
        math.max(index, current.end),
      );
      next = _canBeOneName(whole) ? whole : SmsTokenRange(index, index);
    } else if (current.start == current.end) {
      _takeBack(field);
      return;
    } else if (index == current.start) {
      next = SmsTokenRange(_wordFrom(index, 1), current.end);
    } else if (index == current.end) {
      next = SmsTokenRange(current.start, _wordFrom(index, -1));
    } else {
      next = SmsTokenRange(current.start, index);
    }
    _answer(field, next);
    _confirmName();
  }

  /// A number that can be in the middle of a name: "HILLTOP 22 CAFE".
  static final RegExp _numberInName = RegExp(r'^\d{1,2}[A-Za-z]*$');

  /// Not across another answer, a longer number or the end of a sentence: that
  /// tap is a new start.
  bool _canBeOneName(SmsTokenRange range) {
    if (SmsWording.sentenceEnd(_tokens, range.start) < range.end) return false;
    for (var i = range.start + 1; i < range.end; i++) {
      final owner = _ownerOf(i);
      if (owner != null && owner != SmsTemplateField.counterparty ||
          _tokens[i].hasDigit && !_numberInName.hasMatch(_tokens[i].text)) {
        return false;
      }
    }
    return true;
  }

  /// The next word after (1) or before (-1) [index].
  int _wordFrom(int index, int direction) {
    for (var i = index + direction;
        i >= 0 && i < _tokens.length;
        i += direction) {
      if (_candidates.isWord(i)) return i;
    }
    return index;
  }

  /// One tap marks a fee, the next takes it off.
  void _tapFee(int index) {
    if (_ownerOf(index) case final kind?) {
      _takeBack(kind);
      if (_isAnswered(_Step.fees)) _confirmFees();
      return;
    }
    if (!_candidates.isAmount(index)) {
      _refuse(
        index,
        context.l10nTextRead("That's not a number."),
        detail: context.l10nTextRead('Tap a number, like 5.00.'),
      );
      return;
    }
    final kind = _freeFeeKind(index);
    if (kind == null) {
      _refuse(
        index,
        context.l10nTextRead('Totals can add three fees at most.'),
      );
      return;
    }
    _answer(kind, SmsTokenRange(index, index));
    _confirmFees();
  }

  bool _isCalledVat(int index) =>
      _hints.feeNamedBefore(index) == SmsTemplateField.vat;

  /// Where the fee at [index] is kept. A payment has room for three.
  SmsTemplateField? _freeFeeKind(int index) => [
        if (_isCalledVat(index)) SmsTemplateField.vat,
        SmsTemplateField.fee,
        SmsTemplateField.otherFee,
        SmsTemplateField.vat,
      ].where((kind) => !_fields.containsKey(kind)).firstOrNull;

  void _answer(SmsTemplateField field, SmsTokenRange range) {
    setState(() {
      _fields[field] = range;
      _skipped.remove(_Step.of(field));
    });
  }

  void _takeBack(SmsTemplateField field) {
    HapticFeedback.selectionClick();
    setState(() {
      _movingOn?.cancel();
      _fields.remove(field);
      _note = null;
    });
  }

  /// "There's no name" and the like.
  void _skip() {
    _partsOf(_step).forEach(_fields.remove);
    _skipped.add(_step);
    _next();
  }

  void _sayNotAPayment() {
    _leave(hasWork: _hasTappedWords, result: const TeachNotAPayment());
  }

  // ── Moving a word ─────────────────────────────────────────────────────

  /// A word has one meaning at a time, and a plain tap never moves it. The
  /// button in the note does.
  void _sayTaken(int index, SmsTemplateField owner) {
    final word = SmsTemplateBuilder.rangeText(_tokens, _fields[owner]!);
    final sentence = context.l10nFilledRead(
      switch (owner) {
        SmsTemplateField.account => 'You tapped {word} as your account number.',
        SmsTemplateField.amount => 'You tapped {word} as the amount.',
        SmsTemplateField.counterparty => 'You tapped {word} as the name.',
        SmsTemplateField.balance => 'You tapped {word} as your balance.',
        SmsTemplateField.reference =>
          'You tapped {word} as the transaction number.',
        SmsTemplateField.fee ||
        SmsTemplateField.vat ||
        SmsTemplateField.otherFee =>
          'You tapped {word} as a fee.',
      },
      {'word': word},
    );
    final field = _step == _Step.fees ? _freeFeeKind(index) : _step.field;
    if (field == null || !_canMoveTo(field, index)) {
      _refuse(index, sentence);
      return;
    }
    _refuse(
      index,
      sentence,
      actionLabel: context.l10nTextRead(switch (_step) {
        _Step.account => "No, it's my account number",
        _Step.name => "No, it's the name",
        _Step.balance => "No, it's my balance",
        _Step.fees => "No, it's a fee",
        _Step.reference => "No, it's the transaction number",
        _ => "No, it's the amount",
      }),
      onAction: () => _moveHere(index, from: owner, to: field),
    );
  }

  /// Narrower than what a tap can answer: nobody means a number as the name,
  /// or 120.00 as the transaction number.
  bool _canMoveTo(SmsTemplateField field, int index) {
    if (!_candidates.canAnswer(field, index)) return false;
    return switch (field) {
      SmsTemplateField.counterparty => !_tokens[index].hasDigit,
      SmsTemplateField.reference => !_candidates.isNextToCurrency(index) &&
          !(_candidates.isAmount(index) && _tokens[index].text.contains('.')),
      _ => true,
    };
  }

  void _moveHere(
    int index, {
    required SmsTemplateField from,
    required SmsTemplateField to,
  }) {
    if (_taps.isSecond('move')) return;
    final before = _fields[to];
    final changePlaces = before != null &&
        before.start == before.end &&
        _canMoveTo(from, before.start);
    setState(() {
      _fields.remove(from);
      _fields.remove(to);
      if (changePlaces) _fields[from] = before;
      // The amount is asked for again; the last page has a line for the rest.
      final emptied = _Step.of(from);
      if (!_isAnswered(emptied) && emptied != _Step.amount) {
        _skipped.add(emptied);
      }
    });
    _answer(to, SmsTokenRange(index, index));
    switch (_step) {
      case _Step.name:
        _confirmName();
      case _Step.fees:
        _confirmFees();
      default:
        _confirm(
          _noteOn(to),
          detail: changePlaces ? _noteOn(from) : null,
          movesOn: true,
        );
    }
  }

  // ── Notes ─────────────────────────────────────────────────────────────

  /// "Amount: 120.00", with the number as the message has it.
  String _noteOn(SmsTemplateField field) => context.l10nFilledRead(
        switch (field) {
          SmsTemplateField.amount => 'Amount: {value}',
          SmsTemplateField.balance => 'Balance: {value}',
          SmsTemplateField.account => 'Account: {value}',
          SmsTemplateField.reference => 'Transaction number: {value}',
          SmsTemplateField.counterparty =>
            _credit ? 'From: {value}' : 'To: {value}',
          _ => 'Fee: {value}',
        },
        {'value': SmsTemplateBuilder.rangeText(_tokens, _fields[field]!)},
      );

  void _confirmName() {
    final range = _fields[SmsTemplateField.counterparty]!;
    _confirm(
      _noteOn(SmsTemplateField.counterparty),
      detail: range.start == range.end
          ? context.l10nTextRead(
              'If the name is longer, tap its last word too.',
            )
          : null,
      movesOn: false,
    );
  }

  void _confirmFees() => _confirm(
        context.l10nFilledRead('Fees: {fees}', {'fees': _feesText}),
        detail: context.l10nTextRead('Tap the next one, if there is one.'),
        movesOn: false,
      );

  String get _feesText {
    var sum = 0.0;
    for (final kind in _feeKinds) {
      final range = _fields[kind];
      if (range == null) continue;
      final text = _tokens[range.start].text.replaceAll(',', '');
      sum += double.tryParse(text) ?? 0;
    }
    return formatTeachAmount(sum.toStringAsFixed(2));
  }

  /// Shows what a tap picked. With [movesOn] the next question comes by
  /// itself a moment later.
  void _confirm(String text, {String? detail, required bool movesOn}) {
    HapticFeedback.selectionClick();
    _movingOn?.cancel();
    setState(() {
      _note = _Note(id: ++_notes, text: text, detail: detail, isGood: true);
      if (movesOn && !_isRead) _movingOn = Timer(_untilNext, _next);
      _showTapped(_partsOf(_step));
    });
  }

  /// Says why a tap on [index] doesn't count.
  void _refuse(
    int index,
    String text, {
    String? detail,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    HapticFeedback.mediumImpact();
    _movingOn?.cancel();
    setState(() {
      _shaken = index;
      _shakeRun++;
      _note = _Note(
        id: ++_notes,
        text: text,
        detail: detail,
        isGood: false,
        actionLabel: actionLabel,
        onAction: onAction,
      );
      _inView = {index};
      _inViewRun++;
    });
  }

  /// The note can open over the words it is about.
  void _showTapped(List<SmsTemplateField> parts) {
    _inView = {
      for (final part in parts)
        if (_fields[part] case final range?) ...[range.start, range.end],
    };
    _inViewRun++;
  }

  // ── Hints ─────────────────────────────────────────────────────────────

  TeachHint get _hint => _step.field == null
      ? _hints.forDirection()
      : _hints.forField(
          _step.field!,
          isCredit: _credit,
          taken: _takenFrom(_step),
        );

  void _toggleHint() {
    if (_taps.isSecond('hint')) return;
    HapticFeedback.selectionClick();
    // Whoever asks for help isn't done with the question.
    _movingOn?.cancel();
    setState(() {
      _hintShown = !_hintShown;
      if (!_hintShown) return;
      _hintRun++;
      _inView = _hint.words;
      _inViewRun++;
    });
  }

  // ── The last page ─────────────────────────────────────────────────────

  void _runCheck() {
    final check = TeachRoundCheck.of(
      tokens: _tokens,
      fields: Map.of(_fields),
      isCredit: _credit,
      messages: _group,
      unreadElsewhere: widget.unreadElsewhere,
    );
    setState(() => _check = check);
    if (check.isCounting) _finishCounting(check);
  }

  Future<void> _finishCounting(TeachRoundCheck check) async {
    final counted = await check.counted(_group, widget.unreadElsewhere);
    if (mounted && identical(check, _check)) setState(() => _check = counted);
  }

  /// Clears the old answer first, or the tap on the marked word would take it
  /// away instead of giving it.
  void _pickAgain(SmsTemplateField part) {
    if (_saving) return;
    final before = Map.of(_fields);
    _fields.remove(part);
    _fromCheck = true;
    _open(_Step.of(part));
    _before = before;
  }

  void _leaveOut(SmsTemplateField part) {
    if (_saving) return;
    final step = _Step.of(part);
    _fields.remove(part);
    _asked.add(step);
    if (!_isAnswered(step)) _skipped.add(step);
    _runCheck();
    _rest();
  }

  Future<void> _save() async {
    final check = _check;
    final result = check?.result;
    if (check == null || result == null || !check.canSave || _saving) return;
    setState(() {
      _saving = true;
      _note = null;
    });
    // The page under this one has its button in the same place, and a second
    // tap on Save would land on it.
    final doubleTap = Future<void>.delayed(TeachTapGuard.window);
    try {
      final saved = await CustomPatternService.instance.savePattern(
        source: widget.source,
        bank: widget.bank,
        result: result,
        isCredit: _credit,
        exampleBody: widget.example.body.trim(),
        typeMessages: _group,
      );
      await doubleTap;
      if (mounted) Navigator.of(context).pop(TeachSaved(saved));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _note = _Note(
          id: ++_notes,
          text: context.l10nTextRead("Totals couldn't save this."),
          detail:
              context.l10nTextRead('Your answers are still here. Try again.'),
          isGood: false,
        );
      });
    }
  }

  /// The number in the message is surely none of the user's accounts here.
  /// It can be another account of theirs, but a wrong bank is only one tap
  /// away, and this is where they'd see it.
  String? get _accountNote {
    final range = _fields[SmsTemplateField.account];
    if (range == null || _ownAccounts.isEmpty) return null;
    final number = SmsTemplateBuilder.rangeText(_tokens, range);
    final isAnother = _ownAccounts
        .every((own) => accountNumbersDiffer(widget.bank, own, number));
    if (!isAnother) return null;
    final bank = bankInSentence(context, widget.bank);
    return _ownAccounts.length == 1
        ? context.l10nFilled(
            'Your {bank} account in Totals is {number}.',
            {'bank': bank, 'number': _ownAccounts.single},
          )
        : context.l10nFilled(
            'Your {bank} accounts in Totals are {numbers}.',
            {'bank': bank, 'numbers': _ownAccounts.join(', ')},
          );
  }

  /// One sentence for every question that was asked, the payment and the
  /// balance next to each other.
  List<TeachAnswerLine> get _lines {
    String textOf(SmsTemplateField field) =>
        SmsTemplateBuilder.rangeText(_tokens, _fields[field]!);

    return [
      TeachAnswerLine(
        _credit ? 'Money *came in*.' : 'Money *went out*.',
        isCredit: _credit,
        onTap: () => _change(_Step.type),
      ),
      for (final step in const [
        _Step.amount,
        _Step.balance,
        _Step.name,
        _Step.fees,
        _Step.account,
        _Step.reference,
      ])
        if (_isAnswered(step))
          TeachAnswerLine(
            switch (step) {
              _Step.balance => 'Your balance after this was {value}',
              _Step.name =>
                _credit ? 'It came from {value}.' : 'It went to {value}.',
              _Step.fees => 'The fees were {value}.',
              _Step.account => 'Your account number is {value}.',
              _Step.reference => 'The transaction number is {value}.',
              _ => 'The payment was {value}',
            },
            blanks: {
              'value': switch (step) {
                _Step.fees => _feesText,
                _Step.amount ||
                _Step.balance =>
                  formatTeachAmount(textOf(step.field!)),
                _ => textOf(step.field!),
              },
            },
            isBig: step == _Step.amount || step == _Step.balance,
            note: step == _Step.account ? _accountNote : null,
            onTap: () => _change(step),
          )
        else if (_asked.contains(step))
          if (_missing[step] case final sentence?)
            TeachAnswerLine(
              sentence,
              isMissing: true,
              onTap: () => _change(step),
            ),
    ];
  }

  static const Map<_Step, String> _missing = {
    _Step.balance: 'There is no balance.',
    _Step.name: 'There is no name.',
    _Step.fees: 'There are no fees.',
    _Step.account: "Your account number isn't in the message.",
    _Step.reference: 'There is no transaction number.',
  };

  // ── Texts ─────────────────────────────────────────────────────────────

  (String, String?) _question() => switch (_step) {
        _Step.type => ('Did money come in or go out?', null),
        _Step.account => (
            'Which account number is yours?',
            'Tap it. It often has stars, like 1000****5678.',
          ),
        _Step.amount => (
            'How much was the payment?',
            'Tap the amount without fees, not your balance.',
          ),
        _Step.name => (
            _credit ? 'Who sent you the money?' : 'Who got the money?',
            'Tap the first word of the name.',
          ),
        _Step.balance => (
            'What was your balance?',
            'Tap the money left in your account after this.',
          ),
        _Step.fees => ('Any fees?', 'Tap each fee or VAT the bank charged.'),
        _Step.reference => (
            'Is there a transaction number?',
            'Tap the receipt or reference number.',
          ),
        _Step.check => ('Is this right?', 'Tap a line to change it.'),
      };

  String? _skipLabel() => switch (_step) {
        _Step.account => "Mine isn't here",
        _Step.name => "There's no name",
        _Step.balance => "There's no balance",
        _Step.fees => 'There are no fees',
        _Step.reference => "There's no number",
        _ => null,
      };

  /// The small line above every question: the bank, and how many messages the
  /// answers are for.
  String _countText() {
    final bank = context.l10nText(widget.bank.shortName);
    final count = _group.length;
    return switch ((widget.leftOver, count)) {
      (true, 1) => context.l10nFilled(
          '{bank} · 1 message, worded differently',
          {'bank': bank},
        ),
      (true, _) => context.l10nFilled(
          '{bank} · {count} messages, worded differently',
          {'bank': bank, 'count': count},
        ),
      (false, 1) => context.l10nFilled(
          '{bank} · 1 message like this one',
          {'bank': bank},
        ),
      (false, _) => context.l10nFilled(
          '{bank} · {count} messages like this one',
          {'bank': bank, 'count': count},
        ),
    };
  }

  /// The small name above an answer.
  String _nameAbove(SmsTemplateField field) => context.l10nText(
        switch (field) {
          SmsTemplateField.amount => 'Amount',
          SmsTemplateField.balance => 'Balance',
          SmsTemplateField.account => 'Account',
          SmsTemplateField.counterparty => _credit ? 'From' : 'To',
          SmsTemplateField.reference => 'Ref',
          _ => _isCalledVat(_fields[field]!.start) ? 'VAT' : 'Fee',
        },
      );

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
          child: IgnorePointer(
            ignoring: _resting != null,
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
                      key: ValueKey(_visit),
                      child: _buildContent(),
                    ),
                  ),
                ),
                _buildBottom(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final plan = [
      for (final step in _Step.values)
        if (step == _step ||
            _asked.contains(step) ||
            !_isDone(step) && _applies(step))
          step,
    ];
    final progress =
        plan.length <= 1 ? 1.0 : plan.indexOf(_step) / (plan.length - 1);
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
            onPressed: _saving
                ? null
                : () => _leave(
                      hasWork: _step != _Step.type || _hasTappedWords,
                    ),
            icon: Icon(
              AppIcons.close_rounded,
              color: AppColors.textSecondary(context),
            ),
          ),
        ],
      ),
    );
  }

  /// The question and the message it's about. This part scrolls. What a
  /// question is answered with when it isn't a word of the message stays put
  /// under it, in [_buildBottom], in reach however long the message is.
  Widget _buildContent() {
    final (title, subtitle) = _question();
    final isCheck = _step == _Step.check;
    final check = _check;
    return TeachQuestionScroll(
      label: isCheck ? null : _countText(),
      title: context.l10nText(title),
      subtitle: subtitle == null ? null : context.l10nText(subtitle),
      child: TeachArrival(
        takes: TeachTapGuard.window,
        fades: false,
        child: isCheck && check != null
            ? TeachLastPage(
                bank: widget.bank,
                address: widget.source.address,
                example: widget.example,
                tokens: _tokens,
                tapped: _fields.values,
                isCredit: _credit,
                lines: _lines,
                check: check,
                onPickAgain: _pickAgain,
                onLeaveOut: _leaveOut,
              )
            : TeachMessageBubble(
                bank: widget.bank,
                address: widget.source.address,
                date: widget.example.date,
                child: TeachMessageWords(
                  tokens: _tokens,
                  lookOf: _lookOf,
                  onTap: _step.field == null ? null : _onWordTap,
                  hinted: _hintShown ? _hint.words : const <int>{},
                  hintRun: _hintRun,
                  shaken: _shaken,
                  shakeRun: _shakeRun,
                  inView: _inView,
                  inViewRun: _inViewRun,
                  coveredAbove: TeachQuestionScroll.pinnedHeight(context),
                ),
              ),
      ),
    );
  }

  TeachWordLook _lookOf(int index) {
    final owner = _ownerOf(index);
    if (owner != null) {
      final range = _fields[owner]!;
      return TeachWordLook(
        _Step.of(owner) == _step
            ? TeachWordState.picked
            : TeachWordState.answered,
        label: index == range.start ? _nameAbove(owner) : null,
        begins: index == range.start,
        ends: index == range.end,
      );
    }
    final field = _step.field;
    return field != null && _candidates.lightsUp(field, index)
        ? TeachWordLook.lit
        : TeachWordLook.plain;
  }

  /// "Show me", the answers that aren't words of the message, the note about
  /// the last tap, and one button. The button's place is always there, so
  /// nothing moves when it comes or goes.
  Widget _buildBottom() {
    final isQuestion = _step != _Step.check;
    return Container(
      // The message keeps most of a short screen: past this, it's these that
      // scroll.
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
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isQuestion) _buildHint(),
            _sized(
              _step == _Step.type
                  ? Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: TeachArrival(
                        key: ValueKey('choices-$_visit'),
                        after: _pageSlide,
                        child: _buildTypeChoices(),
                      ),
                    )
                  : null,
            ),
            _sized(_buildNote()),
            _sized(_buildButton()),
          ],
        ),
      ),
    );
  }

  /// On the page's first question the page itself still slides in.
  Duration get _pageSlide =>
      _visit == 0 ? TeachArrival.pageSlide : Duration.zero;

  Widget _sized(Widget? child) => AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: child ?? const SizedBox(width: double.infinity),
      );

  Widget _buildHint() {
    final hint = _hintShown ? _hint : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: _toggleHint,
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
        _sized(hint == null ? null : _buildHintText(hint)),
      ],
    );
  }

  Widget _buildHintText(TeachHint hint) {
    final text = context.l10nFilled(hint.sentence, hint.blanks);
    final marked = [
      for (final index in hint.words) _tokens[index].text,
    ].join(' ');
    return Semantics(
      container: true,
      liveRegion: true,
      // Which word is marked can only be seen.
      label: marked.isEmpty ? text : '$text $marked',
      excludeSemantics: true,
      child: Container(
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
      ),
    );
  }

  Widget _buildTypeChoices() {
    return Column(
      children: [
        _TypeChoice(
          isSelected: _isCredit == true,
          icon: AppIcons.south_west,
          color: AppColors.incomeSuccess,
          title: context.l10nText('Money in'),
          subtitle: context.l10nText('It came into my account'),
          onTap: () => _setType(true),
        ),
        const SizedBox(height: 10),
        _TypeChoice(
          isSelected: _isCredit == false,
          icon: AppIcons.north_east,
          color: AppColors.red,
          title: context.l10nText('Money out'),
          subtitle: context.l10nText('It went out of my account'),
          onTap: () => _setType(false),
        ),
        const SizedBox(height: 2),
        TextButton(
          onPressed: _sayNotAPayment,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textSecondary(context),
          ),
          child: Text(
            context.l10nText('No money came in or went out'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  /// The note, while the page waits for the user.
  Widget? _buildNote() {
    final note = _note;
    if (note == null || _isMovingOn) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: _NoteCard(key: ValueKey(note.id), note: note),
    );
  }

  /// The one button, or its empty place.
  ///
  /// While the page is about to move on by itself there is no Next: the next
  /// question's button comes up in the same place, and a late thumb would hit
  /// that one. The note about the answer stands there instead.
  Widget? _buildButton() {
    final button = _button();
    if (button case (final name, final child)?) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TeachArrival(
          key: ValueKey('$name-$_visit'),
          after: _pageSlide,
          child: child,
        ),
      );
    }
    if (_step == _Step.type && !_wasAnswered) return null;
    final note = _isMovingOn ? _note : null;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      constraints: BoxConstraints(minHeight: teachButtonHeight(context)),
      child: note == null
          ? const SizedBox(width: double.infinity)
          : _NoteCard(key: ValueKey(note.id), note: note),
    );
  }

  (String, Widget)? _button() {
    if (_step == _Step.check) {
      return (
        'save',
        ElevatedButton(
          onPressed: _saving || !(_check?.canSave ?? false) ? null : _save,
          style: teachPrimaryButtonStyle(context),
          child: _saving
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.textSecondary(context),
                  ),
                )
              : Text(context.l10nText('Save')),
        ),
      );
    }
    if (_isMovingOn) return null;
    final isAnswered = _isAnswered(_step);
    final skipLabel = _skipLabel();
    if (!isAnswered && skipLabel != null) {
      return (
        'skip',
        OutlinedButton(
          onPressed: _skip,
          style: teachSecondaryButtonStyle(context),
          child: Text(context.l10nText(skipLabel), textAlign: TextAlign.center),
        ),
      );
    }
    if (!isAnswered && !_isRead) return null;
    return (
      'next',
      ElevatedButton(
        onPressed: isAnswered ? _next : null,
        style: teachPrimaryButtonStyle(context),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(child: Text(context.l10nText('Next'))),
            const SizedBox(width: 8),
            const Icon(AppIcons.arrow_forward, size: 18),
          ],
        ),
      ),
    );
  }
}

/// Money in or money out, on the first question.
class _TypeChoice extends StatelessWidget {
  const _TypeChoice({
    required this.isSelected,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool isSelected;
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: isSelected,
        child: Material(
          color: isSelected
              ? Color.alphaBlend(
                  color.withValues(alpha: 0.12),
                  AppColors.cardColor(context),
                )
              : AppColors.cardColor(context),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              // A little tighter than a card in a list: the two of them stay
              // on screen under the message. The border is drawn over the
              // edge, so a thicker one moves nothing.
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isSelected ? color : AppColors.borderColor(context),
                  width: isSelected ? 2 : 1,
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
                  SizedBox(
                    width: 24,
                    child: AnimatedScale(
                      scale: isSelected ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: Icon(AppIcons.check_circle_rounded, color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Note {
  const _Note({
    required this.id,
    required this.text,
    required this.isGood,
    this.detail,
    this.actionLabel,
    this.onAction,
  });

  final int id;
  final String text;
  final String? detail;

  /// Whether the tap counted.
  final bool isGood;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// "Amount: 1,250.00" after a tap, or why a tap didn't count.
class _NoteCard extends StatelessWidget {
  const _NoteCard({super.key, required this.note});

  final _Note note;

  @override
  Widget build(BuildContext context) {
    final color = note.isGood ? AppColors.incomeSuccess : AppColors.amber;
    final detail = note.detail;
    final actionLabel = note.actionLabel;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      builder: (context, t, child) => Opacity(opacity: t, child: child),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              child: Row(
                children: [
                  Icon(
                    note.isGood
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
                          note.text,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary(context),
                          ),
                        ),
                        if (detail != null) ...[
                          const SizedBox(height: 1),
                          Text(
                            detail,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.35,
                              color: AppColors.textPrimary(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 10),
              TeachArrival(
                child: OutlinedButton(
                  onPressed: note.onAction,
                  style: teachSecondaryButtonStyle(context).copyWith(
                    backgroundColor:
                        WidgetStatePropertyAll(AppColors.cardColor(context)),
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                    ),
                  ),
                  child: Text(actionLabel, textAlign: TextAlign.center),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
