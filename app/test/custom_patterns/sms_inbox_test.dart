import 'package:another_telephony/telephony.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform/platform.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/sms_inbox.dart';

Bank _bank(int id, List<String> codes) =>
    Bank(id: id, name: codes.first, shortName: codes.first, codes: codes, image: '');

/// What Android answers: rows of text, for `address = ? AND date >= ?`.
class _Phone {
  _Phone(this.rows, {this.hasSim = true});

  final List<Map<String, String>> rows;

  /// Some phones have no column for the SIM.
  final bool hasSim;
  final List<List<String>> asked = [];

  SmsInbox inbox() {
    const channel = MethodChannel('a made-up phone');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getAllInboxSms');
      final arguments = call.arguments as Map;
      final columns = (arguments['projection'] as List).cast<String>();
      if (columns.contains('sub_id') && !hasSim) {
        throw PlatformException(code: 'failed_to_fetch_sms');
      }
      final wanted =
          (arguments['selection_args'] as List?)?.cast<String>() ?? const [];
      asked.add(wanted);
      final selection = arguments['selection'] as String?;
      if (selection != null) {
        expect(
          selection.trim().split(RegExp(r'\s+')).join(' '),
          wanted.length == 1 ? 'address = ?' : 'address = ? AND date >= ?',
        );
      }
      final found = [
        for (final row in rows)
          if (wanted.isEmpty ||
              row['address'] == wanted[0] &&
                  (wanted.length == 1 ||
                      int.parse(row['date']!) >= int.parse(wanted[1])))
            {for (final column in columns) column: row[column]},
      ];
      if (arguments['sort_order'] == 'date DESC') {
        found.sort(
          (a, b) => int.parse(b['date']!).compareTo(int.parse(a['date']!)),
        );
      }
      return found;
    });
    return SmsInbox(
      telephony: Telephony.private(
        channel,
        FakePlatform(operatingSystem: 'android'),
      ),
    );
  }
}

Map<String, String> _row(int id, String address, int date) => {
      '_id': '$id',
      'address': address,
      'body': 'Message $id',
      'date': '$date',
      'sub_id': '2',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final siinqee = _bank(28, ['Siinqee Bank']);
  final cbe = _bank(1, ['CBE']);
  final cbeBirr = _bank(37, ['CBE Birr']);
  final banks = [siinqee, cbe, cbeBirr];
  final rows = [
    _row(1, 'Siinqee Bank', 100),
    _row(2, 'SiinqeeBank', 300),
    _row(3, 'CBE Birr', 250),
    _row(4, 'SIINQEE BANK', 200),
    _row(5, 'CBE', 400),
    _row(6, '+251911000000', 500),
  ];

  test("a bank's messages, whichever way it writes its name", () async {
    final phone = _Phone(rows);
    final inbox = phone.inbox();
    final messages = await inbox.ofBank(siinqee, allBanks: banks);
    expect([for (final sms in messages) sms.id], [2, 4, 1],
        reason: 'newest first');
    expect(messages.first.address, 'SiinqeeBank');
    expect(messages.first.date, DateTime.fromMillisecondsSinceEpoch(300));
    expect(messages.first.subscriptionId, 2);
    // First who sent anything, then each of the bank's own.
    expect(phone.asked, [
      <String>[],
      ['Siinqee Bank'],
      ['SiinqeeBank'],
      ['SIINQEE BANK'],
    ]);
  });

  test('another bank whose name begins the same keeps its own', () async {
    final inbox = _Phone(rows).inbox();
    final messages = await inbox.ofBank(cbe, allBanks: banks);
    expect([for (final sms in messages) sms.id], [5]);
  });

  test('from a day on', () async {
    final inbox = _Phone(rows).inbox();
    final messages = await inbox.ofBank(
      siinqee,
      allBanks: banks,
      since: DateTime.fromMillisecondsSinceEpoch(200),
    );
    expect([for (final sms in messages) sms.id], [2, 4]);
  });

  test("a phone that doesn't say which SIM it was", () async {
    final inbox = _Phone(rows, hasSim: false).inbox();
    final messages = await inbox.ofBank(siinqee, allBanks: banks);
    expect(messages, hasLength(3));
    expect(messages.first.subscriptionId, isNull);
  });

  test('every message, newest first', () async {
    final inbox = _Phone(rows, hasSim: false).inbox();
    expect([for (final sms in await inbox.all()) sms.id], [6, 5, 2, 3, 4, 1]);
  });
}
