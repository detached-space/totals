import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/custom_patterns/bank_messages.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_arrival.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_bank_flow.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/notification_intent_bus.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/services/notification_settings_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/sms_template_builder.dart';
import 'package:totals/utils/sms_transaction_source.dart';

/// Where a bank stands. It decides what its page says and what the one big
/// button does.
enum _Stage {
  /// The payments of an account that was just added are coming in.
  adding,

  /// Totals can read messages, but there's no account for their payments.
  oneStepLeft,
  reads,
  cantRead,

  /// Totals sees no payment in the messages: the user has to point at one.
  pickOne,

  /// The user said that all there was isn't a payment.
  allPutAway,
}

/// A bank's page: what Totals can read of its messages, and the one thing to
/// do next.
///
/// When Totals can't read any of them it opens straight on the first question,
/// about the biggest type, and waits under it: there is nothing to decide here
/// before that.
///
/// Pops with the bank's id when something was taught, for who has to go on
/// with that: Failed Parsings, and the Add Account form.
class TeachKindsPage extends StatefulWidget {
  const TeachKindsPage({
    super.key,
    required this.source,
    required this.bank,
    this.initialExampleBody,
    this.closesWithQuestion = false,
    this.addAccountNow = false,
    this.fromAddAccount = false,
  });

  final TeachSource source;

  /// The bank the patterns are saved under.
  final Bank bank;

  /// Opens on the questions about this message, e.g. from Failed Parsings.
  final String? initialExampleBody;

  /// Going back from that first question leaves this page too. For who came
  /// for one message, from a notification, and never saw it.
  final bool closesWithQuestion;

  /// Opens with the account form over it.
  final bool addAccountNow;

  /// The Add Account form waits underneath: this page leads back to it with
  /// the bank, instead of opening another one.
  final bool fromAddAccount;

  @override
  State<TeachKindsPage> createState() => _TeachKindsPageState();
}

class _TeachKindsPageState extends State<TeachKindsPage> {
  /// How many rows of a list show before "Show 9 more".
  static const int _few = 3;

  final CustomPatternService _service = CustomPatternService.instance;
  final PaymentsImportTracker _imports = PaymentsImportTracker.instance;

  late final int _bankId = widget.bank.id;

  /// The messages by type.
  List<TeachGroup> _groups = const [];

  /// Which of them fit the patterns that come with Totals: that doesn't
  /// change.
  List<bool>? _isBuiltIn;

  /// Null until they were looked through.
  BankMessages? _messages;
  bool _hasFailed = false;

  /// How many of the bank's types were taught, and how many of those here.
  int _taught = 0;
  int _saved = 0;

  /// Whether any profile has an account at the bank, and whether this one
  /// does: only then are there payments to see.
  bool _hasAccount = false;
  bool _hasAccountHere = false;

  /// Whether a notification asks about a payment Totals can't read.
  bool _asksAboutUnread = false;

  /// False until this page is what the user is to see: it opens blank when a
  /// question comes first.
  bool _isShown = false;

  /// An answer was given, and what it changed is being looked up.
  bool _isLooking = false;

  /// A question or the account form is on top.
  bool _isAway = false;

  /// Goes up each time this page comes back to the front.
  int _front = 0;

  bool _isAddingAccount = false;
  bool _isFirstImport = false;

  /// A save whose note is still to come, with the payments it brought in.
  bool _hasUnsaidSave = false;
  bool _isOpeningPayments = false;

  bool _showsAllUnread = false;
  bool _showsAllRead = false;
  bool _showsLeft = false;
  final TeachTapGuard _rowTaps = TeachTapGuard();

  /// Null until the user opens or closes it.
  bool? _showsOthers;
  bool? _showsPutAway;

  @override
  void initState() {
    super.initState();
    // What came in before this page was opened isn't news.
    if (!_imports.isRunning(_bankId)) _imports.takeResult(_bankId);
    _imports.addListener(_followImports);
    _start();
  }

  @override
  void dispose() {
    _imports.removeListener(_followImports);
    _rowTaps.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final wanted = widget.initialExampleBody?.trim() ?? '';
    try {
      final groups = await _service.groupMessages(widget.source.messages);
      // The questions are about the copy in the inbox: the one that was read
      // on arrival can have lost a space, and the next messages have it.
      final isGone = wanted.isNotEmpty &&
          !groups.any(
            (group) => group.messages.any(
              (sms) => SmsTransactionSource.isSameText(sms.body, wanted),
            ),
          );
      _groups = [
        // It can be taught without being on the phone anymore.
        if (isGone)
          TeachGroup(
            messages: [InboxSms(address: widget.source.address, body: wanted)],
            looksLikeTransaction: true,
          ),
        ...groups,
      ];
      _asksAboutUnread = await NotificationSettingsService.instance
              .isFailedParseReviewNotificationsEnabled() &&
          !await NotificationService.instance.areBlocked();
      _isFirstImport = (await UnfinishedImports.left(bankId: _bankId))
          .any((entry) => entry.isFirstImport && entry.isUnderWay);
      await _look();
    } catch (error) {
      debugPrint('debug: Bank page not ready: ${error.runtimeType}');
      if (mounted) setState(() => _hasFailed = true);
      return;
    }
    // Gone back already: the page is still there while it slides away.
    if (!mounted || !(ModalRoute.of(context)?.isActive ?? true)) return;

    final messages = _messages!;
    final TeachRound? round;
    if (wanted.isNotEmpty) {
      round = messages.roundAboutBody(wanted);
    } else if (_stage == _Stage.cantRead &&
        _taught == 0 &&
        !widget.addAccountNow) {
      round = messages.roundAbout(_firstToAsk(messages));
    } else {
      round = null;
    }
    if (round != null) {
      await _ask(round, isFirst: true);
      return;
    }
    setState(() => _isShown = true);
    if (widget.addAccountNow && _stage == _Stage.oneStepLeft) {
      await _addAccount();
    } else {
      await _sayWhatCameIn();
    }
  }

  /// Looks up how things stand now: what is read, what was put away, and
  /// whether there is an account.
  Future<void> _look() async {
    final messages = [for (final group in _groups) ...group.messages];
    final bodies = [for (final sms in messages) sms.body];
    // The first save makes a sender the bank's, and "Stop" can end that. While
    // it isn't, nothing comes in from it, also when some of its messages are
    // worded like the bank's others and a pattern fits them.
    final senders = await _service.sendersOf(
      _bankId,
      [for (final sms in messages) sms.address],
    );
    final fitsBuiltIn = _isBuiltIn ??= await _service.readable(
      await _service.builtInRegexesForBank(_bankId),
      bodies,
    );
    final fits = await _service.readable(
      await _service.regexesForBank(_bankId),
      bodies,
    );
    List<bool> andComesIn(List<bool> fits) => [
          for (final (index, sms) in messages.indexed)
            fits[index] && senders.contains(sms.address),
        ];
    final isBuiltIn = andComesIn(fitsBuiltIn);
    final isRead = andComesIn(fits);
    final putAway = await _service.ignoredKinds();
    final taught = [
      for (final pattern in await _service.customPatterns())
        if (pattern.bankId == _bankId) pattern,
    ];
    final accounts = await AccountRepository().numbersAt(_bankId);
    final hasAccountHere = await _service.hasAccountForBank(_bankId);
    if (!mounted) return;

    // Few answers read a message that was put away. The others' payments all
    // come in, whatever they look like.
    final loose = {
      for (final pattern in taught)
        if (putAway.isReadBy(pattern)) pattern,
    };
    final regexes = {
      if (loose.isNotEmpty)
        for (final pattern in taught)
          pattern: SmsTemplateBuilder.compile(pattern.regex),
    };
    IgnoredSmsKind? putAwayAs(InboxSms sms, {required bool isRead}) {
      if (!isRead) {
        return putAway.match(
          scope: widget.source.key,
          address: sms.address,
          body: sms.body,
        );
      }
      final body = sms.body.trim();
      final reads = regexes.keys
          .where((pattern) => regexes[pattern]!.hasMatch(body))
          .firstOrNull;
      return loose.contains(reads)
          ? putAway.keptOutAs(taught: reads, address: sms.address, body: body)
          : null;
    }

    setState(() {
      _messages = BankMessages(
        groups: _groups,
        isRead: isRead,
        isBuiltIn: isBuiltIn,
        putAwayAs: [
          for (final (index, sms) in messages.indexed)
            isBuiltIn[index] ? null : putAwayAs(sms, isRead: isRead[index]),
        ],
      );
      // From another sender of the bank, it says nothing about this one.
      _taught = messages.isEmpty || senders.isNotEmpty ? taught.length : 0;
      _hasAccount = accounts.isNotEmpty;
      _hasAccountHere = hasAccountHere;
    });
  }

  /// The type the questions begin with: the biggest one. At a new sender not
  /// one that fits a pattern of Totals', if there's another: those are read as
  /// soon as anything is taught.
  MessageRow _firstToAsk(BankMessages messages) {
    final all = [for (final group in _groups) ...group.messages];
    final fitting = Set<InboxSms>.identity()
      ..addAll([
        for (final (index, sms) in all.indexed)
          if (_isBuiltIn![index]) sms,
      ]);
    return messages.unread
            .where((row) => !row.messages.every(fitting.contains))
            .firstOrNull ??
        messages.unread.first;
  }

  _Stage get _stage {
    final messages = _messages!;
    if (_isFirstImport && _imports.isRunning(_bankId)) return _Stage.adding;
    if (!_hasAccount && (messages.readCount > 0 || _taught > 0)) {
      return _Stage.oneStepLeft;
    }
    if (messages.readCount > 0 || (_taught > 0 && messages.total == 0)) {
      return _Stage.reads;
    }
    if (messages.total > 0) return _Stage.cantRead;
    return messages.others.isEmpty && messages.putAway.isNotEmpty
        ? _Stage.allPutAway
        : _Stage.pickOne;
  }

  // ── The questions ─────────────────────────────────────────────────────

  Future<void> _ask(TeachRound round, {bool isFirst = false}) async {
    if (_isAway) return;
    _isAway = true;
    // A note from the last answer would lie over the next ones.
    ScaffoldMessenger.of(context).clearSnackBars();
    final route = MaterialPageRoute<TeachMessageResult>(
      builder: (_) => TeachMessagePage(
        source: widget.source,
        bank: widget.bank,
        example: round.example,
        siblings: round.siblings,
        leftOver: round.leftOver,
        unreadElsewhere: round.unreadElsewhere,
      ),
    );
    final answer = Navigator.of(context).push(route);
    if (!_isShown) {
      // Out of sight behind the question, for who goes back from it.
      route.animation?.addStatusListener((status) {
        if (status.isCompleted && mounted && !_isShown) {
          setState(() => _isShown = true);
        }
      });
    }
    final result = await answer;
    if (!mounted) return;
    if (result == null && isFirst && widget.closesWithQuestion) {
      // They leave together, this one blank: only the question is seen going.
      setState(() => _isShown = false);
      if (ModalRoute.of(context)!.isCurrent) Navigator.of(context).pop();
      return;
    }
    // "No money came in or went out" about messages that are read: their
    // payments would keep coming in.
    final isToStop =
        result is TeachNotAPayment && _messages!.isTaught(round.example);
    if (isToStop) {
      final isSure = await askToStopReading(context);
      if (!mounted) return;
      if (!isSure) {
        _comeBack();
        return;
      }
    }
    if (result != null) setState(() => _isLooking = true);
    try {
      switch (result) {
        case TeachSaved(:final saved):
          await _afterSave(saved);
        case TeachNotAPayment():
          isToStop
              ? await _stopReading(round.example)
              : await _putAway(round.example);
        case null:
          break;
      }
    } catch (error) {
      // What was answered is saved. Only this page is behind.
      debugPrint('debug: Bank page not renewed: ${error.runtimeType}');
    }
    if (mounted) _comeBack();
  }

  /// This page is in front again.
  void _comeBack() {
    setState(() {
      _isAway = false;
      _isShown = true;
      _isLooking = false;
      _front++;
    });
    unawaited(_sayWhatCameIn());
  }

  Future<void> _afterSave(SavedPattern saved) async {
    unawaited(HapticFeedback.mediumImpact());
    _saved++;
    if (await _service.hasAccountForBank(_bankId)) {
      _hasUnsaidSave = true;
      unawaited(
        TaughtHistoryService.instance.bringIn(
          bankId: _bankId,
          saved: [saved.pattern],
          replaced: saved.replaced,
        ),
      );
      await _look();
    } else {
      await _look();
      if (mounted) showTeachNote(context, context.l10nTextRead('Saved.'));
    }
  }

  /// "No money came in or went out": remembered, so messages like [example]
  /// aren't asked about again.
  Future<void> _putAway(InboxSms example) async {
    final IgnoredSmsKind kind;
    try {
      kind = await _service.ignoreKind(source: widget.source, example: example);
    } catch (error) {
      debugPrint('debug: Message type not put away: ${error.runtimeType}');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            context.l10nTextRead("Couldn't save this. Please try again."),
          ),
        ),
      );
      return;
    }
    await _look();
    if (!mounted) return;
    unawaited(HapticFeedback.selectionClick());
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          // A slip here hides payments: time to read it and to go back.
          duration: const Duration(seconds: 6),
          content: Text(
            context.l10nTextRead(
              "Got it. Totals won't ask about messages like this again.",
            ),
          ),
          action: SnackBarAction(
            label: context.l10nTextRead('Undo'),
            // The theme names none, and dark mode's own is hard to see.
            textColor: AppColors.onHero(context),
            onPressed: () => _askAgain(kind),
          ),
        ),
      );
  }

  Future<void> _stopReading(InboxSms example) async {
    await _service.stopReading(
      bankId: _bankId,
      source: widget.source,
      example: example,
    );
    await _look();
    if (mounted) showTeachNote(context, context.l10nTextRead(stoppedReading));
  }

  Future<void> _askAgain(IgnoredSmsKind kind) async {
    await _service.forgetIgnoredKind(kind);
    if (mounted) await _look();
  }

  // ── The account and its payments ──────────────────────────────────────

  Future<void> _addAccount() async {
    if (_isAway) return;
    if (widget.fromAddAccount) {
      _isAway = true;
      Navigator.of(context).pop(_bankId);
      return;
    }
    _isAway = true;
    _isAddingAccount = true;
    final isAdded = await showRedesignAddAccountSheet(
      context,
      initialBankId: _bankId,
      initialBank: widget.bank,
      accountHolderNameSuggestion:
          CustomPatternService.suggestHolderName(widget.source),
      afterTeaching: true,
    );
    _isAddingAccount = false;
    if (!mounted) return;
    // This page says it itself, where it stays as long as it's true.
    if (isAdded) ScaffoldMessenger.of(context).clearSnackBars();
    try {
      await _look();
    } catch (error) {
      debugPrint('debug: Bank page not renewed: ${error.runtimeType}');
    }
    if (mounted) _comeBack();
  }

  void _followImports() {
    if (!mounted) return;
    setState(() {
      if (_isAddingAccount && _imports.isRunning(_bankId)) {
        // The form is still at work, but the account is there.
        _hasAccount = _hasAccountHere = true;
        _isFirstImport = true;
      }
    });
    unawaited(_sayWhatCameIn());
  }

  /// The note about the payments that came in. Not over a question or the
  /// form: it waits until this page is in front.
  Future<void> _sayWhatCameIn() async {
    if (_isAway || !_isShown) return;
    final result = _imports.takeResult(_bankId);
    if (result == null) return;
    final afterSave = _hasUnsaidSave;
    _hasUnsaidSave = false;
    _isFirstImport = false;

    if (!result.isEmpty) {
      final text = paymentsNote(context, result, afterSave: afterSave);
      showTeachNote(
        context,
        text!,
        duration: Duration(seconds: result.leftAlone > 0 ? 6 : 4),
      );
      return;
    }
    // Nothing came in: because there was nothing, or because the phone didn't
    // give the messages.
    final left = await UnfinishedImports.left(bankId: _bankId);
    final isPutOff = left.any((entry) => !entry.isUnderWay);
    final hasNone = !isPutOff && !afterSave && !await _hasPayments();
    if (!mounted) return;
    final said = [
      if (afterSave) context.l10nTextRead('Saved.'),
      if (isPutOff)
        context.l10nTextRead(AccountRegistrationService.paymentsNotAdded),
      if (hasNone) context.l10nTextRead('No payments found.'),
    ];
    if (said.isEmpty) return;
    showTeachNote(
      context,
      said.join(' '),
      hasTick: afterSave && !isPutOff,
      duration: Duration(seconds: isPutOff ? 6 : 4),
    );
  }

  Future<bool> _hasPayments() async =>
      (await TransactionRepository().getTransactions())
          .any((payment) => payment.bankId == _bankId);

  Future<void> _seePayments() async {
    if (_isOpeningPayments) return;
    setState(() => _isOpeningPayments = true);
    try {
      // Money has to know the account before it can show it.
      await context.read<TransactionProvider>().loadData();
    } catch (error) {
      debugPrint('debug: Payments not loaded: ${error.runtimeType}');
    }
    if (!mounted) return;
    setState(() => _isOpeningPayments = false);
    NotificationIntentBus.instance.emit(OpenBankPaymentsIntent(_bankId));
  }

  // ── UI ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isReady = _isShown && _messages != null;
    // Blank while a question is most likely to come first. The page would
    // only flash by.
    final source = widget.source;
    final isBlank = !isReady &&
        !_hasFailed &&
        !widget.addAccountNow &&
        (widget.initialExampleBody != null ||
            (source.transactionLikeCount > 0 && source.patternCount == 0));
    return PopScope(
      canPop: _saved == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_bankId);
      },
      child: Scaffold(
        backgroundColor: AppColors.background(context),
        appBar: isBlank
            ? null
            : teachAppBar(context, context.l10nText(widget.bank.name)),
        body: _hasFailed
            ? TeachMessageState(
                icon: AppIcons.sms_outlined,
                title: context.l10nText("Couldn't read the messages"),
                message: context.l10nText('Please go back and try again.'),
              )
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                // What no longer holds is gone at once.
                reverseDuration: Duration.zero,
                child: isReady && !_isLooking
                    ? _buildBody(_messages!)
                    : const TeachLateSpinner(),
              ),
        bottomNavigationBar: isReady ? _buildBottom(_messages!) : null,
      ),
    );
  }

  bool get _hasButton => switch (_stage) {
        _Stage.pickOne || _Stage.allPutAway => false,
        _Stage.reads => _hasAccountHere,
        _ => true,
      };

  Widget? _buildBottom(BankMessages messages) {
    if (!_hasButton) return null;
    final (String?, VoidCallback) button;
    switch (_stage) {
      case _Stage.adding:
        button = (null, _seePayments);
      case _Stage.oneStepLeft:
        button = (context.l10nText('Add Account'), _addAccount);
      case _Stage.reads:
        button = (context.l10nText('See your payments'), _seePayments);
      case _Stage.cantRead:
        button = (
          context.l10nText('Start'),
          () => _ask(messages.roundAbout(_firstToAsk(messages))),
        );
      case _Stage.pickOne:
      case _Stage.allPutAway:
        return null;
    }
    final (label, onTap) = button;
    return TeachBottomBar(
      label: _isLooking ? null : label,
      onTap: onTap,
      front: _front,
      isBusy: _isOpeningPayments,
    );
  }

  Widget _buildBody(BankMessages messages) {
    final stage = _stage;
    return ListView(
      key: ValueKey(stage == _Stage.oneStepLeft),
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        // Without a button at the bottom, the phone's own bar is there.
        24 + (_hasButton ? 0 : MediaQuery.viewPaddingOf(context).bottom),
      ),
      children: [
        _buildCard(stage, messages),
        if (stage == _Stage.oneStepLeft)
          ..._buildLeftForLater(messages)
        else if (stage == _Stage.pickOne) ...[
          const SizedBox(height: 16),
          for (final row in messages.others) _buildRow(row, isToPick: true),
          ..._buildPutAwayRows(messages),
        ] else if (stage == _Stage.allPutAway)
          ..._buildPutAwayRows(messages)
        else ...[
          if (messages.unread.isNotEmpty) ...[
            TeachSectionLabel(context.l10nText('Not read yet')),
            ..._buildRows(
              messages.unread,
              showsAll: _showsAllUnread,
              onShowAll: () => setState(() => _showsAllUnread = true),
            ),
          ],
          if (messages.read.isNotEmpty) ...[
            TeachSectionLabel(context.l10nText('Already read')),
            ..._buildRows(
              messages.read,
              showsAll: _showsAllRead,
              onShowAll: () => setState(() => _showsAllRead = true),
            ),
          ],
          ..._buildOthers(messages),
          ..._buildPutAwayRows(messages),
        ],
      ],
    );
  }

  /// Before there is an account: one thing to do, and what else there is
  /// behind closed rows.
  List<Widget> _buildLeftForLater(BankMessages messages) {
    final left = messages.unreadCount;
    return [
      if (left > 0) ...[
        const SizedBox(height: 10),
        TeachFoldRow(
          title: left == 1
              ? context.l10nText('1 message not read yet')
              : context.l10nFilled(
                  '{count} messages not read yet',
                  {'count': left},
                ),
          isOpen: _showsLeft,
          onTap: () => setState(() => _showsLeft = !_showsLeft),
        ),
        if (_showsLeft) ...[
          const SizedBox(height: 8),
          ..._buildRows(
            messages.unread,
            showsAll: _showsAllUnread,
            onShowAll: () => setState(() => _showsAllUnread = true),
          ),
        ],
      ],
      if (_showsLeft || !messages.recognizesPayments) ..._buildOthers(messages),
      ..._buildPutAwayRows(messages),
    ];
  }

  List<Widget> _buildOthers(BankMessages messages) {
    if (messages.others.isEmpty) return const [];
    // Open when Totals doesn't recognize this bank's payments: the next type
    // to teach is among these.
    final isOpen = _showsOthers ??
        (!messages.recognizesPayments &&
            messages.total > 0 &&
            _stage != _Stage.oneStepLeft);
    return [
      const SizedBox(height: 10),
      TeachFoldRow(
        icon: AppIcons.sms_outlined,
        title: messages.recognizesPayments
            ? context.l10nText('Other messages, like codes and adverts')
            : context.l10nText('Other messages'),
        isOpen: isOpen,
        onTap: () => setState(() => _showsOthers = !isOpen),
      ),
      if (isOpen) ...[
        const SizedBox(height: 8),
        for (final row in messages.others) _buildRow(row),
      ],
    ];
  }

  /// What the user said isn't a payment, with a way to take it back.
  List<Widget> _buildPutAwayRows(BankMessages messages) {
    final kinds = messages.putAway;
    if (kinds.isEmpty) return const [];
    final isOpen = _showsPutAway ??
        // Where the payments are, when it was a slip.
        (_stage == _Stage.pickOne || _stage == _Stage.allPutAway);
    return [
      const SizedBox(height: 10),
      TeachFoldRow(
        icon: AppIcons.remove_circle_outline,
        title: kinds.length == 1
            ? context.l10nText('Not payments · 1 type')
            : context.l10nFilled(
                'Not payments · {count} types',
                {'count': kinds.length},
              ),
        isOpen: isOpen,
        onTap: () => setState(() => _showsPutAway = !isOpen),
      ),
      if (isOpen) ...[
        const SizedBox(height: 8),
        for (final (kind, count) in kinds)
          TeachTile(
            words: _wordsOf(_countText(count), kind.label, isGrey: true),
            action: TeachPill(
              label: context.l10nText('Ask me again'),
              filled: false,
              onTap: () => _askAgain(kind),
            ),
            isActionWide: true,
          ),
      ],
    ];
  }

  List<Widget> _buildRows(
    List<MessageRow> rows, {
    required bool showsAll,
    required VoidCallback onShowAll,
  }) {
    final shown = showsAll ? rows : rows.take(_few).toList();
    return [
      for (final row in shown) _buildRow(row),
      if (shown.length < rows.length)
        Center(
          child: TextButton(
            onPressed: () {
              // The second of two quick taps lands on a row that has just
              // come up here.
              if (!_rowTaps.isSecond('row')) onShowAll();
            },
            child: Text(
              context.l10nFilled(
                'Show {count} more',
                {'count': rows.length - shown.length},
              ),
            ),
          ),
        ),
    ];
  }

  Widget _buildRow(MessageRow row, {bool isToPick = false}) {
    final isRead =
        row.kind == MessageRowKind.taught || row.kind == MessageRowKind.builtIn;
    final count = row.kind != MessageRowKind.leftOver
        ? _countText(row.count)
        : row.count == 1
            ? context.l10nText('1 message, worded differently')
            : context.l10nFilled(
                '{count} messages, worded differently',
                {'count': row.count},
              );
    void ask() {
      if (!_rowTaps.isSecond('row')) _ask(_messages!.roundAbout(row));
    }

    return TeachTile(
      onTap: row.kind == MessageRowKind.builtIn ? null : ask,
      words: [
        ..._wordsOf(count, row.newest.body),
        if (row.kind == MessageRowKind.builtIn) ...[
          const SizedBox(height: 4),
          Text(
            context.l10nText('Totals reads these by itself'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary(context),
            ),
          ),
        ],
      ],
      action: isRead || isToPick
          ? null
          : TeachPill(
              label: context.l10nText('Teach'),
              filled: false,
              onTap: ask,
            ),
      mark: isRead
          ? Icon(
              AppIcons.check_circle_rounded,
              size: 20,
              color: AppColors.incomeSuccess,
              semanticLabel: context.l10nText('Already read'),
            )
          : isToPick
              ? Icon(
                  AppIcons.chevron_right_rounded,
                  size: 18,
                  color: AppColors.textSecondary(context),
                )
              : null,
    );
  }

  String _countText(int count) => count == 1
      ? context.l10nText('1 message')
      : context.l10nFilled('{count} messages', {'count': count});

  /// How many messages there are, and the start of the newest one, with its
  /// real numbers: that is how people know their messages.
  List<Widget> _wordsOf(String count, String body, {bool isGrey = false}) => [
        Text(
          count,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.textSecondary(context),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          smsOnOneLine(body),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            height: 1.35,
            fontWeight: FontWeight.w600,
            color: isGrey
                ? AppColors.textSecondary(context)
                : AppColors.textPrimary(context),
          ),
        ),
      ];

  // ── The card at the top ───────────────────────────────────────────────

  Widget _buildCard(_Stage stage, BankMessages messages) {
    final (title, text) = _says(stage, messages);
    final isOneThing = stage == _Stage.oneStepLeft;
    final align = isOneThing ? TextAlign.center : TextAlign.start;
    final words = Column(
      key: ValueKey((title, text)),
      crossAxisAlignment:
          isOneThing ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(
          title,
          textAlign: align,
          style: TextStyle(
            fontSize: isOneThing ? 22 : 16,
            height: 1.3,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary(context),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          text,
          textAlign: align,
          style: TextStyle(
            fontSize: isOneThing ? 14 : 13,
            height: 1.4,
            color: AppColors.textSecondary(context),
          ),
        ),
        if (stage == _Stage.adding) _ImportProgress(bankId: _bankId),
      ],
    );
    final logo = TeachBankAvatar(
      bank: widget.bank,
      label: widget.bank.name,
      size: isOneThing ? 60 : 44,
    );
    return Semantics(
      liveRegion: true,
      child: TeachCard(
        padding: isOneThing
            ? const EdgeInsets.fromLTRB(20, 26, 20, 26)
            : const EdgeInsets.all(16),
        child: isOneThing
            ? SizedBox(
                width: double.infinity,
                child: Column(
                  children: [logo, const SizedBox(height: 16), words],
                ),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  logo,
                  const SizedBox(width: 14),
                  Expanded(
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topLeft,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        layoutBuilder: (current, previous) => Stack(
                          children: [
                            // On its way out, it doesn't count for the size.
                            for (final child in previous)
                              Positioned(left: 0, right: 0, child: child),
                            if (current != null) current,
                          ],
                        ),
                        child: words,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  (String, String) _says(_Stage stage, BankMessages messages) {
    final read = messages.readCount;
    final total = messages.total;
    switch (stage) {
      case _Stage.adding:
        return (
          context.l10nText('Adding your payments…'),
          context.l10nText('You can leave this page.'),
        );
      case _Stage.oneStepLeft:
        return (
          context.l10nText('One step left'),
          context.l10nFilled(
            'Add your {bank} account to see your payments.',
            {'bank': bankInSentence(context, widget.bank)},
          ),
        );
      case _Stage.cantRead:
        return total == 1
            ? (
                context.l10nText("Totals can't read this payment message yet."),
                context.l10nText(
                  'Answer a few questions about it. Then Totals can read others like it.',
                ),
              )
            : (
                context.l10nFilled(
                  "Totals can't read these {count} payment messages yet.",
                  {'count': total},
                ),
                context.l10nText(
                  'Answer a few questions about one of them. Then Totals can read most others like it.',
                ),
              );
      case _Stage.pickOne:
        return (
          context.l10nText('Which of these is about a payment?'),
          context.l10nText('Tap a message where money came in or went out.'),
        );
      case _Stage.allPutAway:
        return (
          context.l10nText("You said these aren't payments."),
          context.l10nText(
            'If one of them is a payment after all, tap “Ask me again”.',
          ),
        );
      case _Stage.reads:
        return (_whatIsRead(read, total, messages), _whatNow(messages));
    }
  }

  String _whatIsRead(int read, int total, BankMessages messages) {
    if (total == 0) {
      return context.l10nText('Totals can read messages from this bank.');
    }
    if (read < total) {
      return context.l10nFilled(
        'Totals can read {read} of {total} payment messages.',
        {'read': read, 'total': total},
      );
    }
    // "All" would be too much to say when there can be payments among the
    // other messages.
    if (!messages.recognizesPayments && messages.others.isNotEmpty) {
      return total == 1
          ? context.l10nText('Totals can read 1 payment message.')
          : context.l10nFilled(
              'Totals can read {total} payment messages.',
              {'total': total},
            );
    }
    return total == 1
        ? context.l10nText('Totals can read the only payment message so far.')
        : context.l10nFilled(
            'Totals can read all {total} payment messages.',
            {'total': total},
          );
  }

  String _whatNow(BankMessages messages) {
    if (_imports.isRunning(_bankId)) {
      return context.l10nText('Adding your payments…');
    }
    // Payments only come in for the profile in use, and nothing asks either.
    if (_hasAccount && !_hasAccountHere) {
      return context.l10nText(
        'Its account is in another profile. New payments are added while that one is in use.',
      );
    }
    final asks = _asksAboutUnread && messages.recognizesPayments;
    if (messages.unreadCount > 0) {
      return asks
          ? context.l10nText(
              "You can stop here. When a message comes that Totals can't read, it asks you.",
            )
          : context.l10nText('You can stop here.');
    }
    if (!messages.recognizesPayments && messages.others.isNotEmpty) {
      return context.l10nText(
        'New ones are added by themselves. If another message below is about a payment too, tap it.',
      );
    }
    return asks
        ? context.l10nText(
            "New ones are added by themselves. If Totals can't read one, it asks you.",
          )
        : context.l10nText('New ones are added by themselves.');
  }
}

/// How far the first import of the account is.
class _ImportProgress extends StatelessWidget {
  const _ImportProgress({required this.bankId});

  final int bankId;

  @override
  Widget build(BuildContext context) {
    final status = AccountSyncStatusService.instance;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: ListenableBuilder(
          listenable: status,
          builder: (context, _) => TweenAnimationBuilder<double>(
            tween: Tween(end: status.getSyncProgressForBank(bankId) ?? 0),
            duration: const Duration(milliseconds: 300),
            builder: (context, value, _) => LinearProgressIndicator(
              value: value,
              minHeight: 4,
              color: AppColors.accent(context),
              backgroundColor: AppColors.mutedFill(context),
            ),
          ),
        ),
      ),
    );
  }
}
