import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// Every message of one type, with what Totals would save from each. Pops
/// with `true` once it's saved.
class TeachCheckPage extends StatefulWidget {
  const TeachCheckPage({
    super.key,
    required this.source,
    required this.bank,
    required this.example,
    required this.groupMessages,
    required this.result,
    required this.isCredit,
  });

  final TeachSource source;
  final Bank bank;
  final InboxSms example;

  /// The example and the other messages of its kind.
  final List<InboxSms> groupMessages;
  final SmsTemplateBuildResult result;
  final bool isCredit;

  @override
  State<TeachCheckPage> createState() => _TeachCheckPageState();
}

class _TeachCheckPageState extends State<TeachCheckPage> {
  static const int _maxPreviews = 25;
  static const int _maxUnread = 5;

  final NumberFormat _amountFormat = NumberFormat('#,##0.00');
  final List<PatternMatchPreview> _read = [];
  final List<InboxSms> _unread = [];
  int _otherReads = 0;
  bool _saving = false;
  bool _showPattern = false;

  @override
  void initState() {
    super.initState();
    final regex = SmsTemplateBuilder.compile(widget.result.regex);
    for (final sms in widget.groupMessages) {
      final preview = CustomPatternService.preview(regex, sms);
      if (preview == null) {
        _unread.add(sms);
      } else {
        _read.add(preview);
      }
    }
    final groupBodies = {for (final sms in widget.groupMessages) sms.body};
    for (final sms in widget.source.messages) {
      if (groupBodies.contains(sms.body)) continue;
      if (CustomPatternService.preview(regex, sms) != null) _otherReads++;
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await CustomPatternService.instance.savePattern(
        source: widget.source,
        bank: widget.bank,
        result: widget.result,
        isCredit: widget.isCredit,
        exampleBody: widget.example.body.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${context.l10nTextRead("Couldn't save")}: $error',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _copyPattern() async {
    await Clipboard.setData(ClipboardData(text: widget.result.regex));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(context.l10nTextRead('Pattern copied')),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.groupMessages.length;
    final bankName = context.l10nText(widget.bank.name);

    return Scaffold(
      backgroundColor: AppColors.background(context),
      appBar: teachAppBar(context, context.l10nText('Every message')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              children: [
                _buildScore(total),
                if (_otherReads > 0) ...[
                  const SizedBox(height: 10),
                  _buildNote(
                    AppIcons.info_outline_rounded,
                    '${context.l10nText('It also reads')} $_otherReads '
                    '${context.l10nText('other messages from')} $bankName. '
                    '${context.l10nText('They will be saved as')} '
                    '${widget.isCredit ? context.l10nText('money in') : context.l10nText('money out')}.',
                  ),
                ],
                TeachSectionLabel(context.l10nText('What Totals will save')),
                _buildPreviews(),
                if (_unread.isNotEmpty) ...[
                  TeachSectionLabel(context.l10nText('Not read yet')),
                  _buildUnread(),
                ],
                const SizedBox(height: 8),
                _buildPatternDetails(),
              ],
            ),
          ),
          _buildBottomBar(),
        ],
      ),
    );
  }

  Widget _buildScore(int total) {
    final share = total == 0 ? 0.0 : _read.length / total;
    final allRead = _read.length == total;
    return TeachCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${_read.length}',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary(context),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${context.l10nText('of')} $total '
                  '${context.l10nText('messages of this kind read')}',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.textSecondary(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: share,
              minHeight: 6,
              color: allRead ? AppColors.incomeSuccess : AppColors.amber,
              backgroundColor: AppColors.mutedFill(context),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            allRead
                ? context.l10nText(
                    'Every message like this one is read. Check a few below, then save.',
                  )
                : context.l10nText(
                    'Some messages are worded differently. Save this, then teach those next.',
                  ),
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: AppColors.textSecondary(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNote(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.accent(context).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.accent(context).withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.accent(context)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: AppColors.textPrimary(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviews() {
    if (_read.isEmpty) {
      return TeachCard(
        child: Text(
          context.l10nText(
            "The pattern didn't read any message. Go back and check what you picked.",
          ),
          style: TextStyle(
            fontSize: 13,
            color: AppColors.textSecondary(context),
          ),
        ),
      );
    }
    final shown = _read.take(_maxPreviews).toList();
    return TeachCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0)
              Divider(height: 1, color: AppColors.borderColor(context)),
            _buildPreviewRow(shown[i]),
          ],
          if (_read.length > shown.length)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '+${_read.length - shown.length} ${context.l10nText('more')}',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textTertiary(context),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPreviewRow(PatternMatchPreview preview) {
    final date = preview.message.date;
    final details = [
      if (date != null) DateFormat('MMM d, y').format(date),
      if (preview.fee != null)
        '${context.l10nText('Fee')} ${_amountFormat.format(preview.fee)}',
      if (preview.vat != null)
        '${context.l10nText('VAT')} ${_amountFormat.format(preview.vat)}',
      if (preview.balance != null)
        '${context.l10nText('Balance')} ${preview.balance}',
      if (preview.account != null) preview.account!,
    ].join(' · ');
    final amount = _amountFormat.format(preview.amount);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  preview.counterparty ??
                      (widget.isCredit
                          ? context.l10nText('Money in')
                          : context.l10nText('Money out')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary(context),
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textTertiary(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            widget.isCredit ? '+$amount' : '−$amount',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: widget.isCredit
                  ? AppColors.incomeSuccess
                  : AppColors.textPrimary(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnread() {
    final shown = _unread.take(_maxUnread).toList();
    return TeachCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0)
              Divider(height: 1, color: AppColors.borderColor(context)),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                SmsMessageGrouper.outline(shown[i].body, maxLength: 140),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: AppColors.textSecondary(context),
                ),
              ),
            ),
          ],
          if (_unread.length > shown.length)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Text(
                '+${_unread.length - shown.length} ${context.l10nText('more')}',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textTertiary(context),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPatternDetails() {
    return TeachCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _showPattern = !_showPattern),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    AppIcons.code_rounded,
                    size: 18,
                    color: AppColors.textSecondary(context),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.l10nText('Show the pattern (for experts)'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary(context),
                      ),
                    ),
                  ),
                  Icon(
                    _showPattern
                        ? AppIcons.keyboard_arrow_up
                        : AppIcons.keyboard_arrow_down,
                    size: 18,
                    color: AppColors.textTertiary(context),
                  ),
                ],
              ),
            ),
          ),
          if (_showPattern)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.result.skeleton,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SelectableText(
                    widget.result.regex,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      fontFamily: 'monospace',
                      color: AppColors.textSecondary(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: _copyPattern,
                    icon: const Icon(AppIcons.copy, size: 16),
                    label: Text(context.l10nText('Copy')),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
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
              Expanded(
                child: OutlinedButton(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  style: teachSecondaryButtonStyle(context),
                  child: Text(context.l10nText('Back')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  onPressed: _saving || _read.isEmpty ? null : _save,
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
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
