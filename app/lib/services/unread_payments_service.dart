import 'package:totals/models/failed_parse.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/services/background_refresh_signal_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_import_queue.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/bank_sender_matcher.dart';

/// The payment messages Totals couldn't read, which wait under Failed
/// Parsings.
class UnreadPaymentsService {
  UnreadPaymentsService._();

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
