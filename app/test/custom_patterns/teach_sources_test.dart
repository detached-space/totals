import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/data/all_banks_from_assets.dart';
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

/// Senders the way a phone has them: a few banks among shops, services and
/// people. Each with the messages it sent, newest first.
const Map<String, List<String>> _phone = {
  '+251911000222': [
    'Please send 5,001.00 birr to my account 1000987654321 before Friday.',
    'Please send 200.00 birr to my account 1000987654321.',
  ],
  // A friend passing on a bank's message.
  '+251922000555': [
    'Fwd: Dear Hana your Account 1*****1234 has been credited with ETB '
        '500.00. Your Current Balance is ETB 1,500.00.',
  ],
  '+251911000333': ['See you at 5'],
  // Has Telebirr's short number in it.
  '+251912712345': ['I paid 1200.00 birr today, balance 300.00 remains.'],
  '251994': ['Payment of ETB 123.00 for Internet package received. Thank you.'],
  '131': [
    'Dear customer, you have been awarded 15 birr bonus airtime. To check, '
        'dial *804*10000#. Your main balance is 21.11 birr.',
  ],
  'HuluBeje': ['Payment received: ETB 460.00 for order HB101.'],
  'Yimulu': ['Win a car! Dial *100# today.'],
  'DB SuperApp': [
    'Dear Abebe, you have successfully transferred ETB 120.00 from your '
        'account 5107******011 to Selam Tesfaye. Your current balance is ETB '
        '1200.10.',
  ],
  // A bank on a short number, and one that hides its numbers its own way.
  '8397': [
    'Dear customer, ETB 640.00 debited from account 2003****7712. Available '
        'balance ETB 1,115.40.',
  ],
  '8455': [
    'Dear Customer, your Acc 1*7160006 has been debited ETB 25000. Your '
        'current balance is ETB 166.59.',
  ],
  'SIINQEE': ['Dear Customer, ETB 1,250.00 was debited. Balance: 8,420.15.'],
  // Nothing here looks like a payment to Totals.
  'Tsehay Bank': ['ከሂሳብዎ 500 ብር ወጪ ተደርጓል። ቀሪ ሂሳብ 1,200 ብር።'],
  'ABAY BANK': ['ከሂሳብዎ 700 ብር ወጪ ተደርጓል።'],
  'Zemen Gebeya': ['Your order of ETB 99.00 was paid. Thank you.'],
};

/// The banks Totals has heard of. Not Abay Bank, so that it shows when
/// "ABAY BANK" is taken for Amhara Bank, whose short name is "Aba".
final List<Bank> _catalog = [
  for (final bank in AllBanksFromAssets.getAllBanks())
    if (bank.name != 'Abay Bank') bank,
];

List<TeachSource> _phoneSources({
  Map<String, List<String>> messages = _phone,
  int maxMessagesPerOtherSource = 300,
}) =>
    buildTeachSources(
      TeachSourcesInput(
        inbox: [
          for (final MapEntry(key: address, value: bodies) in messages.entries)
            for (final body in bodies) InboxSms(address: address, body: body),
        ],
        banks: [
          _bank(6, 'Telebirr', ['127', 'telebirr']),
        ],
        catalog: _catalog,
        patternCounts: const {},
        ignored: const [],
        maxMessagesPerOtherSource: maxMessagesPerOtherSource,
      ),
    );

void main() {
  test('sorts the inbox into banks and other senders', () {
    final sources = buildTeachSources(_input());
    expect(
      [for (final source in sources) source.key],
      // Banks first, the most payment messages first. No cash, and nobody's
      // own number without a payment message.
      ['bank:14', 'sender:siinqeebank', 'bank:1', 'sender:promo'],
    );
    final coop = sources.first;
    expect(coop.bank?.id, 14);
    expect(coop.messages, hasLength(8));
    expect(coop.transactionLikeCount, 8);
    expect(coop.patternCount, 0);
    expect(sources[2].patternCount, 27);
    expect(sources[2].isLikelyBank, isTrue);
    expect(sources.last.isLikelyBank, isFalse);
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

  test('likely banks come first, then the other senders, people last', () {
    final sources = _phoneSources();
    List<String> senders(bool Function(TeachSource) which) =>
        [for (final source in sources.where(which)) source.address];

    expect(
      senders((source) => source.isLikelyBank).toSet(),
      {
        // By a hidden account number, also from a short number.
        'DB SuperApp', '8397', '8455',
        // By name, also when no message looked like a payment.
        'SIINQEE', 'Tsehay Bank', 'ABAY BANK', 'Zemen Gebeya',
      },
    );
    final others = senders((source) => !source.isLikelyBank);
    expect(
      others.sublist(0, 4).toSet(),
      {'251994', '131', 'HuluBeje', 'Yimulu'},
      reason: 'a bank can be among them, so none is left out',
    );
    expect(
      others.sublist(4),
      ['+251922000555', '+251912712345'],
      reason: 'people only with a payment message, and never as a bank',
    );
    expect(
      senders((source) => true).take(7),
      senders((source) => source.isLikelyBank),
    );
    final tsehay = sources.firstWhere((s) => s.address == 'Tsehay Bank');
    expect(tsehay.transactionLikeCount, 0);
    expect(tsehay.messages, hasLength(1));
  });

  test('put away by a slip, a bank is still the first one to look for', () {
    const debit = 'ETB 640.00 debited from account 2003****7712.';
    final sources = buildTeachSources(
      TeachSourcesInput(
        inbox: [
          for (var n = 0; n < 3; n++)
            const InboxSms(address: '8397', body: debit),
          for (var n = 0; n < 9; n++)
            InboxSms(address: 'HuluBeje', body: 'Paid ETB $n.50 for order $n.'),
        ],
        banks: const [],
        catalog: _catalog,
        patternCounts: const {},
        ignored: [
          IgnoredSmsKind(
            id: 1,
            scope: 'sender:8397',
            sender: '8397',
            exampleBody: debit,
            createdAt: DateTime(2026, 12, 1),
          ),
        ],
      ),
    );
    expect(
      [
        for (final source in sources)
          (source.address, source.transactionLikeCount),
      ],
      [('8397', 0), ('HuluBeje', 9)],
    );
  });

  test('one hidden number among many messages is no sign of a bank', () {
    // An auction site: the winner's phone number.
    const winner = 'The bid of 460.00 ETB by 0911****22 won. Thank you.';
    const debit = 'ETB 640.00 debited from account 2003****7712.';
    final adverts = [
      for (var n = 0; n < 12; n++) 'Auction $n ends today, do not miss it!',
    ];
    final likely = {
      for (final source in _phoneSources(
        messages: {
          'Auction': [winner, ...adverts],
          // The first SMS of a bank, and one that mostly sends codes.
          '8397': [debit],
          '8455': [debit, debit, ...adverts],
        },
      ))
        if (source.isLikelyBank) source.address,
    };
    expect(likely, {'8397', '8455'});
  });

  test('fewer messages are kept of a sender that is not a likely bank', () {
    final many = [for (var n = 1; n <= 40; n++) 'Paid ETB $n.00 for order $n.'];
    final sources = _phoneSources(
      messages: {
        'HuluBeje': many,
        'Tsehay Bank': [for (final body in many) '$body Bank'],
      },
      maxMessagesPerOtherSource: 25,
    );
    final shop = sources.firstWhere((s) => s.address == 'HuluBeje');
    expect(shop.messages, hasLength(25));
    expect(shop.messages.first.body, many.first, reason: 'the newest ones');
    expect(shop.transactionLikeCount, 40);
    final bank = sources.firstWhere((s) => s.address == 'Tsehay Bank');
    expect(bank.messages, hasLength(40));
  });

  test("the bank whose name is the sender's name, or null", () {
    String? named(String address) =>
        CustomPatternService.namedBank(address, _catalog)?.name;
    expect(named('SIINQEE'), 'Siinqee Bank');
    expect(named('SiinqeeBank'), 'Siinqee Bank');
    expect(named('Tsehay Bank'), 'Tsehay Bank');
    expect(named('Wegagen-Bank'), 'Wegagen Bank');
    expect(named('OIB'), 'Oromia Bank', reason: 'one of its codes');
    expect(named('Zemen Bank'), 'Zemen Bank');
    // Only has one in it, or isn't a bank Totals has heard of.
    expect(named('Zemen Gebeya'), isNull);
    expect(named('ABAY BANK'), isNull);
    expect(named('AbayBank'), isNull);
    expect(named('DB SuperApp'), isNull);
    expect(named('Bank'), isNull);
    expect(named('8397'), isNull);
    expect(named('ዳሽን'), isNull);

    final abay = _bank(39, 'Abay Bank', ['Abay Bank', 'AbayBank']);
    for (final address in ['ABAY BANK', 'AbayBank']) {
      final withAbay = [..._catalog, abay];
      expect(CustomPatternService.namedBank(address, withAbay)?.id, 39);
      expect(CustomPatternService.suggestedBank(address, withAbay)?.id, 39);
    }
  });

  test("a bank whose whole name is in the sender's name is suggested", () {
    String? suggested(String address) =>
        CustomPatternService.suggestedBank(address, _catalog)?.name;
    expect(suggested('Zemen Gebeya'), 'Zemen Bank');
    expect(suggested('SiinqeeAlert'), 'Siinqee Bank');
    expect(suggested('CBE Birr Info'), 'CBE Birr', reason: 'the longest one');
    // Three letters only as a word of their own.
    expect(suggested('BOA Bank'), 'Bank Of Abyssinia');
    expect(suggested('GOH BANK'), 'Goh Betoch Bank');
    expect(suggested('GohBank'), 'Goh Betoch Bank');
    for (final other in [
      'ABAY BANK',
      'AbayBank',
      'Abyssinia Bank',
      'Anbessa Bank',
      'Jimma Bank',
      'DB SuperApp',
      'Yimulu',
      '+251912712345',
      '1270',
    ]) {
      expect(suggested(other), isNull, reason: other);
    }
  });

  test("a bank its messages name is suggested, when the sender's name isn't",
      () {
    String? named(List<String> bodies) => CustomPatternService.bankNamedIn(
          [for (final body in bodies) InboxSms(address: '8397', body: body)],
          _catalog,
        )?.name;
    const paid = 'You have transferred ETB 120.00 from your account 5107***11';
    const toCbe = '$paid to Commercial Bank of Ethiopia customer Hana Girma';
    const dashen = 'Thank you for using Dashen Super app';
    expect(named(['$paid. $dashen']), 'Dashen Bank');
    expect(named(['$toCbe. $dashen']), 'Dashen Bank', reason: 'it signs');
    // Money goes to other banks, but not every time.
    expect(
      named(['$toCbe. $dashen', '$paid. $dashen', '$paid to Selam. $dashen']),
      'Dashen Bank',
    );
    expect(
      named(['$paid. Thank you for banking with CBE Birr']),
      'CBE Birr',
      reason: "not CBE, whose name is in it",
    );
    expect(named(['$paid. WEGAGEN  BANK S.C.']), 'Wegagen Bank');
    // Of two names in the same words the longer one, whatever comes first.
    const coop = 'Thank you for banking with Cooperative Bank of Oromia';
    for (final catalog in [_catalog, _catalog.reversed.toList()]) {
      expect(
        CustomPatternService.bankNamedIn(
          [const InboxSms(address: '8397', body: '$paid. $coop')],
          catalog,
        )?.name,
        'Cooperative Bank of Oromia',
      );
    }
    expect(named(['$paid. Dashen Bank, Addis Ababa']), 'Dashen Bank');
    expect(
      named(['$paid. Addis International Bank']),
      'Addis International Bank',
    );
    // Named here and there, or only in words that have it in them.
    expect(named([toCbe, paid, paid, paid]), isNull);
    expect(named(['$paid for dashenite tiles']), isNull);
    // Adverts say nothing about whose payments these are.
    expect(named(['New: pay your Dashen Bank card bill here!', paid]), isNull);
    expect(named([]), isNull);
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

  test('a sender with a bank in its name gets no card as that bank', () {
    final sources = _phoneSources(
      messages: {
        'Zemen Gebeya': [_debit(1), _debit(2)],
        'Tsehay Bank': [_debit(1), _debit(2)],
        'ABAY BANK': [_debit(1), _debit(2)],
      },
    );
    final teachable = CustomPatternService.teachableFrom(sources, _catalog);
    expect([for (final item in teachable) item.bank.name], ['Tsehay Bank']);
  });
}
