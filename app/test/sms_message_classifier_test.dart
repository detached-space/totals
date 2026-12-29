import 'package:flutter_test/flutter_test.dart';
import 'package:totals/utils/sms_message_classifier.dart';

void main() {
  test('classifies Telebirr ATM authorization notices as non-transactions', () {
    const body =
        'Dear Customer, Your ATM withdraw secret code is 671826 with amount '
        'of ETB 1,000.00.';

    expect(SmsMessageClassifier.isTelebirrAtmAuthorization(body), isTrue);
    expect(
      SmsMessageClassifier.telebirrAtmAuthorizationCode(body),
      '671826',
    );
  });

  test('does not classify the completed ATM withdrawal as authorization', () {
    expect(
      SmsMessageClassifier.isTelebirrAtmAuthorization(
        'Dear EYOSIAS The request to withdraw ETB 1,000.00 from your '
        'telebirr account 251957063583 via secret code 671826 using an ATM '
        'with transaction number CFS07I3GTC is successfully completed.',
      ),
      isFalse,
    );
  });

  test('classifies a Telebirr airtime receipt as a non-ledger message', () {
    const body = '''Dear Customer
You have received ETB 50.00 airtime from 251920945085 on 14/04/2026 11:13:19.
Your transaction number is DDE1UM6GVL.
Thank you for using telebirr''';

    expect(SmsMessageClassifier.isTelebirrAirtimeReceipt(body), isTrue);
    expect(
      SmsMessageClassifier.telebirrAirtimeReceiptReference(body),
      'DDE1UM6GVL',
    );
  });

  test('keeps the sender-side airtime recharge as a debit transaction', () {
    const body = '''Dear KIDIST
You have recharged ETB 50.00 airtime for 920945085 on 14/04/2026 11:13:19.
Your transaction number is DDE1UM6GVL. Your current balance is ETB 1,742.84.''';

    expect(SmsMessageClassifier.isTelebirrAirtimeReceipt(body), isFalse);
  });

  test('knows a message that only hands over a code', () {
    for (final body in const [
      'Your OTP to pay ETB 50.00 is 874392. Do not share it.',
      'Dear Customer, OTP 874392 is for ETB 500.00 at SHOP.',
      'Use one time PIN: 874 392 to pay ETB 20',
      'Dear Customer, 874392 is your telebirr verification code.',
      'Your verification code is874392',
      'G-874392 is your Google verification code.',
      'Your ATM withdraw secret code is 874392 with amount of ETB 1,000.00.',
      'የክፍያ ማረጋገጫ ኮድዎ 874392 ነው።',
      'የአንድ ጊዜ የይለፍ ቃልዎ፦874392 ነው።',
    ]) {
      expect(SmsMessageClassifier.isVerification(body), isTrue, reason: body);
    }
  });

  test('money that has moved is no code, whatever else the message names', () {
    for (final body in const [
      'The request to withdraw ETB 1,000.00 from your telebirr account '
          '251900000000 via secret code 874392 on 2026-11-05 10:00:00 with '
          'transaction number CFS00A0AAA is successfully completed.',
      'Dear Abebe, You have paid ETB 300.00 to Shop via OTP for Order, order '
          'no 12 on 12/05/2026 12:30:11. For receipt: https://a.et/?id=874392',
      'Received ETB 45.00, balance ETB 660.00. Your confirmation code is '
          '874392.',
      'Your account was debited with ETB 45.00. Never share your OTP.',
      'Your access code expires on 2026-12-05.',
    ]) {
      expect(SmsMessageClassifier.isVerification(body), isFalse, reason: body);
    }
  });
}
