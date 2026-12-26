import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/utils/sms_transaction_source.dart';

/// A made-up bank that sends two SMS for one payment, worded like a real one
/// does: an alert about the account, with its number and balance, and a notice
/// about the transfer, with the name and the transaction number.
final Bank lakeside = Bank(
  id: 98,
  name: 'Lakeside Bank',
  shortName: 'Lakeside',
  codes: const ['LAKESIDE'],
  image: 'assets/images/lakeside.png',
  maskPattern: 4,
  uniformMasking: true,
);

final Account lakesideAccount = Account(
  accountNumber: '0070312370214201',
  bank: 98,
  balance: 0,
  accountHolderName: 'Abebe Kebede',
  isDefault: true,
);

String alertOut(
  String amount,
  String balance, {
  String account = '00703***70214201',
}) =>
    'Dear Customer, Your A/C $account has been Debited with ETB $amount ON '
    '12-AUG-26 11:49:06 AM. Available Balance:$balance. Thanks, Lakeside Bank!';

String alertIn(
  String amount,
  String balance, {
  String account = '00703***70214201',
}) =>
    'Dear Customer, Your A/C $account has been Credited with ETB $amount ON '
    '10-AUG-26 02:17:34 PM. Available Balance:$balance. Thanks, Lakeside Bank!';

String noticeOut(
  String amount,
  String name,
  String number, {
  String greeted = 'ABEBE KEBEDE ALEMU',
}) =>
    'Ref: $number. Dear $greeted, you have transfered ETB $amount to $name in '
    'Riverside Bank  on 2026-08-12 11:47:49. Thank You! Lakeside Bank.';

String noticeIn(
  String amount,
  String name,
  String number, {
  String greeted = 'ABEBE KEBEDE ALEMU',
}) =>
    'Ref: $number : Dear $greeted, you have successfully received ETB. $amount '
    'from $name on Mon Aug 10 14:16:40 EAT 2026.Thank you! Lakeside Bank\n'
    '2026-08-10 14:16:40';

/// A notice that shows nothing but the amount and the name, so two of them to
/// the same person are word for word the same.
String plainNotice(String amount, String name) =>
    'Dear customer, you have moved $amount Birr to $name. Thank you for '
    'banking with Lakeside.';

const String _money = r'\d[\d,]*(?:\.\d+)?';

/// How the four wordings (and the plain one) are read. Written out here, so
/// these tests don't depend on how teaching builds a pattern.
final List<SmsPattern> lakesidePatterns = [
  lakesidePattern(
    'DEBIT',
    'Your A/C (?<account>[\\d*]+) has been Debited with ETB (?<amount>$_money) '
        'ON [^.]*?\\. Available Balance:(?<balance>$_money)',
  ),
  lakesidePattern(
    'CREDIT',
    'Your A/C (?<account>[\\d*]+) has been Credited with ETB '
        '(?<amount>$_money) ON [^.]*?\\. Available Balance:(?<balance>$_money)',
  ),
  lakesidePattern(
    'DEBIT',
    'Ref: (?<reference>[A-Z0-9]+)\\. Dear [^,]+, you have transfered ETB '
        '(?<amount>$_money) to (?<receiver>.+?) in ',
  ),
  lakesidePattern(
    'CREDIT',
    'Ref: (?<reference>[A-Z0-9]+) : Dear [^,]+, you have successfully received '
        'ETB\\. (?<amount>$_money) from (?<sender>.+?) on ',
  ),
  lakesidePattern(
    'DEBIT',
    'you have moved (?<amount>$_money) Birr to (?<receiver>.+?)\\. Thank you',
  ),
];

SmsPattern lakesidePattern(String type, String regex) => SmsPattern(
      bankId: lakeside.id,
      senderId: 'LAKESIDE',
      regex: regex,
      type: type,
      description: '${CustomSmsPattern.descriptionPrefix}$type',
      refRequired: false,
      hasAccount: regex.contains('(?<account>'),
    );

/// The patterns as somebody taught them.
List<CustomSmsPattern> taughtLakesidePatterns() => [
      for (final pattern in lakesidePatterns)
        CustomSmsPattern(
          bankId: pattern.bankId,
          senderId: pattern.senderId,
          regex: pattern.regex,
          type: pattern.type,
          skeleton: pattern.type,
          hasAccount: pattern.hasAccount == true,
          exampleBody: '',
          createdAt: DateTime(2026, 8, 1),
        ),
    ];

/// What [body] says, put together the way the imports do it.
Future<SmsReading> readSms(
  String body,
  DateTime at, {
  int? id,
  List<Account>? accounts,
  Bank? bank,
  List<SmsPattern>? patterns,
}) async {
  final smsBank = bank ?? lakeside;
  final registered = accounts ?? [lakesideAccount];
  final details = (await PatternParser.extractTransactionDetails(
    body,
    smsBank.codes.first,
    at,
    patterns ?? lakesidePatterns,
    banks: [smsBank],
  ))!;
  final source = SmsTransactionSource.fromParts(
    bankId: smsBank.id,
    messageId: id,
    senderAddress: smsBank.codes.first,
    body: body,
    dateMillis: at.millisecondsSinceEpoch,
  );
  details.addAll(source.toJson());
  details['reference'] = source.scopeReference(
    bankId: smsBank.id,
    reference: details['reference'] as String?,
    transactionType: details['type'] as String?,
  );
  details['time'] = at.toIso8601String();
  details['ownerAccountNumber'] = resolveSmsOwnership(
    bank: smsBank,
    accounts: registered,
    messageBody: body,
    parsedAccountNumber: details['accountNumber'] as String?,
  )?.accountNumber;
  return SmsReading.fromDetails(
    details,
    body: body,
    bank: smsBank,
    accounts: registered,
  );
}
