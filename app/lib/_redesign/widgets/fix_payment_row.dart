import 'package:totals/constants/custom_patterns.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_bank_flow.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_sms_sheet.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/_redesign/widgets/settled_bottom_sheet.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/joined_sms.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/transaction_sms_source_service.dart';
import 'package:totals/utils/sms_transaction_source.dart';

/// "Something wrong? Fix it", under the SMS of a payment that was read with
/// the user's own answers. It asks the questions about this SMS again, and
/// the new answers correct every payment of its type.
///
/// The bank can have sent a second SMS about the payment, and the name or the
/// fees are from that one then. It's asked about when the user's answers read
/// it, also when Totals reads the payment's own SMS by itself.
///
/// Shows nothing for a payment Totals reads by itself: there's no answer to
/// correct.
class FixPaymentRow extends StatefulWidget {
  const FixPaymentRow({
    super.key,
    required this.transaction,
    required this.sms,
    required this.provider,
    required this.valueWidth,
    required this.onFixed,
    required this.onBusy,
  });

  final Transaction transaction;
  final TransactionSourceSms sms;
  final TransactionProvider provider;

  /// How wide the values of the rows around it are, to line up with them.
  final double valueWidth;

  /// The payment, as it is after new answers. It can be another one: what the
  /// user looked at came from the bank's second SMS about it.
  final ValueChanged<Transaction> onFixed;

  /// Whether this is at work. Nothing else on the page may take a tap then: it
  /// would write the payment back as it was before. Also said when this row is
  /// gone by then.
  final ValueChanged<bool> onBusy;

  @override
  State<FixPaymentRow> createState() => _FixPaymentRowState();
}

class _FixPaymentRowState extends State<FixPaymentRow> {
  final CustomPatternService _service = CustomPatternService.instance;
  bool _isBusy = false;

  /// Whether the user's own answers read the payment's own SMS.
  bool _isOwnTaught = false;

  /// The second SMS about the payment, at a bank the user taught something.
  JoinedSms? _second;

  bool get _canFix => _isOwnTaught || _second != null;

  /// What the last answers did, in place of the question.
  String? _note;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(FixPaymentRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sms.transactionReference != oldWidget.sms.transactionReference) {
      unawaited(_load());
    }
  }

  /// Whether the payment's page isn't being closed. It's still there while it
  /// slides away.
  bool get _isOpen => mounted && (ModalRoute.of(context)?.isActive ?? true);

  Future<void> _load() async {
    if (!CustomPatternConstants.enabled) return;
    final bankId = widget.transaction.bankId;
    if (bankId == null) return;
    try {
      final isOwnTaught = await _service.isReadByOwnAnswers(
        bankId: bankId,
        body: widget.sms.body,
      );
      final second = await _service.hasOwnAnswers(bankId)
          ? await JoinedSmsRepository().secondSmsOf(widget.transaction)
          : null;
      if (!mounted) return;
      setState(() {
        _isOwnTaught = isOwnTaught;
        _second = second;
      });
    } catch (_) {
      // Without it, the payment can still be deleted or edited here.
    }
  }

  /// The SMS with the answers that are wrong. Null when nobody can say which
  /// one that is, or when there is nothing to correct.
  Future<InboxSms?> _smsToFix(int bankId) async {
    final own = InboxSms(
      address: widget.sms.senderAddress ?? '',
      body: widget.sms.body,
      date: widget.sms.receivedAt,
    );
    final joined = _second;
    if (joined == null) return own;
    // It takes a look at the phone's messages, so only now.
    InboxSms? second;
    try {
      second = await _service.findOnPhone(joined);
    } catch (_) {
      // The phone gives none. Totals kept the text of the first one.
      if (!_isOwnTaught) rethrow;
    }
    final isSecondTaught = second != null &&
        await _service.isReadByOwnAnswers(bankId: bankId, body: second.body);
    if (!mounted || !_isOpen) return null;
    if (_isOwnTaught && isSecondTaught) {
      return showSettledBottomSheet<InboxSms>(
        context: context,
        builder: (_) => WhichSmsSheet(messages: [own, second!]),
      );
    }
    if (_isOwnTaught) return own;
    if (isSecondTaught) return second;
    setState(
      () => _note = context.l10nTextRead(
        second == null
            ? "Totals can't find the second SMS about this payment."
            : 'Totals reads these by itself',
      ),
    );
    return null;
  }

  Future<void> _fix() async {
    final bankId = widget.transaction.bankId;
    if (bankId == null || _isBusy) return;
    final onBusy = widget.onBusy;
    setState(() {
      _isBusy = true;
      _note = null;
    });
    onBusy(true);
    try {
      final sms = await _smsToFix(bankId);
      if (sms == null || !mounted) return;
      final question = await _service.questionAbout(
        bankId: bankId,
        address: sms.address,
        body: sms.body,
        date: sms.date,
      );
      if (question == null || !mounted || !_isOpen) return;
      // Taught at another bank since. Answers given here would take the sender
      // away from that one again.
      if (question.source.bank case final other? when other.id != bankId) {
        setState(
          () => _note = context.l10nFilledRead(
            SmsTransactionSource.isSameText(sms.body, widget.sms.body)
                ? 'This SMS belongs to {bank} now, so you can delete this '
                    'payment.'
                : 'The second SMS about this payment belongs to {bank} now.',
            {'bank': bankInSentenceRead(context, other)},
          ),
        );
        return;
      }
      final result = await Navigator.of(context).push<TeachMessageResult>(
        MaterialPageRoute(
          builder: (_) => TeachMessagePage(
            source: question.source,
            bank: question.bank,
            example: question.example,
            siblings: question.siblings,
            unreadElsewhere: question.unreadElsewhere,
          ),
        ),
      );
      switch (result) {
        case null:
          return;
        case TeachNotAPayment():
          await _stopReading(question);
        case TeachSaved(:final saved):
          final done = await TaughtHistoryService.instance.bringIn(
            bankId: bankId,
            saved: [saved.pattern],
            replaced: saved.replaced,
          );
          final isShown = await _showPaymentAsItIs();
          if (!mounted || !_isOpen) return;
          final note = paymentsNote(context, done, afterSave: true)!;
          if (isShown) {
            setState(() => _note = note);
            return;
          }
          // The user had typed it in by hand too, and that one stays.
          showTeachNote(context, note);
          Navigator.of(context).pop();
      }
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _note = context.l10nTextRead("Couldn't do that. Try again."),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
      onBusy(false);
    }
  }

  /// Read right, it can turn out to be a payment that was there already: then
  /// that one is shown. Returns whether there is one to show.
  Future<bool> _showPaymentAsItIs() async {
    final provider = widget.provider;
    await provider.loadData();
    final now = provider.transactionByReference(widget.transaction.reference) ??
        provider.transactionByReference(
          await JoinedSmsRepository().joinedTo(widget.transaction),
        );
    if (mounted && now != null) widget.onFixed(now);
    return now != null;
  }

  /// "No money came in or went out": the answers that read it have to go too,
  /// or the next message like it comes in again.
  Future<void> _stopReading(TeachQuestion question) async {
    if (!mounted || !await askToStopReading(context)) return;
    await _service.stopReading(
      bankId: question.bank.id,
      source: question.source,
      example: question.example,
    );
    if (!mounted) return;
    setState(() => _note = context.l10nTextRead(stoppedReading));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: CustomPatternConstants.teaching,
        builder: (context, _) => _buildFix(context),
      );

  Widget _buildFix(BuildContext context) {
    if (!CustomPatternConstants.enabled || !_canFix) {
      return const SizedBox.shrink();
    }
    final style = Theme.of(context).textTheme.bodyMedium;
    final note = _note;
    return InkWell(
      onTap: _isBusy ? null : _fix,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppColors.borderColor(context)),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                note ?? context.l10nText('Something wrong?'),
                style: style?.copyWith(color: AppColors.textSecondary(context)),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: widget.valueWidth,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.l10nText(_isBusy ? 'One moment…' : 'Fix it'),
                      style: style?.copyWith(
                        color: _isBusy
                            ? AppColors.textSecondary(context)
                            : AppColors.accent(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (_isBusy)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(
                      AppIcons.chevron_right_rounded,
                      size: 18,
                      color: AppColors.textSecondary(context),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
