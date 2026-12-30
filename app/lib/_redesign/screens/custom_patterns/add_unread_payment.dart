import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_bank_flow.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unread_payments_service.dart';

/// "Yes" to "Was this a transaction?": opens the questions about this very
/// message. Once they're answered, Totals adds the payment and those like it,
/// and reads the next ones by itself.
///
/// The message waits under Failed Parsings since the "Yes". It still does when
/// the user goes back halfway. That leads straight to where the app was, and a
/// note says where the message is.
Future<void> addUnreadPayment(
  BuildContext context,
  FailedParseReviewQuestion question,
) async {
  // Something can have been taught since the question came up.
  if (await _comesInByItself(question)) {
    if (!context.mounted) return;
    showTeachNote(
      context,
      context.l10nTextRead('This payment is in Totals now.'),
    );
    return;
  }
  if (!context.mounted) return;
  final bankId = await Navigator.of(context).push<int>(
    MaterialPageRoute(builder: (_) => _UnreadPaymentPage(question)),
  );
  // What was taught brings in the bank's payments that are on the phone. This
  // one may have been deleted there.
  if (bankId != null) {
    await TaughtHistoryService.instance.finishUnfinished(bankId: bankId);
  }
  if (await _comesInByItself(question)) return;
  final isWaiting = await UnreadPaymentsService.isWaiting(
    address: question.address,
    body: question.body,
  );
  if (!isWaiting || !context.mounted) return;
  showTeachNote(
    context,
    context.l10nTextRead(
      'Not added yet. You can add it later in Tools, under Failed Parsings.',
    ),
    hasTick: false,
    duration: const Duration(seconds: 6),
  );
}

/// Whether Totals can read the message by now, and has the payment.
Future<bool> _comesInByItself(FailedParseReviewQuestion question) async {
  final service = CustomPatternService.instance;
  final canRead = await service.readable(
    await service.regexesForBank(question.bankId),
    [question.body],
  );
  if (!canRead.single) return false;
  final done = await UnreadPaymentsService.retryFrom(question.address);
  return done.any((item) => item.body == question.body);
}

/// The bank's page, which begins with the question about the message. Reading
/// the phone's messages can take a moment, so this is there before it.
class _UnreadPaymentPage extends StatefulWidget {
  const _UnreadPaymentPage(this.question);

  final FailedParseReviewQuestion question;

  @override
  State<_UnreadPaymentPage> createState() => _UnreadPaymentPageState();
}

class _UnreadPaymentPageState extends State<_UnreadPaymentPage> {
  late final Future<(TeachSource, Bank)> _messages = _read();

  Future<(TeachSource, Bank)> _read() async {
    final question = widget.question;
    final source = await CustomPatternService.instance.sourceForMessage(
      address: question.address,
      body: question.body,
      date: question.date,
    );
    final banks = await BankConfigService().getBanks(allowRemoteFetch: false);
    return (
      source,
      source.bank ?? banks.firstWhere((bank) => bank.id == question.bankId),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _messages,
      builder: (context, snapshot) {
        if (snapshot.data case (final source, final bank)?) {
          return TeachKindsPage(
            source: source,
            bank: bank,
            initialExampleBody: widget.question.body,
            closesWithQuestion: true,
          );
        }
        return Scaffold(
          backgroundColor: AppColors.background(context),
          appBar: snapshot.hasError
              ? teachAppBar(context, context.l10nText(widget.question.bankName))
              : null,
          body: snapshot.hasError
              ? TeachMessageState(
                  icon: AppIcons.sms_outlined,
                  title: context.l10nText("Couldn't read the messages"),
                  message: context.l10nText('Please go back and try again.'),
                )
              : const TeachLateSpinner(),
        );
      },
    );
  }
}
