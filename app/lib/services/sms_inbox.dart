import 'package:another_telephony/telephony.dart';
import 'package:flutter/foundation.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/utils/bank_sender_matcher.dart';

/// An SMS from the inbox.
class InboxSms {
  const InboxSms({
    required this.address,
    required this.body,
    this.date,
    this.id,
    this.subscriptionId,
  });

  final String address;
  final String body;
  final DateTime? date;

  /// The phone's own number for the message. Another phone gives it another
  /// one.
  final int? id;

  /// The SIM it came in on, when the phone tells.
  final int? subscriptionId;

  int? get dateMillis => date?.millisecondsSinceEpoch;
}

/// The one place that asks the phone for its SMS.
///
/// A test puts a made-up inbox here: extend this, answer [all], [senders]
/// and [from], and set [instance].
class SmsInbox {
  SmsInbox({Telephony? telephony}) : _telephonyOverride = telephony;

  static SmsInbox instance = SmsInbox();

  final Telephony? _telephonyOverride;

  /// The same one new SMS are listened for with. Another copy of the class
  /// would take over the phone's channel, and new SMS would get lost.
  Telephony get _telephony => _telephonyOverride ?? Telephony.instance;

  static const List<SmsColumn> _columns = [
    SmsColumn.ID,
    SmsColumn.ADDRESS,
    SmsColumn.BODY,
    SmsColumn.DATE,
  ];

  /// Every message, newest first.
  Future<List<InboxSms>> all() => _query(_columns);

  /// Every message of [bank], newest first, whichever way the bank writes its
  /// name. To Totals "Siinqee Bank" and "SiinqeeBank" are one sender, but to
  /// the phone they aren't, and a bank's codes hold only some of its
  /// spellings. So the senders come first, Totals picks the bank's own, and
  /// those are asked for exactly as the phone writes them.
  Future<List<InboxSms>> ofBank(
    Bank bank, {
    required List<Bank> allBanks,
    DateTime? since,
  }) async {
    final messages = <String, InboxSms>{};
    for (final address in await senders()) {
      if (!senderAddressMatchesBank(bank, address, allBanks: allBanks)) {
        continue;
      }
      for (final sms in await from(address, since: since)) {
        final key = sms.id == null
            ? '${sms.dateMillis}|${sms.address}|${sms.body}'
            : 'id:${sms.id}';
        messages.putIfAbsent(key, () => sms);
      }
    }
    return messages.values.toList()
      ..sort((a, b) => (b.dateMillis ?? 0).compareTo(a.dateMillis ?? 0));
  }

  /// Every sender in the inbox once, as the phone writes it.
  @protected
  Future<Set<String>> senders() async {
    final rows =
        await _telephony.getInboxSms(columns: const [SmsColumn.ADDRESS]);
    return {
      for (final row in rows)
        if (row.address case final address? when address.trim().isNotEmpty)
          address,
    };
  }

  /// The messages of one of [senders], since a moment or all of them.
  @protected
  Future<List<InboxSms>> from(String address, {DateTime? since}) async {
    var filter = SmsFilter.where(SmsColumn.ADDRESS).equals(address);
    if (since != null) {
      filter = filter
          .and(SmsColumn.DATE)
          .greaterThanOrEqualTo('${since.millisecondsSinceEpoch}');
    }
    try {
      return await _query(
        const [..._columns, SmsColumn.SUBSCRIPTION_ID],
        filter: filter,
      );
    } catch (_) {
      // Some phones don't say which SIM a message came in on.
      return _query(_columns, filter: filter);
    }
  }

  Future<List<InboxSms>> _query(
    List<SmsColumn> columns, {
    SmsFilter? filter,
  }) async {
    final rows = await _telephony.getInboxSms(
      columns: columns,
      filter: filter,
      sortOrder: [OrderBy(SmsColumn.DATE, sort: Sort.DESC)],
    );
    final messages = <InboxSms>[];
    for (final row in rows) {
      final address = row.address?.trim();
      final body = row.body;
      if (address == null || address.isEmpty) continue;
      if (body == null || body.trim().isEmpty) continue;
      messages.add(
        InboxSms(
          address: address,
          body: body,
          date: row.date == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(row.date!),
          id: row.id,
          subscriptionId: row.subscriptionId,
        ),
      );
    }
    return messages;
  }
}
