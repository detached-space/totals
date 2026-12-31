import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/bank_messages.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/services/custom_pattern_service.dart';

InboxSms _sms(String body) => InboxSms(address: 'Dashen', body: body);

final _transfers = [for (var n = 0; n < 5; n++) _sms('transfer $n')];
final _fees = [for (var n = 0; n < 2; n++) _sms('fee $n')];
final _received = [for (var n = 0; n < 4; n++) _sms('received $n')];
final _codes = [for (var n = 0; n < 3; n++) _sms('code $n')];

final _groups = [
  TeachGroup(messages: _transfers, looksLikeTransaction: true),
  TeachGroup(messages: _received, looksLikeTransaction: true),
  TeachGroup(messages: _fees, looksLikeTransaction: true),
  TeachGroup(messages: _codes, looksLikeTransaction: false),
];

final _reminders = IgnoredSmsKind(
  id: 1,
  scope: 'bank:4',
  sender: 'dashen',
  exampleBody: 'fee 0',
  createdAt: DateTime(2026, 12),
);

BankMessages _messages({
  Set<InboxSms> read = const {},
  Set<InboxSms> builtIn = const {},
  Set<InboxSms> putAway = const {},
  List<TeachGroup>? groups,
}) {
  final all = [for (final group in groups ?? _groups) ...group.messages];
  return BankMessages(
    groups: groups ?? _groups,
    isRead: [
      for (final sms in all) read.contains(sms) || builtIn.contains(sms),
    ],
    isBuiltIn: [for (final sms in all) builtIn.contains(sms)],
    putAwayAs: [
      for (final sms in all) putAway.contains(sms) ? _reminders : null
    ],
  );
}

List<(MessageRowKind, int)> _shape(List<MessageRow> rows) =>
    [for (final row in rows) (row.kind, row.count)];

void main() {
  test('nothing read yet: one row for each type, the biggest first', () {
    final messages = _messages();
    expect(_shape(messages.unread), [
      (MessageRowKind.unread, 5),
      (MessageRowKind.unread, 4),
      (MessageRowKind.unread, 2),
    ]);
    expect(messages.read, isEmpty);
    expect(_shape(messages.others), [(MessageRowKind.other, 3)]);
    expect((messages.readCount, messages.total), (0, 11));
    expect(messages.recognizesPayments, isTrue);

    final round = messages.roundAbout(messages.unread.first);
    expect(round.example, _transfers.first);
    expect(round.siblings, _transfers.skip(1));
    expect(round.leftOver, isFalse);
    // Codes too: answers that read one of those would be wrong.
    expect(round.unreadElsewhere, [..._received, ..._fees, ..._codes]);
  });

  test('what a round left of a type is a row of its own', () {
    final messages = _messages(read: {..._transfers.take(2)});
    // Four are left of the one type and three of the other.
    expect(_shape(messages.unread), [
      (MessageRowKind.unread, 4),
      (MessageRowKind.leftOver, 3),
      (MessageRowKind.unread, 2),
    ]);
    expect(_shape(messages.read), [(MessageRowKind.taught, 2)]);
    expect((messages.readCount, messages.total), (2, 11));

    final leftOver = messages.roundAbout(messages.unread[1]);
    expect(leftOver.example, _transfers[2]);
    expect(leftOver.siblings, _transfers.skip(3),
        reason: 'only the messages nothing reads yet');
    expect(leftOver.leftOver, isTrue);
    expect(leftOver.unreadElsewhere, [..._received, ..._fees, ..._codes]);

    // Taught once more, it is about the whole type.
    final again = messages.roundAbout(messages.read.single);
    expect(again.example, _transfers.first);
    expect(again.siblings, _transfers.skip(1));
    expect(again.leftOver, isFalse);
  });

  test("Totals' own patterns have a row of their own", () {
    final messages = _messages(
      builtIn: {..._transfers.take(3)},
      read: {_transfers[3]},
    );
    expect(_shape(messages.read), [
      (MessageRowKind.builtIn, 3),
      (MessageRowKind.taught, 1),
    ]);
    expect(messages.unread.last.kind, MessageRowKind.leftOver);
    expect(messages.roundAboutBody(_transfers.first.body), isNull,
        reason: 'new answers would never be asked');
    expect(messages.roundAboutBody(_transfers[3].body)!.leftOver, isFalse);
    expect(
        messages.roundAboutBody(' ${_transfers[4].body} ')!.leftOver, isTrue);
    expect(messages.roundAboutBody('gone'), isNull);
  });

  test("messages put away as not a payment aren't counted or asked about", () {
    final messages = _messages(putAway: {..._fees, _transfers[1]});
    expect(_shape(messages.unread), [
      (MessageRowKind.unread, 4),
      (MessageRowKind.unread, 4),
    ]);
    expect(messages.total, 8);
    expect(messages.putAway, [(_reminders, 3)]);
    final round = messages.roundAbout(messages.unread.first);
    expect(round.siblings, isNot(contains(_transfers[1])));
    expect(round.unreadElsewhere, [..._received, ..._codes]);
  });

  test("a bank whose payments Totals doesn't recognize", () {
    final groups = [
      TeachGroup(messages: _transfers, looksLikeTransaction: false),
      TeachGroup(messages: _codes, looksLikeTransaction: false),
    ];
    final before = _messages(groups: groups);
    expect(before.total, 0);
    expect(_shape(before.others), [
      (MessageRowKind.other, 5),
      (MessageRowKind.other, 3),
    ]);

    // Once taught, they are payments all the same.
    final after = _messages(groups: groups, read: {..._transfers.skip(1)});
    expect((after.readCount, after.total), (4, 5));
    expect(_shape(after.unread), [(MessageRowKind.leftOver, 1)]);
    expect(_shape(after.others), [(MessageRowKind.other, 3)]);
    expect(after.recognizesPayments, isFalse);
  });
}
