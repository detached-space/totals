import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/background_refresh_signal_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_import_queue.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_payment_importer.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_transaction_source.dart';

/// Payment messages from a bank Totals reads that it can't read: they are
/// worded in another way.
class MissedPayments {
  const MissedPayments({
    required this.source,
    required this.messages,
    required this.isOneType,
  });

  final TeachSource source;

  /// Newest first.
  final List<InboxSms> messages;

  /// Whether they are all worded alike: then the questions about one of them
  /// are about all.
  final bool isOneType;

  Bank get bank => source.bank!;
  InboxSms get newest => messages.first;
}

/// The payment messages Totals couldn't read. Those the user said "Yes" to
/// wait under Failed Parsings.
class UnreadPaymentsService {
  UnreadPaymentsService._();

  /// Nobody looks for a payment from years ago. Those are on the bank's page.
  static const Duration _lookedFor = Duration(days: 366);

  /// The payments that are missing in this profile, of the banks among
  /// [sources] that it has an account at: messages on the phone from before
  /// the account was added, or whose "Was this a transaction?" was swiped
  /// away. What that never asks about isn't here either, and neither is what
  /// is on the list already ([listed]). The latest one comes first.
  static Future<List<MissedPayments>> missed(
    Iterable<TeachSource> sources, {
    Iterable<FailedParse> listed = const <FailedParse>[],
  }) async {
    final known = [
      for (final source in sources)
        if (source.bank != null && source.patternCount > 0) source,
    ];
    if (known.isEmpty) return const [];
    final withAccount = {
      for (final account in await AccountRepository().getAccounts())
        account.bank,
    };
    known.removeWhere((source) => !withAccount.contains(source.bank!.id));
    if (known.isEmpty || !await CustomPatternConstants.load()) return const [];

    final service = CustomPatternService.instance;
    final notPayments = await service.ignoredKinds();
    final since = DateTime.now().subtract(_lookedFor);
    final found = <MissedPayments>[];
    for (final source in known) {
      final bank = source.bank!;
      final hasBuiltIn =
          (await service.builtInRegexesForBank(bank.id)).isNotEmpty;
      // Most are payments that came in long ago. Looking those up is quicker
      // than trying every pattern on them.
      final saved = await TransactionRepository().smsFingerprintsAt(bank.id);
      final onList = {
        for (final item in listed)
          SmsTransactionSource.textKey(bankId: bank.id, body: item.body),
      };
      final left = <InboxSms>[];
      for (final (index, sms) in source.messages.indexed) {
        await pauseNowAndThen(index);
        // Newest first.
        if (sms.date?.isBefore(since) ?? false) break;
        final fingerprint = SmsTransactionSource.fromParts(
          bankId: bank.id,
          senderAddress: sms.address,
          body: sms.body,
        ).sourceFingerprint;
        if (!saved.contains(fingerprint) &&
            SmsService.asksAbout(
              sms.body,
              bankId: bank.id,
              bankHasBuiltInPatterns: hasBuiltIn,
            ) &&
            !onList.contains(
              SmsTransactionSource.textKey(bankId: bank.id, body: sms.body),
            ) &&
            notPayments.match(
                  scope: source.key,
                  address: sms.address,
                  body: sms.body,
                ) ==
                null) {
          left.add(sms);
        }
      }
      final isRead = await service.readable(
        await service.regexesForBank(bank.id),
        [for (final sms in left) sms.body],
      );
      final messages = [
        for (final (index, sms) in left.indexed)
          if (!isRead[index]) sms,
      ];
      if (messages.isEmpty) continue;
      found.add(
        MissedPayments(
          source: source,
          messages: messages,
          isOneType:
              groupSmsBodies([for (final sms in messages) sms.body]).length ==
                  1,
        ),
      );
    }
    return found
      ..sort(
        (a, b) =>
            (b.newest.dateMillis ?? 0).compareTo(a.newest.dateMillis ?? 0),
      );
  }

  /// Tries a message again once no import is at work on its bank. At the same
  /// time, both could save it.
  static Future<ParseResult> retry(
    String body,
    String address, {
    DateTime? messageDate,
  }) async {
    Future<ParseResult> retry() =>
        SmsService.retryFailedParse(body, address, messageDate: messageDate);
    final bank = await SmsService.getRelevantBank(address);
    return bank == null ? retry() : BankImportQueue.run(bank.id, retry);
  }

  /// Tries all that waits from this sender again. Returns what doesn't have
  /// to wait any more, because the payment is in Totals.
  static Future<List<FailedParse>> retryFrom(String address) async {
    final repository = FailedParseRepository();
    final sender = normalizeBankSenderToken(address);
    final waiting = [
      for (final item in await repository.getAll())
        if (item.isMissingPattern &&
            normalizeBankSenderToken(item.address) == sender)
          item,
    ];
    final done = <FailedParse>[];
    // Oldest first, so that two SMS about one payment find each other.
    for (final item in waiting.reversed) {
      final result = await retry(
        item.body,
        item.address,
        messageDate: DateTime.tryParse(item.timestamp),
      );
      if (!result.isResolved && result.status != ParseStatus.duplicate) {
        continue;
      }
      done.add(item);
      if (item.id != null) await repository.deleteById(item.id!);
    }
    if (done.isNotEmpty) BackgroundRefreshSignalService.notifyDataChanged();
    return done;
  }

  /// Whether this message is on the list. It isn't when it's like those the
  /// user said aren't payments.
  static Future<bool> isWaiting({
    required String address,
    required String body,
  }) async {
    final waiting = await FailedParseRepository().getAll();
    if (!waiting.any((item) => item.address == address && item.body == body)) {
      return false;
    }
    final ignored = await CustomPatternService.instance.ignoredKinds();
    return ignored.matchMessage(
          address: address,
          body: body,
          banks: await BankConfigService().getBanks(allowRemoteFetch: false),
        ) ==
        null;
  }
}
