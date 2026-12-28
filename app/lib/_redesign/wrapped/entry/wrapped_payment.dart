import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/utils/app_date_format.dart';

import '../data/wrapped_story_source.dart';
import '../look/paper.dart';

/// The payment to check before showing the year's biggest day.
class WrappedPayment extends StatelessWidget {
  const WrappedPayment(
      {super.key, required this.question, required this.answer});
  final WrappedQuestion question;
  final ValueChanged<bool>? answer;

  @override
  Widget build(BuildContext context) {
    final date = question.date;
    final month = AppDateFormat.gregorianMonthName(date.month,
        language: AppDateFormat.languageOf(context));
    final to = question.to?.trim();
    final payment = context.l10nFilled(
        to == null || to.isEmpty
            ? '{amount} birr on {date}.'
            : '{amount} birr on {date}, to {name}.',
        {
          'amount': NumberFormat('#,##0', 'en').format(question.birr.round()),
          'date': '${date.day} $month',
          'name': to ?? ''
        });
    final prompt = context.l10nText('Was this spending?');
    final large = MediaQuery.textScalerOf(context).scale(16) > 22;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(payment,
          style: Paper.type(context, payment, large ? 18 : 22,
              hand: true, bold: true, color: Paper.green)),
      const SizedBox(height: 4),
      Text(prompt, style: Paper.type(context, prompt, large ? 21 : 25)),
      const SizedBox(height: 9),
      Wrap(spacing: 10, runSpacing: 8, children: [
        for (final yes in [true, false])
          SizedBox(
              width: large ? double.infinity : null,
              child: PaperButton(
                  context.l10nText(yes ? 'Yes' : 'No, my own money'),
                  size: large ? 18 : 20,
                  height: 48,
                  padding: large ? 24 : 18,
                  press: answer == null ? null : () => answer!(yes))),
      ]),
    ]);
  }
}
