import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_arrival.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/services/sms_inbox.dart';

/// "Which SMS was read wrong?", for a payment the bank sent two SMS about,
/// both read with the user's answers. Only the user can tell which of them
/// the mistake is from.
///
/// Pops with the [InboxSms], or null when the user doesn't say.
class WhichSmsSheet extends StatelessWidget {
  const WhichSmsSheet({super.key, required this.messages});

  final List<InboxSms> messages;

  void _pick(BuildContext context, InboxSms sms) {
    // The sheet takes a moment to close. A second tap would close the page
    // under it.
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop(sms);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Container(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.88),
      decoration: BoxDecoration(
        color: AppColors.background(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(20, 0, 20, 12 + media.viewPadding.bottom),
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
          Text(
            context.l10nText('Which SMS was read wrong?'),
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary(context),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10nText('Your bank sent two about this payment.'),
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: AppColors.textSecondary(context),
            ),
          ),
          const SizedBox(height: 14),
          Flexible(
            child: SingleChildScrollView(
              // The tap that opened the sheet can come twice.
              child: TeachArrival(
                after: TeachArrival.pageSlide,
                child: Column(
                  children: [
                    for (final sms in messages) _buildSms(context, sms),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSms(BuildContext context, InboxSms sms) {
    return TeachTile(
      onTap: () => _pick(context, sms),
      words: [
        Text(
          sms.address,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.textSecondary(context),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          smsOnOneLine(sms.body),
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppColors.textPrimary(context),
          ),
        ),
      ],
      mark: Icon(
        AppIcons.chevron_right_rounded,
        size: 18,
        color: AppColors.textSecondary(context),
      ),
    );
  }
}
