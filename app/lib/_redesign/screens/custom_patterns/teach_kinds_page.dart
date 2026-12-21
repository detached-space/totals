import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';
import 'package:totals/utils/sms_message_grouper.dart';

/// One bank's messages sorted into types, each taught once, around a ring
/// that fills as Totals reads more of them. Pops with the bank id when at
/// least one type was saved.
class TeachKindsPage extends StatefulWidget {
  const TeachKindsPage({
    super.key,
    required this.source,
    required this.bank,
    this.initialExampleBody,
    this.finishLabel,
  });

  final TeachSource source;

  /// The bank the patterns are saved under.
  final Bank bank;

  /// Opens straight into teaching this message, e.g. from Failed Parsings.
  final String? initialExampleBody;

  /// The finish button's label. Defaults to "Add account" when the bank has
  /// no account yet, and "Done" otherwise.
  final String? finishLabel;

  @override
  State<TeachKindsPage> createState() => _TeachKindsPageState();
}

class _TeachKindsPageState extends State<TeachKindsPage> {
  final CustomPatternService _service = CustomPatternService.instance;

  List<TeachGroup> _groups = const [];

  /// Per group, per message: whether a pattern for the bank reads it.
  List<List<bool>> _read = const [];

  /// Per group, per message: the kind it is, when the user said that kind
  /// isn't a payment.
  List<List<IgnoredSmsKind?>> _ignoredBy = const [];
  int _saved = 0;
  bool _hasAccount = false;
  bool _showOthers = false;
  bool _showIgnored = false;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      var groups = await _service.groupMessages(widget.source.messages);
      final initialBody = widget.initialExampleBody?.trim();
      int? openIndex;
      if (initialBody != null && initialBody.isNotEmpty) {
        openIndex = groups.indexWhere(
          (group) =>
              group.messages.any((sms) => sms.body.trim() == initialBody),
        );
        if (openIndex < 0) {
          groups = [
            TeachGroup(
              messages: [
                InboxSms(address: widget.source.address, body: initialBody),
              ],
              looksLikeTransaction: true,
            ),
            ...groups,
          ];
          openIndex = 0;
        }
      }
      final hasAccount = await _service.hasAccountForBank(widget.bank.id);
      final ignored = await _service.ignoredKinds();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _hasAccount = hasAccount;
        _ignoredBy = _matchIgnored(groups, ignored);
        _loading = false;
      });
      await _refreshRead();
      if (openIndex != null && mounted) {
        await _openKind(openIndex, preferredBody: initialBody);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _refreshRead() async {
    final regexes = await _service.regexesForBank(widget.bank.id);
    final bodies = [
      for (final group in _groups)
        for (final sms in group.messages) sms.body,
    ];
    final readable = await _service.readable(regexes, bodies);
    final perGroup = <List<bool>>[];
    var offset = 0;
    for (final group in _groups) {
      perGroup.add(readable.sublist(offset, offset + group.messages.length));
      offset += group.messages.length;
    }
    if (!mounted) return;
    setState(() => _read = perGroup);
  }

  List<bool> _readFor(int index) {
    if (index < _read.length) return _read[index];
    return List<bool>.filled(_groups[index].messages.length, false);
  }

  /// Whether the user said messages like this one aren't payments.
  bool _isIgnored(int group, int message) =>
      group < _ignoredBy.length && _ignoredBy[group][message] != null;

  /// The messages of a group the user hasn't said aren't payments.
  List<int> _live(int index) => [
        for (var k = 0; k < _groups[index].messages.length; k++)
          if (!_isIgnored(index, k)) k,
      ];

  int _readCount(int index) {
    final read = _readFor(index);
    return _live(index).where((k) => read[k]).length;
  }

  bool _isLearned(int index) {
    final read = _readFor(index);
    final live = _live(index);
    return live.isNotEmpty && live.every((k) => read[k]);
  }

  /// Kinds that look like money moving, biggest first. A kind the user said
  /// isn't a payment is left out; one with other wordings in it stays, for
  /// those.
  List<int> get _kinds => [
        for (var i = 0; i < _groups.length; i++)
          if (_groups[i].looksLikeTransaction && _live(i).isNotEmpty) i,
      ];

  List<int> get _others => [
        for (var i = 0; i < _groups.length; i++)
          if (!_groups[i].looksLikeTransaction && _live(i).isNotEmpty) i,
      ];

  /// What the user said isn't a payment, with how many of these messages
  /// each covers.
  List<(IgnoredSmsKind, int)> get _notPayments {
    final counts = <int, (IgnoredSmsKind, int)>{};
    for (final group in _ignoredBy) {
      for (final kind in group) {
        final id = kind?.id;
        if (kind == null || id == null) continue;
        counts[id] = (kind, (counts[id]?.$2 ?? 0) + 1);
      }
    }
    return counts.values.toList(growable: false);
  }

  int get _transactionTotal =>
      _kinds.fold(0, (sum, i) => sum + _live(i).length);

  int get _transactionsRead => _kinds.fold(0, (sum, i) => sum + _readCount(i));

  int get _kindsDone => _kinds.where(_isLearned).length;

  List<int> get _kindsLeft => [
        for (final i in _kinds)
          if (!_isLearned(i)) i,
      ];

  int? get _nextKind {
    final left = _kindsLeft;
    return left.isEmpty ? null : left.first;
  }

  bool get _allLearned => _kinds.isNotEmpty && _kindsLeft.isEmpty;

  String get _finishLabel =>
      widget.finishLabel ?? (_hasAccount ? 'Done' : 'Add account');

  String _stepLabel(int index) {
    final kinds = _kinds;
    final position = kinds.indexOf(index);
    final bank = context.l10nTextRead(widget.bank.shortName);
    if (position < 0) {
      return '$bank · ${context.l10nTextRead('other message')}';
    }
    return '$bank · ${context.l10nTextRead('type')} ${position + 1} '
        '${context.l10nTextRead('of')} ${kinds.length}';
  }

  Future<void> _openKind(int index, {String? preferredBody}) async {
    final group = _groups[index];
    final read = _readFor(index);

    // Teach from the first message nothing reads yet, and that the user
    // hasn't said isn't a payment.
    final live = _live(index);
    var exampleIndex = preferredBody == null
        ? -1
        : group.messages.indexWhere((sms) => sms.body.trim() == preferredBody);
    if (exampleIndex < 0) {
      exampleIndex = live.firstWhere((k) => !read[k], orElse: () => -1);
    }
    if (exampleIndex < 0) exampleIndex = live.isEmpty ? 0 : live.first;
    final example = group.messages[exampleIndex];

    final before = _transactionsRead;
    // The note from the last answer ("Saved", "Got it") would lie over the
    // answers at the bottom of the next question.
    ScaffoldMessenger.of(context).clearSnackBars();
    final outcome = await Navigator.of(context).push<TeachMessageOutcome>(
      MaterialPageRoute(
        builder: (_) => TeachMessagePage(
          source: widget.source,
          bank: widget.bank,
          example: example,
          siblings: [
            for (final k in live)
              if (k != exampleIndex) group.messages[k],
          ],
          stepLabel: _stepLabel(index),
        ),
      ),
    );
    if (!mounted || outcome == null) return;
    if (outcome == TeachMessageOutcome.notTransaction) {
      await _ignore(example);
      return;
    }

    setState(() => _saved++);
    await _refreshRead();
    if (!mounted) return;
    _confirmSaved(_transactionsRead - before);
  }

  /// "It's not a payment": remembered, so it isn't asked about again.
  Future<void> _ignore(InboxSms example) async {
    final IgnoredSmsKind kind;
    try {
      kind = await _service.ignoreKind(source: widget.source, example: example);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
      return;
    }
    await _reloadIgnored();
    if (!mounted) return;
    HapticFeedback.selectionClick();
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          content: Text(
            context.l10nTextRead(
              "Got it. Totals won't ask about messages like this again.",
            ),
          ),
          action: SnackBarAction(
            label: context.l10nTextRead('Undo'),
            onPressed: () => _askAgain(kind),
          ),
        ),
      );
  }

  Future<void> _askAgain(IgnoredSmsKind kind) async {
    await _service.forgetIgnoredKind(kind);
    await _reloadIgnored();
  }

  Future<void> _reloadIgnored() async {
    final ignored = await _service.ignoredKinds();
    if (!mounted) return;
    setState(() => _ignoredBy = _matchIgnored(_groups, ignored));
  }

  /// For every message, the kind the user said isn't a payment that it is.
  /// Message by message: a group can hold more than one wording, and only
  /// the one the user saw was answered for.
  List<List<IgnoredSmsKind?>> _matchIgnored(
    List<TeachGroup> groups,
    IgnoredSmsKinds ignored,
  ) {
    return [
      for (final group in groups)
        [
          for (final sms in group.messages)
            ignored.isEmpty
                ? null
                : ignored.match(
                    scope: widget.source.key,
                    address: sms.address,
                    body: sms.body,
                  ),
        ],
    ];
  }

  void _confirmSaved(int gained) {
    HapticFeedback.mediumImpact();
    final bank = context.l10nTextRead(widget.bank.shortName);
    final String text;
    if (_allLearned) {
      text = '${context.l10nTextRead('Saved. Totals reads every')} $bank '
          '${context.l10nTextRead('payment message now.')}';
    } else if (gained > 0) {
      text = '${context.l10nTextRead('Saved. Totals reads')} $gained '
          '${context.l10nTextRead(gained == 1 ? 'more message.' : 'more messages.')}';
    } else {
      text = context.l10nTextRead('Saved.');
    }
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          content: Row(
            children: [
              const Icon(
                AppIcons.check_circle_rounded,
                size: 20,
                color: AppColors.incomeSuccess,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(text)),
            ],
          ),
        ),
      );
  }

  void _finish() {
    Navigator.of(context).pop(_saved > 0 ? widget.bank.id : null);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: Scaffold(
        backgroundColor: AppColors.background(context),
        appBar: teachAppBar(
          context,
          '${context.l10nText('Teach')} ${context.l10nText(widget.bank.shortName)}',
        ),
        body: _buildBody(),
        bottomNavigationBar: _loading || _error != null ? null : _buildBottom(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return TeachMessageState(
        icon: AppIcons.sms_outlined,
        title: context.l10nText("Couldn't sort the messages"),
        message: '$_error',
      );
    }

    final kinds = _kinds;
    final others = _others;
    final notPayments = _notPayments;
    final next = _nextKind;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _buildHeader(),
        if (kinds.isNotEmpty) ...[
          TeachSectionLabel(
            kinds.length == 1
                ? context.l10nText('1 type of message')
                : '${kinds.length} ${context.l10nText('types of messages')}',
          ),
          for (var n = 0; n < kinds.length; n++) ...[
            _buildKindTile(kinds[n], number: n + 1, isNext: kinds[n] == next),
            const SizedBox(height: 8),
          ],
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: TeachMessageState(
              icon: AppIcons.sms_outlined,
              title: context.l10nText('No payment messages here'),
              message: context.l10nText(
                'None of these messages look like money moving. If one is, open it below.',
              ),
            ),
          ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: 4),
          _buildOthersToggle(others.length),
          if (_showOthers || kinds.isEmpty)
            for (final i in others) ...[
              const SizedBox(height: 8),
              _buildKindTile(i, number: null, isNext: false),
            ],
        ],
        if (notPayments.isNotEmpty) ...[
          const SizedBox(height: 8),
          _buildNotPaymentsToggle(notPayments.length),
          if (_showIgnored)
            for (final (kind, count) in notPayments) ...[
              const SizedBox(height: 8),
              _buildNotPaymentTile(kind, count),
            ],
        ],
      ],
    );
  }

  Widget _buildHeader() {
    final total = _transactionTotal;
    final read = _transactionsRead;
    final progress = total == 0 ? 0.0 : read / total;
    final allLearned = _allLearned;
    final kinds = _kinds.length;
    final done = _kindsDone;
    final bankName = context.l10nText(widget.bank.shortName);

    final String status;
    final String body;
    if (allLearned) {
      status = context.l10nText('All set');
      body = _hasAccount
          ? context.l10nText(
              'Totals reads every payment message from this bank now.',
            )
          : context.l10nText(
              'Totals reads every payment message from this bank. Add your account to bring them in.',
            );
    } else if (done == 0 && read == 0) {
      status = context.l10nText('Not taught yet');
      body = kinds == 1
          ? '${context.l10nText('Totals found one type of payment message from')} '
              '$bankName. ${context.l10nText('Show it what each part of one message is, and it reads every message like it.')}'
          : '${context.l10nText('Totals found')} $kinds '
              '${context.l10nText('types of payment messages from')} $bankName. '
              '${context.l10nText('Show it what each part of one message is, for each type, and it reads every message like it.')}';
    } else {
      status = '$done ${context.l10nText('of')} $kinds '
          '${context.l10nText(kinds == 1 ? 'type taught' : 'types taught')}';
      body =
          '${context.l10nText('Totals reads')} $read ${context.l10nText('of')} '
          '$total ${context.l10nText('payment messages from')} $bankName '
          '${context.l10nText('so far.')}';
    }

    return TeachCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ProgressAvatar(
                bank: widget.bank,
                progress: progress,
                complete: allLearned,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10nText(widget.bank.name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: allLearned
                            ? AppColors.incomeSuccess
                            : AppColors.textSecondary(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            body,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: AppColors.textSecondary(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotPaymentsToggle(int count) {
    return TeachCard(
      onTap: () => setState(() => _showIgnored = !_showIgnored),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(
            AppIcons.remove_circle_outline,
            size: 18,
            color: AppColors.textTertiary(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${context.l10nText('Not payments')} · $count '
              '${context.l10nText(count == 1 ? 'type' : 'types')}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary(context),
              ),
            ),
          ),
          Icon(
            _showIgnored
                ? AppIcons.keyboard_arrow_up
                : AppIcons.keyboard_arrow_down,
            size: 18,
            color: AppColors.textTertiary(context),
          ),
        ],
      ),
    );
  }

  /// A kind the user said isn't a payment, with a way to take it back.
  Widget _buildNotPaymentTile(IgnoredSmsKind kind, int total) {
    return TeachCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        children: [
          _NumberBadge(
            color: AppColors.mutedFill(context),
            child: Icon(
              AppIcons.remove_circle_outline,
              size: 18,
              color: AppColors.textTertiary(context),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$total ${context.l10nText(total == 1 ? 'message' : 'messages')}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textTertiary(context),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  SmsMessageGrouper.outline(kind.exampleBody),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textTertiary(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          TeachPill(
            label: context.l10nText('Ask me again'),
            filled: false,
            onTap: () => _askAgain(kind),
          ),
        ],
      ),
    );
  }

  Widget _buildOthersToggle(int count) {
    return TeachCard(
      onTap: () => setState(() => _showOthers = !_showOthers),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(
            AppIcons.sms_outlined,
            size: 18,
            color: AppColors.textTertiary(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${context.l10nText('Other messages')} · $count '
              '${context.l10nText(count == 1 ? 'type (codes, promos…)' : 'types (codes, promos…)')}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary(context),
              ),
            ),
          ),
          Icon(
            _showOthers
                ? AppIcons.keyboard_arrow_up
                : AppIcons.keyboard_arrow_down,
            size: 18,
            color: AppColors.textTertiary(context),
          ),
        ],
      ),
    );
  }

  Widget _buildKindTile(
    int index, {
    required int? number,
    required bool isNext,
  }) {
    final group = _groups[index];
    final live = _live(index);
    final readCount = _readCount(index);
    final total = live.length;
    final learned = _isLearned(index);
    // The newest message that isn't a kind the user said isn't a payment.
    final shown = live.isEmpty ? group.example : group.messages[live.first];

    final Widget badge;
    final Widget status;
    if (learned) {
      badge = const _NumberBadge(
        color: AppColors.incomeSuccess,
        child: Icon(AppIcons.check_rounded, size: 18, color: Colors.white),
      );
      status = _StatusText(
        context.l10nText('Done'),
        color: AppColors.incomeSuccess,
      );
    } else {
      badge = _NumberBadge(
        color: isNext
            ? AppColors.accentFill(context)
            : AppColors.mutedFill(context),
        child: number == null
            ? Icon(
                AppIcons.sms_outlined,
                size: 16,
                color: AppColors.textSecondary(context),
              )
            : Text(
                '$number',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: isNext
                      ? AppColors.onAccent(context)
                      : AppColors.textSecondary(context),
                ),
              ),
      );
      status = readCount > 0
          ? _StatusText(
              '$readCount ${context.l10nText('of')} $total '
              '${context.l10nText('read')}',
              color: AppColors.amber,
            )
          : isNext
              ? TeachPill(
                  label: context.l10nText('Start'),
                  onTap: () => _openKind(index),
                )
              : const SizedBox.shrink();
    }

    return TeachCard(
      onTap: () => _openKind(index),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        children: [
          badge,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$total ${context.l10nText(total == 1 ? 'message' : 'messages')}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textTertiary(context),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  SmsMessageGrouper.outline(shown.body),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          status,
        ],
      ),
    );
  }

  Widget _buildBottom() {
    final next = _nextKind;
    final Widget primary;
    Widget? secondary;
    if (next != null) {
      final first = _saved == 0 && _kindsDone == 0;
      primary = ElevatedButton(
        onPressed: () => _openKind(next),
        style: teachPrimaryButtonStyle(context),
        child: Text(
          first ? context.l10nText('Start') : context.l10nText('Continue'),
        ),
      );
      secondary = TextButton(
        onPressed: _finish,
        style: TextButton.styleFrom(
          foregroundColor: AppColors.textSecondary(context),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        ),
        child: Text(
          _saved == 0
              ? context.l10nText('Later')
              : context.l10nText(_finishLabel),
        ),
      );
    } else {
      primary = ElevatedButton(
        onPressed: _finish,
        style: teachPrimaryButtonStyle(context),
        child: Text(
          _saved == 0 && !_allLearned
              ? context.l10nText('Done')
              : context.l10nText(_finishLabel),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.background(context),
        border: Border(top: BorderSide(color: AppColors.borderColor(context))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              if (secondary != null) ...[secondary, const SizedBox(width: 8)],
              Expanded(child: primary),
            ],
          ),
        ),
      ),
    );
  }
}

class _NumberBadge extends StatelessWidget {
  const _NumberBadge({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: child,
    );
  }
}

class _StatusText extends StatelessWidget {
  const _StatusText(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    );
  }
}

/// The bank logo in a ring that fills as Totals reads more of its messages.
class _ProgressAvatar extends StatelessWidget {
  const _ProgressAvatar({
    required this.bank,
    required this.progress,
    required this.complete,
  });

  final Bank bank;
  final double progress;
  final bool complete;

  @override
  Widget build(BuildContext context) {
    const size = 60.0;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: progress),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (context, value, _) => SizedBox(
              width: size,
              height: size,
              child: CircularProgressIndicator(
                value: value,
                strokeWidth: 4,
                strokeCap: StrokeCap.round,
                color: complete
                    ? AppColors.incomeSuccess
                    : AppColors.accent(context),
                backgroundColor: AppColors.mutedFill(context),
              ),
            ),
          ),
          TeachBankAvatar(bank: bank, label: bank.shortName, size: 44),
          if (complete)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.incomeSuccess,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.cardColor(context),
                    width: 2,
                  ),
                ),
                padding: const EdgeInsets.all(2),
                child: const Icon(
                  AppIcons.check_rounded,
                  size: 13,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
