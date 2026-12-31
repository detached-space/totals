import 'dart:async';

import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/custom_patterns_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_bank_flow.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/unread_payments_service.dart';

/// Teach a bank: the payments that are missing, the banks in the inbox that
/// Totals can't read yet, everyone else who sends SMS behind one row, and the
/// banks the user taught.
class TeachSenderPickerPage extends StatefulWidget {
  const TeachSenderPickerPage({super.key, this.returnBankOnFinish = false});

  /// Opened from the Add Account form: pops with the id of the bank to add
  /// an account for.
  final bool returnBankOnFinish;

  @override
  State<TeachSenderPickerPage> createState() => _TeachSenderPickerPageState();
}

class _TeachSenderPickerPageState extends State<TeachSenderPickerPage> {
  final CustomPatternService _service = CustomPatternService.instance;
  final PaymentsImportTracker _imports = PaymentsImportTracker.instance;
  final ScrollController _scroll = ScrollController();

  /// Null until the inbox was read once. After that the list stays on screen
  /// while it's read again, so nobody loses their place.
  _Senders? _senders;
  bool _hasFailed = false;

  /// Goes up with each time the list is made again: an earlier one that is
  /// done later has nothing to say.
  int _run = 0;

  /// A tap on a bank is being followed up: more taps do nothing.
  bool _isOpening = false;

  /// Null until the user opens or closes it.
  bool? _showsOthers;
  bool _showsSupported = false;

  /// The banks whose page was left while their payments were coming in.
  final Set<int> _importing = <int>{};

  @override
  void initState() {
    super.initState();
    _imports.addListener(_followImports);
    _service.changes.addListener(_followChanges);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _imports.removeListener(_followImports);
    _service.changes.removeListener(_followChanges);
    _scroll.dispose();
    super.dispose();
  }

  bool get _isInFront => ModalRoute.of(context)?.isCurrent ?? true;

  /// "Undo" on a note outlives the page it was given on.
  void _followChanges() {
    if (mounted && _senders != null && _isInFront) unawaited(_refresh());
  }

  Future<void> _refresh({bool force = false}) async {
    final run = ++_run;
    void show(_Senders senders) {
      if (!mounted || run != _run) return;
      final before = _senders;
      setState(() {
        _senders = senders;
        _hasFailed = false;
      });
      // A bank that was just taught has moved to the top, with what's left to
      // do about it.
      if (before != null &&
          senders.oneStepLeft.any((row) => !before.isLeft(row.bank!.id)) &&
          _scroll.hasClients) {
        _scroll.jumpTo(0);
      }
    }

    try {
      final before = _senders;
      if (before != null && !force && !_service.hasSources) {
        // Reading the inbox takes a moment. What was just taught doesn't
        // have to wait for it.
        show(await _sort(await _service.sortAgain(before.sources)));
      }
      show(await _sort(await _service.loadSources(force: force)));
    } catch (error) {
      debugPrint('debug: Inbox not read: ${error.runtimeType}');
      if (mounted && _senders == null) setState(() => _hasFailed = true);
    }
  }

  Future<_Senders> _sort(List<TeachSource> sources) => _Senders.of(
        sources,
        // Who is adding an account is looking for another bank.
        withMissed: !widget.returnBankOnFinish,
      );

  void _followImports() {
    if (!mounted) return;
    // The rows say whose payments are coming in.
    setState(() {});
    // With a bank's page on top, that has the note.
    if (!_isInFront) return;
    for (final bankId in [..._importing]) {
      if (_imports.isRunning(bankId)) continue;
      _importing.remove(bankId);
      final result = _imports.takeResult(bankId);
      if (result == null) continue;
      final note = paymentsNote(context, result, afterSave: false);
      if (note != null) showTeachNote(context, note);
    }
  }

  Future<void> _open(_SenderRow row, {bool addAccountNow = false}) async {
    if (_isOpening) return;
    final bank = row.bank;
    if (addAccountNow && widget.returnBankOnFinish && bank != null) {
      _isOpening = true;
      Navigator.of(context).pop(bank.id);
      return;
    }
    await _follow(
      bank,
      () => openTeachBank(
        context,
        row.source,
        addAccountNow: addAccountNow,
        fromAddAccount: widget.returnBankOnFinish,
      ),
    );
  }

  /// Goes where [open] leads, and brings the list up to date after that.
  Future<void> _follow(Bank? bank, Future<int?> Function() open) async {
    if (_isOpening) return;
    _isOpening = true;
    final int? bankId;
    try {
      bankId = await open();
    } finally {
      _isOpening = false;
    }
    if (!mounted) return;
    if (bankId != null && widget.returnBankOnFinish) {
      Navigator.of(context).pop(bankId);
      return;
    }
    final left = bankId ?? bank?.id;
    if (left != null && _imports.isRunning(left)) _importing.add(left);
    await _refresh();
  }

  Future<void> _openTaught() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const CustomPatternsPage()),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final senders = _senders;
    return Scaffold(
      backgroundColor: AppColors.background(context),
      appBar: teachAppBar(context, context.l10nText('Teach a bank')),
      body: senders != null
          ? _buildList(senders)
          : _hasFailed
              ? TeachMessageState(
                  icon: AppIcons.sms_outlined,
                  title: context.l10nText("Couldn't read your SMS"),
                  message: context.l10nText(
                    'Make sure Totals is allowed to read SMS, then try again.',
                  ),
                  actionLabel: context.l10nText('Try again'),
                  onAction: () {
                    setState(() => _hasFailed = false);
                    unawaited(_refresh(force: true));
                  },
                )
              : const TeachLateSpinner(),
    );
  }

  Widget _buildList(_Senders senders) {
    final isNew = senders.oneStepLeft.isEmpty && senders.taught.isEmpty;
    // Someone new whose bank isn't found has to look for it.
    final showsOthers = _showsOthers ??
        (isNew && senders.unread.isEmpty && senders.missed.isEmpty);
    return RefreshIndicator(
      onRefresh: () => _refresh(force: true),
      child: ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          // Clear of the phone's own bar.
          24 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        children: [
          if (isNew)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                context.l10nText(
                  'Pick your bank and answer a few questions about one of its messages. It all happens on your phone. Nothing is sent to us.',
                ),
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: AppColors.textSecondary(context),
                ),
              ),
            ),
          if (senders.oneStepLeft.isNotEmpty) ...[
            TeachSectionLabel(context.l10nText('One step left')),
            for (final row in senders.oneStepLeft)
              _buildTile(
                row,
                subtitle: context.l10nText(
                  'Add your account to see its payments',
                ),
                action: TeachPill(
                  label: context.l10nText('Add Account'),
                  onTap: () => _open(row, addAccountNow: true),
                ),
                isActionWide: true,
              ),
          ],
          if (senders.missed.isNotEmpty) ...[
            TeachSectionLabel(
              context.l10nText("Messages Totals can't read yet"),
            ),
            for (final missed in senders.missed)
              MissedPaymentsTile(
                missed: missed,
                onTap: () => _follow(
                  missed.bank,
                  () => openMissedPayments(context, missed),
                ),
              ),
          ],
          if (senders.unread.isNotEmpty || senders.missed.isEmpty)
            TeachSectionLabel(context.l10nText("Banks Totals can't read yet")),
          if (senders.unread.isEmpty && senders.missed.isEmpty)
            _buildPlainText(
              context.l10nText('No new bank found in your SMS.'),
            )
          else
            for (final row in senders.unread)
              _buildTile(
                row,
                subtitle: _countText(row, isTwice: senders.isTwice(row)),
                action: TeachPill(
                  label: context.l10nText('Teach'),
                  onTap: () => _open(row),
                ),
              ),
          const SizedBox(height: 12),
          TeachFoldRow(
            title: context.l10nText("Don't see your bank?"),
            subtitle: context.l10nText('Show other senders'),
            isOpen: showsOthers,
            onTap: () => setState(() => _showsOthers = !showsOthers),
          ),
          if (showsOthers) ..._buildOthers(senders.others),
          if (senders.taught.isNotEmpty) ...[
            TeachSectionLabel(context.l10nText('Taught by you')),
            for (final row in senders.taught)
              _buildTile(
                row,
                subtitle: _imports.isRunning(row.bank!.id)
                    ? context.l10nText('Adding your payments…')
                    : senders.hasAccountHere(row.bank!.id)
                        ? context
                            .l10nText('New payments are added by themselves')
                        : context.l10nText('Its account is in another profile'),
              ),
          ],
          if (senders.supported.isNotEmpty) ...[
            const SizedBox(height: 8),
            TeachFoldRow(
              icon: AppIcons.check_circle_rounded,
              iconColor: AppColors.incomeSuccess,
              title: context.l10nFilled(
                'Totals already reads {count} of your banks',
                {'count': senders.supported.length},
              ),
              isOpen: _showsSupported,
              onTap: () => setState(() => _showsSupported = !_showsSupported),
            ),
            if (_showsSupported) ...[
              const SizedBox(height: 8),
              for (final row in senders.supported)
                _buildTile(
                  row,
                  subtitle: context.l10nText('Teach a message it misses'),
                ),
            ],
          ],
          if (senders.hasTaught) ...[
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: _openTaught,
                child: Text(context.l10nText("What you've taught")),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Everyone else who sends SMS. A bank can be among them, so each shows the
  /// start of its newest message to tell it by.
  List<Widget> _buildOthers(List<_SenderRow> others) {
    if (others.isEmpty) {
      return [
        const SizedBox(height: 10),
        _buildPlainText(
          context.l10nText(
            'Totals needs at least one payment SMS from your bank on this phone.',
          ),
        ),
      ];
    }
    return [
      const SizedBox(height: 10),
      _buildPlainText(
        context.l10nText('Some banks send from a short number.'),
      ),
      for (final row in others)
        _buildTile(
          row,
          subtitle: smsOnOneLine(row.source.messages.first.body),
          action: TeachPill(
            label: context.l10nText('Teach'),
            filled: false,
            onTap: () => _open(row),
          ),
        ),
      const SizedBox(height: 6),
      _buildPlainText(
        context.l10nText(
          'Not here either? Totals needs at least one payment SMS from your bank on this phone.',
        ),
      ),
    ];
  }

  Widget _buildPlainText(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppColors.textSecondary(context),
          ),
        ),
      );

  Widget _buildTile(
    _SenderRow row, {
    required String subtitle,
    Widget? action,
    bool isActionWide = false,
  }) {
    final bank = row.bank;
    final title =
        bank == null ? row.source.address : context.l10nText(bank.name);
    return TeachTile(
      onTap: () => _open(row),
      leading: TeachBankAvatar(
        bank: bank,
        label: bank?.name ?? row.source.address,
        size: 44,
      ),
      words: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary(context),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            height: 1.35,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary(context),
          ),
        ),
      ],
      action: action,
      isActionWide: isActionWide,
      mark: action != null
          ? null
          : Icon(
              AppIcons.chevron_right_rounded,
              size: 18,
              color: AppColors.textSecondary(context),
            ),
    );
  }

  String _countText(_SenderRow row, {required bool isTwice}) {
    final count = paymentMessages(context, row.source.transactionLikeCount);
    return isTwice ? '${row.source.address} · $count' : count;
  }
}

/// A sender in the list, with the bank it shows as.
class _SenderRow {
  const _SenderRow(this.source, this.bank);

  final TeachSource source;

  /// Null when it isn't known.
  final Bank? bank;
}

/// Everyone in the inbox, sorted into the parts of the list.
class _Senders {
  _Senders._(
    this.sources, {
    required this.missed,
    required this.hasTaught,
    required Set<int> withAccountHere,
  }) : _withAccountHere = withAccountHere;

  final List<TeachSource> sources;

  /// The banks this profile has an account at.
  final Set<int> _withAccountHere;

  /// The banks Totals reads, but not all of their payments. They aren't in
  /// [taught] or [supported] then.
  final List<MissedPayments> missed;

  /// Taught, but there is no account to see the payments in.
  final List<_SenderRow> oneStepLeft = <_SenderRow>[];

  /// Taught, with an account.
  final List<_SenderRow> taught = <_SenderRow>[];

  /// Most likely banks with payments that Totals can't read yet.
  final List<_SenderRow> unread = <_SenderRow>[];

  /// Banks Totals reads by itself.
  final List<_SenderRow> supported = <_SenderRow>[];

  /// Everyone else, private numbers last. First the ones that are named like
  /// a bank but never wrote about a payment, as far as Totals can tell. Most
  /// only send adverts, "telebirr" to everyone, but a payment can be worded
  /// in a way Totals doesn't recognize.
  final List<_SenderRow> others = <_SenderRow>[];

  /// Whether there is anything on the page with what was taught.
  final bool hasTaught;

  bool isLeft(int bankId) => oneStepLeft.any((row) => row.bank!.id == bankId);

  bool hasAccountHere(int bankId) => _withAccountHere.contains(bankId);

  /// Whether another row shows the same bank, for one that writes from two
  /// different names.
  bool isTwice(_SenderRow row) {
    final bankId = row.bank?.id;
    return bankId != null &&
        unread.where((other) => other.bank?.id == bankId).length > 1;
  }

  static Future<_Senders> of(
    List<TeachSource> sources, {
    required bool withMissed,
  }) async {
    final service = CustomPatternService.instance;
    final accountsHere = AccountRepository().getAccounts();
    final looksForMissed = withMissed
        ? UnreadPaymentsService.missed(sources)
        : Future.value(const <MissedPayments>[]);
    final patterns = await service.customPatterns();
    final catalog = await service.catalogBanks();
    // In any profile: a bank whose payments are in the other one isn't "one
    // step" from anything here.
    final withAccount = await AccountRepository().bankIdsOfAllProfiles();
    final missed = await looksForMissed;
    final senders = _Senders._(
      sources,
      missed: missed,
      hasTaught: patterns.isNotEmpty || !(await service.ignoredKinds()).isEmpty,
      withAccountHere: {for (final account in await accountsHere) account.bank},
    );

    final incomplete = {for (final one in missed) one.bank.id};
    final taughtSenders = {
      for (final pattern in patterns)
        if (!incomplete.contains(pattern.bankId))
          pattern.bankId: pattern.senderId,
    };
    void addTaught(TeachSource source, Bank bank) =>
        (withAccount.contains(bank.id) ? senders.taught : senders.oneStepLeft)
            .add(_SenderRow(source, bank));

    for (final source in sources) {
      final bank = source.bank;
      if (bank != null && incomplete.contains(bank.id)) continue;
      if (bank != null && taughtSenders.remove(bank.id) != null) {
        addTaught(source, bank);
      } else if (bank != null && source.patternCount > 0) {
        senders.supported.add(_SenderRow(source, bank));
      } else if (!source.isLikelyBank || source.transactionLikeCount == 0) {
        senders.others.add(_SenderRow(source, null));
      } else {
        senders.unread.add(
          _SenderRow(
            source,
            bank ?? CustomPatternService.namedBank(source.address, catalog),
          ),
        );
      }
    }
    // Taught, and none of their messages are on this phone anymore.
    for (final MapEntry(key: bankId, value: sender) in taughtSenders.entries) {
      final bank = catalog.where((bank) => bank.id == bankId).firstOrNull;
      if (bank == null) continue;
      addTaught(
        TeachSource(
          key: 'bank:$bankId',
          bank: bank,
          address: sender,
          messages: const [],
          transactionLikeCount: 0,
          patternCount: 1,
        ),
        bank,
      );
    }
    return senders;
  }
}
