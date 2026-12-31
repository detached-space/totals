import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_transaction_source.dart';

/// What the messages of a [MessageRow] have in common, besides their type.
enum MessageRowKind {
  /// About a payment, and nothing reads them yet.
  unread,

  /// The same, but Totals reads the rest of their type: these are worded
  /// differently.
  leftOver,

  /// Read with the user's own answers.
  taught,

  /// Read by the patterns that come with Totals. Those are tried first, so
  /// answering questions about them would change nothing.
  builtIn,

  /// Doesn't look like a payment: codes, adverts and the like.
  other,
}

/// A row on the bank's page: messages of one type that are all read, or all
/// not.
class MessageRow {
  const MessageRow(this.kind, this._type, this.messages);

  final MessageRowKind kind;

  /// The place of the type among the bank's types.
  final int _type;

  /// Newest first.
  final List<InboxSms> messages;

  int get count => messages.length;
  InboxSms get newest => messages.first;
}

/// What one round of questions is about.
class TeachRound {
  const TeachRound({
    required this.example,
    required this.siblings,
    required this.leftOver,
    required this.unreadElsewhere,
  });

  /// The message on screen.
  final InboxSms example;

  /// The other messages of its type.
  final List<InboxSms> siblings;

  /// Whether these are what an earlier round left of the type.
  final bool leftOver;

  /// Messages of the other types that nothing reads yet.
  final List<InboxSms> unreadElsewhere;
}

/// A bank's messages, sorted into rows: what Totals can't read yet, what it
/// reads, and what isn't about a payment.
class BankMessages {
  /// For every message of [groups], one type after the other: whether a
  /// pattern reads it, whether one that comes with Totals does, and the kind
  /// it is when the user put that kind away as not a payment. One of a kind
  /// that is read all the same isn't put away.
  BankMessages({
    required this.groups,
    required List<bool> isRead,
    required List<bool> isBuiltIn,
    required List<IgnoredSmsKind?> putAwayAs,
  }) {
    var index = 0;
    for (final (type, group) in groups.indexed) {
      final left = <InboxSms>[];
      final taught = <InboxSms>[];
      final builtIn = <InboxSms>[];
      final all = <InboxSms>[];
      for (final sms in group.messages) {
        final kind = putAwayAs[index];
        if (kind != null) {
          _putAway[kind] = (_putAway[kind] ?? 0) + 1;
        } else {
          all.add(sms);
          (isBuiltIn[index]
                  ? builtIn
                  : isRead[index]
                      ? taught
                      : left)
              .add(sms);
        }
        index++;
      }
      _types.add(all);
      if (all.isEmpty) continue;

      final someRead = left.length < all.length;
      // Totals doesn't recognize a payment in every bank's wording, but what
      // a pattern reads is one.
      if (!group.looksLikeTransaction && !someRead) {
        others.add(MessageRow(MessageRowKind.other, type, all));
        continue;
      }
      if (group.looksLikeTransaction) _recognizesPayments = true;
      if (left.isNotEmpty) {
        unread.add(
          MessageRow(
            someRead ? MessageRowKind.leftOver : MessageRowKind.unread,
            type,
            left,
          ),
        );
      }
      if (taught.isNotEmpty) {
        read.add(MessageRow(MessageRowKind.taught, type, taught));
      }
      if (builtIn.isNotEmpty) {
        read.add(MessageRow(MessageRowKind.builtIn, type, builtIn));
      }
    }
    for (final rows in [unread, read]) {
      rows.sort((a, b) {
        final bySize = b.count.compareTo(a.count);
        return bySize != 0 ? bySize : a._type.compareTo(b._type);
      });
    }
  }

  final List<TeachGroup> groups;

  /// The messages of each type, without the ones that were put away.
  final List<List<InboxSms>> _types = <List<InboxSms>>[];
  final Map<IgnoredSmsKind, int> _putAway = <IgnoredSmsKind, int>{};

  /// Biggest first, like [read].
  final List<MessageRow> unread = <MessageRow>[];
  final List<MessageRow> read = <MessageRow>[];
  final List<MessageRow> others = <MessageRow>[];

  /// What the user said isn't a payment, with how many messages each covers.
  List<(IgnoredSmsKind, int)> get putAway => [
        for (final MapEntry(key: kind, value: count) in _putAway.entries)
          (kind, count),
      ];

  /// Whether Totals sees by itself which of these are about a payment. When
  /// it doesn't, there can be more among [others].
  bool get recognizesPayments => _recognizesPayments;
  bool _recognizesPayments = false;

  int get unreadCount => unread.fold(0, (sum, row) => sum + row.count);
  int get readCount => read.fold(0, (sum, row) => sum + row.count);

  /// All that are about a payment.
  int get total => unreadCount + readCount;

  /// Whether the user's own answers read [sms].
  bool isTaught(InboxSms sms) => read.any(
        (row) =>
            row.kind == MessageRowKind.taught &&
            row.messages.any((read) => identical(read, sms)),
      );

  /// The questions about [row], over its newest message.
  TeachRound roundAbout(MessageRow row) => _round(row.newest, row._type,
      leftOver: row.kind == MessageRowKind.leftOver);

  /// The questions about the message with this text. Null when there is
  /// nothing to ask: it isn't here, or Totals reads it by itself.
  TeachRound? roundAboutBody(String body) {
    for (final (type, group) in groups.indexed) {
      for (final sms in group.messages) {
        if (!SmsTransactionSource.isSameText(sms.body, body)) continue;
        bool isIn(MessageRow row) =>
            row._type == type && row.messages.contains(sms);
        if (read.any(
          (row) => row.kind == MessageRowKind.builtIn && isIn(row),
        )) {
          return null;
        }
        return _round(
          sms,
          type,
          leftOver: unread.any(
            (row) => row.kind == MessageRowKind.leftOver && isIn(row),
          ),
        );
      }
    }
    return null;
  }

  TeachRound _round(InboxSms example, int type, {required bool leftOver}) {
    // What an earlier round left is a type of its own; else the round is
    // about all of the type, also when it's taught a second time.
    final messages = leftOver
        ? unread.firstWhere((row) => row._type == type).messages
        : _types[type];
    return TeachRound(
      example: example,
      siblings: [
        for (final sms in messages)
          if (!identical(sms, example)) sms,
      ],
      leftOver: leftOver,
      unreadElsewhere: [
        for (final row in [...unread, ...others])
          if (row._type != type) ...row.messages,
      ],
    );
  }
}
