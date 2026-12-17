import 'dart:math' as math;

import 'package:totals/models/bank.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/sms_message_grouper.dart';

/// The kinds of messages the user said aren't payments, to check messages
/// against.
///
/// A message is one of them when it comes from the same bank or sender, has
/// the same signal words ("debited", "received", ...) and is worded at
/// least 80% alike, numbers and names aside. Reminders, codes and notices
/// are worded the same every time, while payments look far less like them
/// (under 60% in real inboxes), so a payment isn't hidden by mistake.
class IgnoredSmsKinds {
  IgnoredSmsKinds(Iterable<IgnoredSmsKind> kinds)
      : _entries = [for (final kind in kinds) _Entry(kind)];

  static final IgnoredSmsKinds none = IgnoredSmsKinds(const []);

  /// How alike a message has to be worded, from 0 to 1.
  static const double threshold = 0.8;

  final List<_Entry> _entries;
  final Map<String, IgnoredSmsKind?> _memo = <String, IgnoredSmsKind?>{};

  bool get isEmpty => _entries.isEmpty;

  List<IgnoredSmsKind> get kinds => [for (final entry in _entries) entry.kind];

  /// Where a message from [address] belongs: its bank when there is one,
  /// else the sender, the way the teach flow keys its sources.
  static String scopeFor(String address, Bank? bank) => bank == null
      ? 'sender:${normalizeBankSenderToken(address)}'
      : bankScope(bank.id);

  /// The scope of every sender of the bank [bankId].
  static String bankScope(int bankId) => 'bank:$bankId';

  /// The bank a scope is for, or null for a sender Totals has no bank for.
  static int? bankIdOf(String scope) =>
      scope.startsWith('bank:') ? int.tryParse(scope.substring(5)) : null;

  /// The kind [body] is one of, for a message from [address] in [scope].
  IgnoredSmsKind? match({
    required String scope,
    required String address,
    required String body,
  }) {
    if (_entries.isEmpty) return null;
    final sender = normalizeBankSenderToken(address);
    final candidates = [
      for (final entry in _entries)
        if (entry.kind.scope == scope || entry.kind.sender == sender) entry,
    ];
    if (candidates.isEmpty) return null;

    final shape = SmsMessageGrouper.shapeOf(body);
    final key = '$scope|$sender|${shape.join(' ')}';
    if (_memo.containsKey(key)) return _memo[key];

    final signature = SmsMessageGrouper.signatureOf(shape);
    IgnoredSmsKind? found;
    for (final entry in candidates) {
      if (entry.signature != signature) continue;
      final total = entry.shape.length + shape.length;
      if (total == 0) {
        found = entry.kind;
        break;
      }
      // Lengths alone can rule it out, before comparing word by word.
      if (2 * math.min(entry.shape.length, shape.length) / total < threshold) {
        continue;
      }
      if (SmsMessageGrouper.similarity(entry.shape, shape) >= threshold) {
        found = entry.kind;
        break;
      }
    }
    _memo[key] = found;
    return found;
  }

  /// [match] for a message whose bank isn't worked out yet.
  IgnoredSmsKind? matchMessage({
    required String address,
    required String body,
    required Iterable<Bank> banks,
  }) {
    final bank = findBestBankForSenderAddress(address, banks);
    return match(scope: scopeFor(address, bank), address: address, body: body);
  }
}

class _Entry {
  _Entry(this.kind) : shape = SmsMessageGrouper.shapeOf(kind.exampleBody);

  final IgnoredSmsKind kind;
  final List<String> shape;
  late final String signature = SmsMessageGrouper.signatureOf(shape);
}
