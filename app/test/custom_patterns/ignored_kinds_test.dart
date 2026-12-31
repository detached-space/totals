import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'made_up_inbox.dart';

IgnoredSmsKind _kind(String scope, String sender, String body) =>
    IgnoredSmsKind(
      id: 1,
      scope: scope,
      sender: sender,
      exampleBody: body,
      createdAt: DateTime(2026, 12, 1),
    );

String _reminder(String name, String amount, String limit) =>
    'Dear $name,\nYour outstanding telebirr credit balance of ETB $amount is '
    'due TODAY. Your available limit is ETB $limit. Please deposit to your '
    'wallet account and pay your credit to avoid the 0.5% daily penalty fee.'
    '\nThank you for using telebirr';

String _airtime(String amount, String phone, String code) =>
    'Dear Customer\nYou have received ETB $amount airtime from $phone on '
    '25/11/2026 11:28:06. Your transaction number is $code.\nThank you for '
    'using telebirr';

const _payment = 'Dear ABEBE\nYou have received ETB 5,000.00 from SELAM '
    'TESFAYE(2519****5872) on 29/11/2026 13:59:21. Your transaction number is '
    'DKT9TAA6OF. Your current E-Money Account balance is ETB 6,566.35.\nThank '
    'you for using telebirr';

void main() {
  final telebirr = IgnoredSmsKinds([
    _kind('bank:6', '127', _reminder('ABEBE', '1,279.20', '0.00')),
    _kind('bank:6', '127', _airtime('15.00', '251900000000', 'DKP5MVRATV')),
  ]);

  bool ignored(IgnoredSmsKinds kinds, String body,
          {String scope = 'bank:6', String address = '127'}) =>
      kinds.match(scope: scope, address: address, body: body) != null;

  test('the same kind with other amounts, names and codes is ignored', () {
    expect(ignored(telebirr, _reminder('SELAM TESFAYE', '310.00', '50.00')),
        isTrue);
    expect(
      ignored(telebirr, _airtime('100.00', '251911223344', 'DH12AB34CD')),
      isTrue,
    );
  });

  test('a payment from the same bank never is', () {
    expect(ignored(telebirr, _payment), isFalse);
    // Money in worded much like the airtime one, but without "airtime".
    expect(
      ignored(
        telebirr,
        'Dear Customer\nYou have received ETB 15.00 from 251900000000 on '
        '25/11/2026 11:28:06. Your transaction number is DKP5MVRATV.\nThank '
        'you for using telebirr',
      ),
      isFalse,
    );
  });

  test('only for the bank or sender it was said for', () {
    expect(
      ignored(
        telebirr,
        _reminder('ABEBE', '200.00', '0.00'),
        scope: 'bank:8',
        address: 'MPESA',
      ),
      isFalse,
    );
    expect(IgnoredSmsKinds.none.isEmpty, isTrue);
    expect(
        ignored(IgnoredSmsKinds.none, _reminder('A', '1.00', '0.00')), isFalse);
  });

  test('a sender later taught as part of a bank keeps what was said', () {
    final kinds = IgnoredSmsKinds([
      _kind(
        'sender:dbsuperapp',
        'dbsuperapp',
        'Dear Customer, you have earned 2 Coins for receiving money from '
            'Other bank. Your total level up point balance is ETB 8.00!',
      ),
    ]);
    expect(
      ignored(
        kinds,
        'Dear Customer, you have earned 4 Coins for receiving money from '
        'Other bank. Your total level up point balance is ETB 12.00!',
        scope: 'bank:4',
        address: 'DB SuperApp',
      ),
      isTrue,
    );
  });

  test('in Amharic too: a reminder kind, not the payments worded like it', () {
    String reminder(String amount) =>
        'ውድ ደንበኛ የብድር ክፍያዎ ብር $amount ዛሬ ይጠናቀቃል። እባክዎ ሂሳብዎን '
        'ይሙሉ።';
    final kinds =
        IgnoredSmsKinds([_kind('bank:9', 'amharabank', reminder('500.00'))]);
    expect(
      ignored(kinds, reminder('1,250.00'), scope: 'bank:9', address: 'AMHARA'),
      isTrue,
    );
    expect(
      ignored(
        kinds,
        'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 1,250.00 ለአበበ ከበደ ተልኳል። ቀሪ '
        'ሂሳብዎ ብር 8,420.15 ነው።',
        scope: 'bank:9',
        address: 'AMHARA',
      ),
      isFalse,
    );
  });

  test('works out the bank from the sender', () {
    final banks = [
      Bank(
        id: 6,
        name: 'telebirr',
        shortName: 'telebirr',
        codes: const ['127'],
        image: '',
      ),
    ];
    expect(
      telebirr.matchMessage(
        address: '127',
        body: _reminder('HANA', '99.00', '1.00'),
        banks: banks,
      ),
      isNotNull,
    );
    expect(IgnoredSmsKinds.scopeFor('Some Sender', null), 'sender:somesender');
  });

  group('messages that taught answers read', () {
    const footer = 'Thank you for using Lakeside Bank.';
    const advert = 'Download our new app today.';
    String paid(int amount, String shop, String end) =>
        'Dear Abebe, you paid ETB $amount.00 to $shop. Ref LK26${amount}Q. Your '
        'balance is ETB ${5000 - amount}.00. $end';

    CustomSmsPattern taughtFrom(
      String body,
      Map<SmsTemplateField, String> taps, {
      DateTime? at,
    }) =>
        CustomSmsPattern(
          bankId: 14,
          senderId: 'LAKESIDE',
          regex: answers(body, taps, isCredit: false).regex,
          type: 'DEBIT',
          skeleton: '',
          hasAccount: false,
          exampleBody: body,
          createdAt: at ?? DateTime(2026, 12, 2),
        );
    const taps = {
      SmsTemplateField.amount: '112.00',
      SmsTemplateField.counterparty: 'SELAM CAFE',
      SmsTemplateField.reference: 'LK26112Q',
      SmsTemplateField.balance: '4888.00',
    };
    final lakeside = taughtFrom(paid(112, 'SELAM CAFE', footer), taps);

    bool keepsOut(CustomSmsPattern taught, String putAway, String body) =>
        IgnoredSmsKinds([_kind('bank:14', 'lakeside', putAway)])
            .keepsOut(taught: taught, address: 'LAKESIDE', body: body);

    test('a failed payment says nothing about the real ones', () {
      final failed = paid(114, 'GOFA GYM', 'Payment failed. $footer');
      expect(IgnoredSmsKinds.isAbout(lakeside, failed), isFalse);
      // Nor when all of them got a new last line since.
      final newFailed =
          paid(115, 'GOFA GYM', 'Payment failed. $footer $advert');
      for (final putAway in [failed, newFailed]) {
        expect(
          keepsOut(lakeside, putAway, paid(120, 'GOFA GYM', '$footer $advert')),
          isFalse,
        );
        expect(
          keepsOut(lakeside, putAway,
              paid(121, 'BOLE PHARMACY', 'Payment failed. $footer')),
          isTrue,
        );
      }
    });

    test('whatever the bank writes around them, real ones come in', () {
      const lines = [
        '',
        footer,
        'If this was not you, call 8000.',
        'Please do not share your PIN with anyone.',
        'If your payment failed, call 8000.',
        'Failed payments come back to you within 24 hours.',
        'Payments can not be reversed.',
        'ስለተጠቀሙ እናመሰግናለን።',
        'Download our new app from the Play Store and pay all your bills there.',
      ];
      const failures = [
        'Payment failed.',
        'The payment was not successful.',
        'The payment could not be completed.',
        'The shop could not take the payment, so nothing left your account.',
        'The payment is on hold.',
        'ክፍያው አልተሳካም።',
        'Declined.',
      ];
      for (final made in ['', 'The payment was successful.', 'ክፍያው ተሳክቷል።']) {
        for (final line in lines) {
          final taught =
              taughtFrom(paid(112, 'SELAM CAFE', '$made $line'), taps);
          for (final failure in failures) {
            for (final itsLine in lines) {
              final kinds = IgnoredSmsKinds([
                _later(paid(114, 'GOFA GYM', '$failure $itsLine')),
              ]);
              bool isKept(int amount, String end) => kinds.keepsOut(
                    taught: taught,
                    address: 'LAKESIDE',
                    body: paid(amount, 'BOLE PHARMACY', end),
                  );
              String all(String now) => 'taught with "$made $line", put away '
                  'with "$failure $itsLine", now "$now"';
              expect(isKept(121, '$failure $itsLine'), isTrue,
                  reason: all('$failure $itsLine'));
              for (final now in lines) {
                expect(isKept(120, '$made $now'), isFalse,
                    reason: all('$made $now'));
              }
            }
          }
        }
      }
    });

    test('nor does a reason that is another one each time', () {
      final low = paid(114, 'GOFA GYM', 'Payment failed: low balance. $footer');
      for (final end in [
        'Payment failed, the network was down. Please try again.',
        'The payment was declined by the shop. $footer',
        'The payment was not successful.',
      ]) {
        expect(keepsOut(lakeside, low, paid(121, 'SELAM CAFE', end)), isTrue);
      }
    });

    test('nor does one that says so in the middle', () {
      String moved(int amount, String how) =>
          'Dear Abebe, your transfer of ETB $amount.00 to SELAM CAFE was $how. '
          'Your balance is ETB ${5000 - amount}.00. $footer';
      final body = moved(112, 'successful');
      final taught = CustomSmsPattern(
        bankId: 14,
        senderId: 'LAKESIDE',
        // It takes any word there.
        regex: r'transfer of ETB (?<amount>[\d,.]+\d) to (?<receiver>.+?) was '
            r'\S+ Your balance is ETB (?<balance>[\d,.]+\d)',
        type: 'DEBIT',
        skeleton: '',
        hasAccount: false,
        exampleBody: body,
        createdAt: DateTime(2026, 12, 2),
      );
      final declined = moved(113, 'declined');
      expect(
        IgnoredSmsKinds.isAbout(
          taught,
          declined,
          others: [
            for (var n = 0; n < 8; n++)
              moved(120 + n, n % 3 == 1 ? 'declined' : 'successful'),
          ],
        ),
        isFalse,
      );
      expect(keepsOut(taught, declined, moved(150, 'declined')), isTrue);
      expect(keepsOut(taught, declined, moved(151, 'successful')), isFalse);
    });

    test('nor in words nobody here knows', () {
      final other = paid(114, 'GOFA GYM', 'Kaffaltiin hin milkoofne. $footer');
      final now = _later(other);
      final kinds = IgnoredSmsKinds([now]);
      bool isKept(String body) =>
          kinds.keepsOut(taught: lakeside, address: 'LAKESIDE', body: body);
      expect(
          isKept(paid(121, 'SELAM CAFE', 'Kaffaltiin hin milkoofne. $footer')),
          isTrue);
      expect(isKept(paid(120, 'SELAM CAFE', footer)), isFalse);
      expect(isKept(paid(120, 'SELAM CAFE', '$footer $advert')), isFalse);
    });

    test('another place in each of them is no other type', () {
      String taken(int amount, String place) =>
          'Dear Customer, Birr $amount.00 ATM cash withdrawal has been made '
          'from A/c No. 107xxxxxxx5678. The A/c Available Bal. is Birr '
          '${9000 - amount}.00. The transaction ATM location is $place.';
      const places = [
        'Bole Medhanealem', 'Edna Mall', 'Mexico Square', 'Sarbet', 'Piassa', //
      ];
      final all = [
        for (final (index, place) in places.indexed) taken(700 + index, place),
      ];
      final taught = taughtFrom(all.first, {
        SmsTemplateField.account: '107xxxxxxx5678',
        SmsTemplateField.amount: '700.00',
        SmsTemplateField.balance: '8300.00',
      });
      for (final body in all) {
        expect(IgnoredSmsKinds.isAbout(taught, body, others: all), isTrue);
      }
      expect(
        IgnoredSmsKinds.isAbout(
          taught,
          taken(800, 'Edna Mall. Transaction failed'),
          others: all,
        ),
        isFalse,
      );
      final failed = taken(800, 'Edna Mall. Transaction failed');
      expect(keepsOut(taught, failed, taken(801, 'Edna Mall')), isFalse);
      expect(
        keepsOut(taught, failed, taken(801, 'Sarbet. Transaction failed')),
        isTrue,
      );
      // Put away before it was taught: then it is a payment after all.
      expect(keepsOut(taught, all[1], taken(802, 'Edna Mall')), isFalse);
      // The answers aren't about one that says more than a place, in any words.
      for (final (place, more) in [
        ('Edna Mall', 'Cash returned to your account.'),
        ('Sarbet', 'Cash returned to your account.'),
        ('Piassa', 'ግብይቱ አልተሳካም።'),
        ('Piassa', 'አልተሳካም።'),
        ('Sarbet (cancelled)', ''),
        ('Sarbet cancelled', ''),
        ('Piassa (ተሰርዟል)', ''),
      ]) {
        final body = taken(800, '$place. $more');
        expect(
          IgnoredSmsKinds.isAbout(taught, body, others: [body, ...all]),
          isFalse,
          reason: body,
        );
      }
    });

    test('nor does one that says something else in the same place', () {
      // The bank began to write how a payment stands after the lesson.
      for (final (open, made) in [
        ('Payment status: Pending.', 'Payment status: Completed.'),
        ('The payment is on hold.', 'The payment is now complete.'),
        ('ክፍያው አልተሳካም።', 'ክፍያው ተሳክቷል።'),
      ]) {
        final kinds = IgnoredSmsKinds(
          [_later(paid(114, 'GOFA GYM', '$open $footer'))],
        );
        bool isKept(String end) => kinds.keepsOut(
              taught: lakeside,
              address: 'LAKESIDE',
              body: paid(121, 'BOLE PHARMACY', end),
            );
        expect(isKept('$open $footer'), isTrue, reason: open);
        expect(isKept('$made $footer'), isFalse, reason: made);
      }
    });

    test('a name that nobody tapped is no reason to hold one back', () {
      String to(int amount, String name) =>
          'Dear Abebe, you paid ETB $amount.00 to $name. Ref LK26${amount}Q. '
          'Your balance is ETB ${5000 - amount}.00. $footer';
      final taught = taughtFrom(
        to(112, 'SELAM TESFAYE KEBEDE'),
        const {SmsTemplateField.amount: '112.00'},
      );
      final kinds = IgnoredSmsKinds([_later(to(114, 'YANGO. Pending'))]);
      bool isKept(String body) =>
          kinds.keepsOut(taught: taught, address: 'LAKESIDE', body: body);
      expect(isKept(to(115, 'YANGO. Pending')), isTrue);
      for (final name in ['MARTA GIRMA ALEMU', 'ETHIO TELECOM', 'YANGO']) {
        expect(isKept(to(120, name)), isFalse, reason: name);
      }
    });

    test('answers about the same words take a "No" back', () {
      final taught =
          taughtFrom(paid(112, 'SELAM CAFE', '$footer $advert'), taps);
      bool isTakenBack(String end) => IgnoredSmsKinds([
            _later(paid(150, 'GOFA GYM', end)),
          ]).takenBackBy(taught).isNotEmpty;
      expect(isTakenBack('$footer $advert'), isTrue);
      // One that says more is something else, and so is one that says less: a
      // bank can send two SMS about one payment.
      for (final end in [
        'The payment is on hold. $footer $advert',
        footer,
        '',
      ]) {
        expect(isTakenBack(end), isFalse, reason: end);
      }
    });

    group('"Stop" takes the answers along', () {
      List<String> type(String Function(int day) end) => [
            for (var day = 20; day > 0; day--)
              paid(100 + day, ['GOFA GYM', 'SELAM CAFE'][day % 2], end(day)),
          ];

      test('when they are about such messages', () {
        // The bank writes another last line since a while.
        final all = type((day) => day > 12 ? advert : footer);
        for (final day in [20, 16, 8, 2]) {
          final body = all[20 - day];
          final near = [...all]..sort(
              (a, b) => (all.indexOf(a) - (20 - day))
                  .abs()
                  .compareTo((all.indexOf(b) - (20 - day)).abs()),
            );
          expect(
            IgnoredSmsKinds.isAbout(lakeside, body, others: near),
            isTrue,
            reason: body,
          );
        }
        // Nothing else to go by than the message they were given about.
        expect(
          IgnoredSmsKinds.isAbout(lakeside, paid(112, 'SELAM CAFE', footer)),
          isTrue,
        );
      });

      test('not when it is one that failed, in any words', () {
        for (final failure in [
          'Payment failed.',
          'The payment is on hold.',
          'Kaffaltiin hin milkoofne.',
          'ክፍያው አልተሳካም።',
        ]) {
          final body = paid(150, 'GOFA GYM', '$failure $footer');
          // Also when a third of them failed before.
          for (final all in [
            type((_) => footer),
            type((day) => day % 3 == 0 ? '$failure $footer' : footer),
          ]) {
            expect(
              IgnoredSmsKinds.isAbout(lakeside, body, others: [body, ...all]),
              isFalse,
              reason: failure,
            );
          }
          // Even when it's the one the answers were given about. From then on
          // only those that say the same are kept out.
          final taught =
              taughtFrom(paid(112, 'SELAM CAFE', '$failure $footer'), taps);
          expect(
            IgnoredSmsKinds.isAbout(
              taught,
              taught.exampleBody,
              others: [taught.exampleBody, ...type((_) => footer)],
            ),
            isFalse,
            reason: failure,
          );
          // The same when the user stops another one that says it.
          for (final stopped in [taught.exampleBody, body]) {
            final kinds = IgnoredSmsKinds([_later(stopped)]);
            bool isKept(String end) => kinds.keepsOut(
                  taught: taught,
                  address: 'LAKESIDE',
                  body: paid(151, 'BOLE PHARMACY', end),
                );
            expect(isKept('$failure $footer'), isTrue, reason: failure);
            expect(isKept(footer), isFalse, reason: failure);
            expect(isKept('The payment was made. $footer'), isFalse,
                reason: failure);
          }
        }
      });
    });
  });
}

IgnoredSmsKind _later(String body) => IgnoredSmsKind(
      id: 2,
      scope: 'bank:14',
      sender: 'lakeside',
      exampleBody: body,
      createdAt: DateTime(2026, 12, 3),
    );
