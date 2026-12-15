import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/services/custom_pattern_service.dart';

Bank _bank(int id, String name, List<String> codes) =>
    Bank(id: id, name: name, shortName: name, codes: codes, image: '');

String _debit(int n) =>
    'Dear Customer, your account 1000****5678 has been debited with ETB '
    '$n.00. Balance: ETB ${1000 - n}.00.';

String _reminder(int n) =>
    'Dear Customer, your loan payment of ETB $n.00 is due TODAY. Your '
    'available balance is ETB 20.00. Please deposit on time.';

TeachSourcesInput _input({
  List<IgnoredSmsKind> ignored = const [],
  int maxMessagesPerSource = 1500,
}) {
  InboxSms sms(String address, String body) =>
      InboxSms(address: address, body: body);
  return TeachSourcesInput(
    inbox: [
      // Newest first, as the inbox is read.
      for (var n = 1; n <= 5; n++) sms('COOPayEBIRR', _debit(n)),
      for (var n = 1; n <= 3; n++) sms('COOPayEBIRR', _reminder(n)),
      for (var n = 1; n <= 2; n++) sms('SiinqeeBank', _debit(n)),
      sms('CBE', _debit(9)),
      sms('Promo', 'Win a car! Dial *100# today.'),
      sms('Cash', _debit(1)),
      sms('+251911000000', 'See you at 5'),
    ],
    banks: [
      _bank(1, 'CBE', ['CBE']),
      _bank(14, 'Coop', ['COOPayEBIRR']),
      _bank(CashConstants.bankId, 'Cash', ['Cash']),
    ],
    patternCounts: const {1: 27},
    ignored: ignored,
    maxMessagesPerSource: maxMessagesPerSource,
  );
}

void main() {
  test('sorts the inbox into banks and senders with payment messages', () {
    final sources = buildTeachSources(_input());
    expect(
      [for (final source in sources) source.key],
      // Most payment messages first. No cash, no senders without payments.
      ['bank:14', 'sender:siinqeebank', 'bank:1'],
    );
    final coop = sources.first;
    expect(coop.bank?.id, 14);
    expect(coop.messages, hasLength(8));
    expect(coop.transactionLikeCount, 8);
    expect(coop.patternCount, 0);
    expect(sources.last.patternCount, 27);
    expect(sources[1].isKnownBank, isFalse);
    expect(sources[1].address, 'SiinqeeBank');
  });

  test("kinds the user said aren't payments don't count", () {
    final sources = buildTeachSources(
      _input(
        ignored: [
          IgnoredSmsKind(
            id: 1,
            scope: 'bank:14',
            sender: 'coopayebirr',
            exampleBody: _reminder(7),
            createdAt: DateTime(2026, 12, 1),
          ),
        ],
      ),
    );
    final coop = sources.firstWhere((source) => source.key == 'bank:14');
    expect(coop.transactionLikeCount, 5);
    // Still there to look at.
    expect(coop.messages, hasLength(8));
  });

  test('keeps the newest messages of each sender, and counts them all', () {
    final sources = buildTeachSources(_input(maxMessagesPerSource: 3));
    final coop = sources.firstWhere((source) => source.key == 'bank:14');
    expect([for (final sms in coop.messages) sms.body],
        [_debit(1), _debit(2), _debit(3)]);
    expect(coop.transactionLikeCount, 8);
  });

  test('gives the same answer off the main thread', () async {
    final here = buildTeachSources(_input());
    final there = await compute(buildTeachSources, _input());
    expect(
      [for (final s in there) '${s.key} ${s.messages.length} ${s.address}'],
      [for (final s in here) '${s.key} ${s.messages.length} ${s.address}'],
    );
    expect(there.first.bank?.name, 'Coop');
  });

  test('banks to teach: ones without patterns, and senders named like one',
      () {
    final sources = buildTeachSources(_input());
    final catalog = [
      _bank(1, 'CBE', ['CBE']),
      _bank(14, 'Coop', ['COOPayEBIRR']),
      _bank(28, 'Siinqee', ['Siinqee']),
    ];
    final teachable = CustomPatternService.teachableFrom(sources, catalog);
    expect(
      [
        for (final item in teachable)
          '${item.bank.id} ${item.address} ${item.transactionCount} '
              '${item.guessed}',
      ],
      // CBE has patterns already.
      ['14 COOPayEBIRR 8 false', '28 SiinqeeBank 2 true'],
    );
    expect(teachable.first.source, same(sources.first));
  });
}
