import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_arrival.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_view.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_round_check.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/app_date_format.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// An amount the way the last page writes it, 1,200.10, however the SMS does.
String formatTeachAmount(String text) {
  final value = double.tryParse(text.replaceAll(',', '').trim());
  return value == null ? text : NumberFormat('#,##0.00').format(value);
}

/// One answer, said back as a sentence: "The payment was 120.00".
class TeachAnswerLine {
  const TeachAnswerLine(
    this.sentence, {
    this.blanks = const <String, String>{},
    this.isMissing = false,
    this.isBig = false,
    this.isCredit,
    this.note,
    required this.onTap,
  });

  /// Translated as a whole. What fills its [blanks] is in bold, and so is
  /// what stands between stars: "Money *went out*."
  final String sentence;
  final Map<String, String> blanks;

  /// Whether the user said this part isn't there.
  final bool isMissing;

  /// The payment and the balance, the two numbers people mix up.
  final bool isBig;

  /// For the line about the direction, which has its arrow.
  final bool? isCredit;

  /// Something to look at twice, under the sentence.
  final String? note;
  final VoidCallback onTap;
}

/// The last look before Save: what was answered, line by line, the SMS to
/// compare it with, and the other payments the answers would read.
///
/// Nothing here says that the answers are right. Totals can't know that: the
/// balance tapped as the amount fits every message just as well.
class TeachLastPage extends StatefulWidget {
  const TeachLastPage({
    super.key,
    required this.bank,
    required this.address,
    required this.example,
    required this.tokens,
    required this.tapped,
    required this.isCredit,
    required this.lines,
    required this.check,
    required this.onPickAgain,
    required this.onLeaveOut,
  });

  final Bank bank;
  final String address;
  final InboxSms example;
  final List<SmsToken> tokens;
  final Iterable<SmsTokenRange> tapped;
  final bool isCredit;
  final List<TeachAnswerLine> lines;
  final TeachRoundCheck check;

  /// For an answer that can't be followed or can't be right.
  final ValueChanged<SmsTemplateField> onPickAgain;
  final ValueChanged<SmsTemplateField> onLeaveOut;

  @override
  State<TeachLastPage> createState() => _TeachLastPageState();
}

class _TeachLastPageState extends State<TeachLastPage> {
  static const int _examples = 3;
  static const int _atATime = 25;

  final TeachTapGuard _taps = TeachTapGuard();
  bool _showsWholeMessage = false;

  /// How many payments of the whole list are on screen. None until it's
  /// opened.
  int _listed = 0;

  @override
  void dispose() {
    _taps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final check = widget.check;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (check.hasFailed) ...[
          _buildFailed(check.failedPart),
          const SizedBox(height: 10),
        ] else if (check.repeatedReference
            case (final number, final count)?) ...[
          _buildRepeated(number, count),
          const SizedBox(height: 10),
        ],
        _buildLines(),
        const SizedBox(height: 10),
        _buildMessage(),
        if (!check.hasFailed && check.repeatedReference == null) ...[
          const SizedBox(height: 10),
          _buildRead(check),
        ],
      ],
    );
  }

  // ── The answers ───────────────────────────────────────────────────────

  Widget _buildLines() {
    return TeachCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (index, line) in widget.lines.indexed) ...[
            if (index > 0)
              Divider(height: 1, color: AppColors.borderColor(context)),
            _buildLine(line),
          ],
        ],
      ),
    );
  }

  Widget _buildLine(TeachAnswerLine line) {
    final isCredit = line.isCredit;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: line.onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
            child: Row(
              children: [
                if (isCredit != null) ...[
                  _Arrow(isCredit: isCredit),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LayoutBuilder(
                        builder: (context, box) =>
                            _buildSentence(line, box.maxWidth),
                      ),
                      if (line.note case final note?) _buildNote(note),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  AppIcons.editOutlined,
                  size: 14,
                  color: AppColors.textAnswered(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNote(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              AppIcons.info_outline_rounded,
              size: 14,
              color: AppColors.amber,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: AppColors.textSecondary(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSentence(TeachAnswerLine line, double width) {
    final bold = TextStyle(
      fontWeight: FontWeight.w800,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: AppColors.textPrimary(context),
    );
    return Text.rich(
      TextSpan(
        children: _withBold(
          context.l10nText(line.sentence),
          line.isBig
              ? bold.copyWith(
                  fontSize: _bigSize(line.blanks.values.first, width),
                )
              : bold,
          blanks: line.blanks,
        ),
      ),
      style: TextStyle(
        fontSize: line.isBig ? 15 : 14,
        height: 1.3,
        color: line.isMissing
            ? AppColors.textAnswered(context)
            : AppColors.textSecondary(context),
      ),
    );
  }

  /// Smaller where [number] wouldn't fit on a line: millions in large text.
  /// One that breaks in the middle reads like another amount.
  double _bigSize(String number, double width) {
    const size = 21.0;
    final painter = TextPainter(
      text: TextSpan(
        text: number,
        style: DefaultTextStyle.of(context).style.merge(
              const TextStyle(fontSize: size, fontWeight: FontWeight.w800),
            ),
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    )..layout();
    final fits = width / painter.width;
    painter.dispose();
    return fits < 1 ? size * fits * 0.98 : size;
  }

  static final RegExp _bold = RegExp(r'\{(\w+)\}|\*([^*]+)\*');

  /// [sentence] with what fills its [blanks] in [bold], and what stands
  /// between stars.
  static List<TextSpan> _withBold(
    String sentence,
    TextStyle bold, {
    Map<String, String> blanks = const <String, String>{},
  }) {
    final spans = <TextSpan>[];
    sentence.splitMapJoin(
      _bold,
      onMatch: (match) {
        final text = match.group(2) ?? blanks[match.group(1)] ?? '';
        spans.add(TextSpan(text: text, style: bold));
        return '';
      },
      onNonMatch: (text) {
        if (text.isNotEmpty) spans.add(TextSpan(text: text));
        return '';
      },
    );
    return spans;
  }

  // ── The SMS ───────────────────────────────────────────────────────────

  /// Small, with the tapped words in bold, and only as far as the last of
  /// them. A tap opens the rest.
  Widget _buildMessage() {
    final tokens = widget.tokens;
    final tapped = widget.tapped.toList();
    var end = tapped.map((range) => range.end).fold(-1, math.max) + 1;
    // With the full stop right after it.
    while (end < tokens.length &&
        !tokens[end].isSpace &&
        !SmsTokenizer.hasAlnum(tokens[end].text)) {
      end++;
    }
    final hasMore = tokens.skip(end).any((token) => !token.isSpace);
    if (_showsWholeMessage) end = tokens.length;

    final spans = <TextSpan>[];
    for (var i = 0; i < end; i++) {
      final isTapped = tapped.any((range) => range.contains(i));
      spans.add(
        TextSpan(
          text: tokens[i].text,
          style: isTapped
              ? TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary(context),
                )
              : null,
        ),
      );
    }
    if (hasMore && !_showsWholeMessage) spans.add(const TextSpan(text: ' …'));

    return MergeSemantics(
      child: Semantics(
        button: hasMore,
        child: TeachMessageBubble(
          bank: widget.bank,
          address: widget.address,
          date: widget.example.date,
          onTap: hasMore ? _toggleMessage : null,
          trailing: hasMore
              ? Icon(
                  _showsWholeMessage
                      ? AppIcons.keyboard_arrow_up
                      : AppIcons.keyboard_arrow_down,
                  size: 14,
                  color: AppColors.textAnswered(context),
                )
              : null,
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: double.infinity,
                child: Text.rich(
                  TextSpan(children: spans),
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: AppColors.textSecondary(context),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _toggleMessage() {
    if (_taps.isSecond('message')) return;
    setState(() => _showsWholeMessage = !_showsWholeMessage);
  }

  // ── What it would read ────────────────────────────────────────────────

  Widget _buildRead(TeachRoundCheck check) {
    if (check.isCounting) {
      return TeachCard(
        child: _sentence(context.l10nText('Checking your other messages…')),
      );
    }
    final others = [
      for (final sms in check.read)
        if (!identical(sms, widget.example)) sms,
    ];
    final regex = SmsTemplateBuilder.compile(check.result!.regex);
    Iterable<PatternMatchPreview> previews(Iterable<InboxSms> messages) =>
        messages
            .map((sms) => CustomPatternService.preview(regex, sms))
            .nonNulls;

    final hasLink =
        _listed == 0 ? others.length > _examples : check.read.length > _listed;
    return TeachCard(
      // The link has room of its own.
      padding: EdgeInsets.fromLTRB(16, 13, 16, hasLink ? 2 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sentence(_howManyLikeThis(check)),
          if (check.elsewhere > 0) ...[
            const SizedBox(height: 8),
            _sentence(_howManyElsewhere(check.elsewhere)),
          ],
          if (_listed == 0) ...[
            if (others.isNotEmpty) const SizedBox(height: 7),
            for (final preview in previews(others.take(_examples)))
              _buildExample(preview),
            if (hasLink)
              _buildLink(
                context.l10nFilled(
                  'See all {count}',
                  {'count': check.read.length},
                ),
              ),
          ] else ...[
            const SizedBox(height: 5),
            for (final (index, preview)
                in previews(check.read.take(_listed)).indexed) ...[
              if (index > 0)
                Divider(height: 1, color: AppColors.borderColor(context)),
              _buildPayment(preview),
            ],
            if (hasLink) _buildLink(context.l10nText('Show more')),
          ],
        ],
      ),
    );
  }

  String _howManyLikeThis(TeachRoundCheck check) {
    final read = check.read.length;
    final total = check.total;
    if (total == 1) {
      return context.l10nText('This is the only message like this so far.');
    }
    if (read == total) {
      return total == 2
          ? context.l10nText('Totals can read both messages like this one.')
          : context.l10nFilled(
              'Totals can read all {total} messages like this one.',
              {'total': total},
            );
    }
    final left = total - read;
    return left == 1
        ? context.l10nFilled(
            '*Totals can read {read} of {total} messages like this one.* The '
            'other one is worded differently. You can teach it later.',
            {'read': read, 'total': total},
          )
        : context.l10nFilled(
            '*Totals can read {read} of {total} messages like this one.* The '
            'other {left} are worded differently. You can teach them later.',
            {'read': read, 'total': total, 'left': left},
          );
  }

  String _howManyElsewhere(int count) {
    final bank = context.l10nText(widget.bank.shortName);
    if (count == 1) {
      return context.l10nFilled(
        widget.isCredit
            ? 'Totals will also read 1 other message from {bank} as money in.'
            : 'Totals will also read 1 other message from {bank} as money out.',
        {'bank': bank},
      );
    }
    return context.l10nFilled(
      widget.isCredit
          ? 'Totals will also read {count} other messages from {bank} as '
              'money in.'
          : 'Totals will also read {count} other messages from {bank} as '
              'money out.',
      {'count': count, 'bank': bank},
    );
  }

  /// A sentence of the card, in bold: all of it, or what stands between
  /// stars.
  Widget _sentence(String text) {
    return Text.rich(
      TextSpan(
        children: _withBold(
          text.contains('*') ? text : '*$text*',
          TextStyle(
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary(context),
          ),
        ),
      ),
      style: TextStyle(
        fontSize: 14,
        height: 1.35,
        color: AppColors.textSecondary(context),
      ),
    );
  }

  String _nameOf(PatternMatchPreview preview) =>
      preview.counterparty ??
      context.l10nText(widget.isCredit ? 'Money in' : 'Money out');

  Widget _buildAmount(PatternMatchPreview preview) {
    final amount = NumberFormat('#,##0.00').format(preview.amount);
    return Text(
      widget.isCredit ? '+$amount' : '−$amount',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: AppColors.textPrimary(context),
      ),
    );
  }

  /// "Dawit Alemu Kassa · Dec 20" and the amount, on one line.
  Widget _buildExample(PatternMatchPreview preview) {
    final date = preview.message.date;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              [
                _nameOf(preview),
                if (date != null)
                  AppDateFormat.monthDay(date, context: context),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary(context),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _buildAmount(preview),
        ],
      ),
    );
  }

  /// One payment of the whole list, with everything that was read from it.
  Widget _buildPayment(PatternMatchPreview preview) {
    final date = preview.message.date;
    final fees = (preview.fee ?? 0) + (preview.vat ?? 0);
    final balance = preview.balance;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _nameOf(preview),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary(context),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _buildAmount(preview),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (date != null) AppDateFormat.monthDay(date, context: context),
              if (fees > 0)
                context.l10nFilled(
                  'Fees {fees}',
                  {'fees': NumberFormat('#,##0.00').format(fees)},
                ),
              if (balance != null)
                context.l10nFilled(
                  'Balance {balance}',
                  {'balance': formatTeachAmount(balance)},
                ),
            ].join(' · '),
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: AppColors.textSecondary(context),
            ),
          ),
        ],
      ),
    );
  }

  /// Opens the list, or [_atATime] more of it, in place.
  Widget _buildLink(String text) {
    return TextButton(
      onPressed: () {
        if (_taps.isSecond('list')) return;
        setState(() => _listed += _atATime);
      },
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: AppColors.accent(context),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 4),
          const Icon(AppIcons.keyboard_arrow_down, size: 14),
        ],
      ),
    );
  }

  // ── What has to be put right first ────────────────────────────────────

  Widget _buildFailed(SmsTemplateField? part) {
    return _Warning(
      title: context.l10nText("Totals couldn't follow this one"),
      text: context.l10nText(switch (part) {
        SmsTemplateField.amount =>
          'It mixes up the amount with something else.',
        SmsTemplateField.balance =>
          'It mixes up your balance with something else.',
        SmsTemplateField.account =>
          'It mixes up your account number with something else.',
        SmsTemplateField.counterparty =>
          'It mixes up the name with something else.',
        SmsTemplateField.reference =>
          'It mixes up the transaction number with something else.',
        SmsTemplateField.fee ||
        SmsTemplateField.vat ||
        SmsTemplateField.otherFee =>
          'It mixes up a fee with something else.',
        null =>
          "One of the answers doesn't fit this message. Tap a line below to "
              'change it.',
      }),
      actionLabel: context.l10nText('Pick it again'),
      onAction: part == null ? null : () => widget.onPickAgain(part),
      onLeaveOut: part == null || part.isRequired
          ? null
          : () => widget.onLeaveOut(part),
    );
  }

  Widget _buildRepeated(String number, int count) {
    return _Warning(
      title: context.l10nText('Check the transaction number'),
      text: context.l10nFilled(
        '“{number}” is in {count} of these messages. A transaction number is '
        'different for every payment, so Totals would keep only one of them.',
        {'number': number, 'count': count},
      ),
      actionLabel: context.l10nText('Pick another'),
      onAction: () => widget.onPickAgain(SmsTemplateField.reference),
      onLeaveOut: () => widget.onLeaveOut(SmsTemplateField.reference),
    );
  }
}

/// The small red or green arrow of money out and money in.
class _Arrow extends StatelessWidget {
  const _Arrow({required this.isCredit});

  final bool isCredit;

  @override
  Widget build(BuildContext context) {
    final color = isCredit ? AppColors.incomeSuccess : AppColors.red;
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      child: Icon(
        isCredit ? AppIcons.south_west : AppIcons.north_east,
        size: 14,
        color: color,
      ),
    );
  }
}

/// An answer that stands in the way of saving, and what to do about it.
class _Warning extends StatelessWidget {
  const _Warning({
    required this.title,
    required this.text,
    required this.actionLabel,
    required this.onAction,
    required this.onLeaveOut,
  });

  final String title;
  final String text;
  final String actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onLeaveOut;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      child: TeachCard(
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
                    title,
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
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: AppColors.textSecondary(context),
              ),
            ),
            if (onAction != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onAction,
                      style: teachSecondaryButtonStyle(context),
                      child: Text(actionLabel, textAlign: TextAlign.center),
                    ),
                  ),
                  if (onLeaveOut != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextButton(
                        onPressed: onLeaveOut,
                        child: Text(
                          context.l10nText('Leave it out'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
