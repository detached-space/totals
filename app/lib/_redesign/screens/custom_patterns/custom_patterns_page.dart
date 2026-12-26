import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/_redesign/widgets/settled_bottom_sheet.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/app_date_format.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';

/// The message types the user taught, by bank, to look at or delete, and the
/// ones they said aren't payments, to ask about again.
class CustomPatternsPage extends StatefulWidget {
  const CustomPatternsPage({super.key});

  @override
  State<CustomPatternsPage> createState() => _CustomPatternsPageState();
}

class _CustomPatternsPageState extends State<CustomPatternsPage> {
  final CustomPatternService _service = CustomPatternService.instance;
  late Future<_PatternsData> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadData();
  }

  Future<_PatternsData> _loadData() async {
    final patterns = await _service.customPatterns();
    final banks = <int, Bank>{
      for (final bank in await _service.catalogBanks()) bank.id: bank,
    };
    final byBank = <int, List<CustomSmsPattern>>{};
    for (final pattern in patterns) {
      byBank.putIfAbsent(pattern.bankId, () => []).add(pattern);
    }
    return _PatternsData(
      byBank: byBank,
      banks: banks,
      notPayments: (await _service.ignoredKinds()).kinds,
    );
  }

  /// Takes back "it's not a payment": Totals asks about messages like
  /// [kind] again.
  Future<void> _askAgain(IgnoredSmsKind kind) async {
    await _service.forgetIgnoredKind(kind);
    if (!mounted) return;
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          content: Text(
            context.l10nTextRead(
              'Totals will ask about messages like this again.',
            ),
          ),
        ),
      );
  }

  Future<void> _reload() async {
    final future = _loadData();
    // A block, not an arrow: an arrow would hand setState the future, which
    // it refuses in debug builds, and the list would stay as it was.
    setState(() {
      _future = future;
    });
    await future;
  }

  Future<void> _delete(CustomSmsPattern pattern) async {
    final confirmed = await showDialog<bool>(
      context: context,
      // It would close with the second of two quick taps.
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.l10nText('Delete this message type?')),
        content: Text(
          dialogContext.l10nText(
            'Totals stops reading new messages like this one. Transactions already saved stay.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.l10nText('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              dialogContext.l10nText('Delete'),
              style: const TextStyle(color: AppColors.red),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _service.deletePattern(pattern);
    if (mounted) await _reload();
  }

  void _showDetails(CustomSmsPattern pattern) {
    showSettledBottomSheet<void>(
      context: context,
      builder: (_) => _PatternDetailsSheet(pattern: pattern),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background(context),
      appBar: teachAppBar(context, context.l10nText("What you've taught")),
      body: FutureBuilder<_PatternsData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data;
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                4,
                16,
                // Clear of the phone's own bar.
                24 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              children: [
                Text(
                  context.l10nText(
                    'Each one shows Totals how to read a type of message from a bank. Delete one to stop reading messages like it.',
                  ),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.textSecondary(context),
                  ),
                ),
                if (snapshot.hasError)
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: Text(
                      context.l10nText('Please go back and try again.'),
                      style: TextStyle(color: AppColors.textSecondary(context)),
                    ),
                  )
                else if (data == null ||
                    (data.byBank.isEmpty && data.notPayments.isEmpty))
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: TeachMessageState(
                      icon: AppIcons.sms_outlined,
                      title: context.l10nText('Nothing taught yet'),
                      message: context.l10nText(
                        'Message types you teach show up here, grouped by bank.',
                      ),
                    ),
                  )
                else ...[
                  for (final entry in data.byBank.entries)
                    ..._buildBankSection(
                      data.banks[entry.key],
                      entry.key,
                      entry.value,
                    ),
                  if (data.notPayments.isNotEmpty)
                    ..._buildNotPaymentsSection(data),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildBankSection(
    Bank? bank,
    int bankId,
    List<CustomSmsPattern> patterns,
  ) {
    final name = bank == null
        ? '${context.l10nText('Bank')} $bankId'
        : context.l10nText(bank.name);
    return [
      TeachSectionLabel(name),
      TeachCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Row(
                children: [
                  TeachBankAvatar(
                    bank: bank,
                    label: bank?.shortName ?? name,
                    size: 32,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      patterns.length == 1
                          ? context.l10nText('1 message type')
                          : context.l10nFilled(
                              '{count} message types',
                              {'count': patterns.length},
                            ),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final pattern in patterns) ...[
              Divider(height: 1, color: AppColors.borderColor(context)),
              _buildPatternRow(pattern),
            ],
          ],
        ),
      ),
    ];
  }

  /// Every type of message the user said isn't a payment, from any bank and
  /// however they said it: while teaching, or with "No" on a notification.
  /// One place to find a "No" that was a slip.
  List<Widget> _buildNotPaymentsSection(_PatternsData data) {
    return [
      TeachSectionLabel(context.l10nText('Not payments')),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Text(
          context.l10nText(
            "You said these aren't payments, so Totals doesn't ask about messages like them. If one is a payment after all, tap Ask me again.",
          ),
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppColors.textSecondary(context),
          ),
        ),
      ),
      for (final kind in data.notPayments) ...[
        _buildNotPaymentTile(
          kind,
          data.banks[IgnoredSmsKinds.bankIdOf(kind.scope)],
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  Widget _buildNotPaymentTile(IgnoredSmsKind kind, Bank? bank) {
    final name = bank == null ? kind.sender : context.l10nText(bank.name);
    return TeachCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        children: [
          TeachBankAvatar(bank: bank, label: bank?.shortName ?? name, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary(context),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  smsOnOneLine(kind.exampleBody),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: AppColors.textPrimary(context),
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

  Widget _buildPatternRow(CustomSmsPattern pattern) {
    final kind = pattern.isCredit
        ? context.l10nText('Money in')
        : context.l10nText('Money out');
    return InkWell(
      onTap: () => _showDetails(pattern),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(
          children: [
            Icon(
              pattern.isCredit
                  ? AppIcons.trending_up_rounded
                  : AppIcons.trending_down_rounded,
              size: 18,
              color: pattern.isCredit
                  ? AppColors.incomeSuccess
                  : AppColors.textSecondary(context),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pattern.skeleton,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$kind · '
                    '${AppDateFormat.monthDayYear(pattern.createdAt, context: context)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary(context),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: context.l10nText('Delete'),
              onPressed: () => _delete(pattern),
              icon: Icon(
                AppIcons.delete_outline_rounded,
                size: 20,
                color: AppColors.textTertiary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PatternsData {
  const _PatternsData({
    required this.byBank,
    required this.banks,
    required this.notPayments,
  });

  final Map<int, List<CustomSmsPattern>> byBank;
  final Map<int, Bank> banks;
  final List<IgnoredSmsKind> notPayments;
}

class _PatternDetailsSheet extends StatelessWidget {
  const _PatternDetailsSheet({required this.pattern});

  final CustomSmsPattern pattern;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    TextStyle label() => TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: AppColors.textSecondary(context),
        );

    return Container(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.85),
      decoration: BoxDecoration(
        color: AppColors.background(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + media.viewPadding.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 16),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.slate400,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(context.l10nText('TAUGHT FROM'), style: label()),
            const SizedBox(height: 6),
            TeachCard(
              child: Text(
                pattern.exampleBody,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.textPrimary(context),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(context.l10nText('PATTERN (FOR EXPERTS)'), style: label()),
            const SizedBox(height: 6),
            SelectableText(
              pattern.regex,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                fontFamily: 'monospace',
                color: AppColors.textSecondary(context),
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: pattern.regex));
                if (context.mounted) Navigator.of(context).pop();
              },
              icon: const Icon(AppIcons.copy, size: 16),
              label: Text(context.l10nText('Copy pattern')),
            ),
          ],
        ),
      ),
    );
  }
}
