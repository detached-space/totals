import 'dart:math' as math;

import 'package:totals/utils/sms_template_builder.dart';

/// Made-up banks, worded the way banks here word their messages, and a phone
/// full of messages from them. For `bank_wordings_test.dart`.
///
/// In a wording, `[a|C]` is a part the person taps: `c` the account, `a` the
/// amount, `n` the name, `b` the balance, `f` the fee, `v` VAT, `o` another
/// fee and `r` the transaction number. `{date}` changes from message to
/// message and answers no question. What stands after the bar or in the
/// braces is made up by [_Maker]; anything else is used as it is.
class BankWording {
  const BankWording(this.account, this.types);

  /// The person's account number, the way this bank shows it.
  final String account;
  final List<MessageType> types;
}

class MessageType {
  const MessageType.moneyIn(this.weight, this.text) : isCredit = true;
  const MessageType.moneyOut(this.weight, this.text) : isCredit = false;

  final bool isCredit;

  /// How often it comes, next to the bank's other types.
  final int weight;
  final String text;
}

/// A message with the right answers to every question about it.
class MadeUpMessage {
  const MadeUpMessage({
    required this.body,
    required this.isCredit,
    required this.parts,
    required this.type,
  });

  final String body;
  final bool isCredit;

  /// Where each part stands in [body].
  final Map<SmsTemplateField, ({int start, int end})> parts;

  /// Which of the bank's types it is.
  final int type;

  String? valueOf(SmsTemplateField field) {
    final part = parts[field];
    return part == null ? null : body.substring(part.start, part.end);
  }
}

/// [count] messages from [bank], newest first. The same [seed] gives the same
/// phone.
List<MadeUpMessage> madeUpInbox(BankWording bank, int count, int seed) {
  final maker = _Maker(bank, seed);
  final bag = [
    for (final (index, type) in bank.types.indexed)
      for (var k = 0; k < type.weight; k++) index,
  ];
  return [
    for (var k = 0; k < count; k++) maker.message(maker.pick(bag)),
  ];
}

/// [each] messages of every type of [bank], shuffled.
List<MadeUpMessage> madeUpMix(BankWording bank, int each, int seed) {
  final maker = _Maker(bank, seed);
  return [
    for (var k = 0; k < each; k++)
      for (var index = 0; index < bank.types.length; index++)
        maker.message(index),
  ]..shuffle(maker.random);
}

const Map<String, SmsTemplateField> _parts = {
  'c': SmsTemplateField.account,
  'a': SmsTemplateField.amount,
  'n': SmsTemplateField.counterparty,
  'b': SmsTemplateField.balance,
  'f': SmsTemplateField.fee,
  'v': SmsTemplateField.vat,
  'o': SmsTemplateField.otherFee,
  'r': SmsTemplateField.reference,
};

class _Maker {
  _Maker(this.bank, int seed) : random = math.Random(seed) {
    // People pay the same few people over and over.
    _regulars = List.generate(4 + random.nextInt(5), (_) => _person());
  }

  final BankWording bank;
  final math.Random random;
  late final List<String> _regulars;

  T pick<T>(List<T> list) => list[random.nextInt(list.length)];

  static final RegExp _slot = RegExp(r'\[([canbfvor])\|([^\]]+)\]|\{(\w+)\}');

  MadeUpMessage message(int index) {
    final type = bank.types[index];
    final body = StringBuffer();
    final parts = <SmsTemplateField, ({int start, int end})>{};
    var last = 0;
    for (final match in _slot.allMatches(type.text)) {
      body.write(type.text.substring(last, match.start));
      last = match.end;
      if (match.group(3) case final filler?) {
        body.write(_make(filler));
        continue;
      }
      final value = _make(match.group(2)!);
      final start = body.length;
      body.write(value);
      parts[_parts[match.group(1)]!] = (start: start, end: body.length);
    }
    body.write(type.text.substring(last));
    return MadeUpMessage(
      body: body.toString(),
      isCredit: type.isCredit,
      parts: parts,
      type: index,
    );
  }

  String _make(String kind) => switch (kind) {
        'ACC' => bank.account,
        // Amounts: with cents, whole with commas, whole and plain, small.
        'C' => _money(_cents()),
        'W' => _commas(_whole().toString()),
        'P' => _whole().toString(),
        'S' => pick(const [
            '0.00', '0.50', '1.00', '1.50', '2.00', '5.00', '0.75', '0.25', //
            '7.00', '10.00', '1.05', '5.75',
          ]),
        'F' => pick(const ['5', '10', '15', '0', '2']),
        // People, shops and places.
        'me' => 'Almaz',
        'ME' => 'ALMAZ TADESSE BEKELE',
        'N' => _who(),
        'NU' => _who().toUpperCase(),
        'N3' => '${_who()} ${pick(_lastNames)}',
        'NU3' => '${_who()} ${pick(_lastNames)}'.toUpperCase(),
        'M' => pick(_shops),
        'Na' => pick(_amharicNames),
        'toNa' => 'ለ${pick(_amharicNames)}',
        'fromNa' => 'ከ${pick(_amharicNames)}',
        'bank' => pick(_banks),
        'desk' => pick(_desks),
        'place' => pick(_places),
        'branch' => pick(_branches),
        'why' => pick(_reasons),
        // Numbers and codes.
        'FT' => 'FT2${_digits(4)}${_code(5)}',
        'EC' => 'EC1000${_digits(8)}',
        'R10' => _code(10),
        'R12' => '${_digits(3)}${_code(9)}',
        'D12' => _digits(12),
        'd2' => _digits(2),
        'd4' => _digits(4),
        'd6' => _digits(6),
        'd8' => _digits(8),
        'd13' => '1000${_digits(9)}',
        // Dates and times.
        'dmy' => '${_two(_day())}/${_two(_month())}/2026',
        'dmy2' => '${_day()}/${_month()}/26',
        'dots' => '${_two(_day())}.${_two(_month())}.2026',
        'ymd' => '2026-${_two(_month())}-${_two(_day())}',
        'dMonY' => '${_two(_day())}-${pick(_months)}-2026',
        'dMonyy' => '${_two(_day())}-${pick(_months).toUpperCase()}-26',
        'dMON' => '${_two(_day())} ${pick(_months).toUpperCase()} 2026',
        'eat' => '${pick(_weekdays)} ${pick(_months)} ${_two(_day())} '
            '${_time()} EAT 2026',
        'hms' => _time(),
        'hm' => '${1 + random.nextInt(12)}:${_two(random.nextInt(60))}',
        'ap' => pick(const ['AM', 'PM']),
        _ => kind,
      };

  String _person() => '${pick(_firstNames)} ${pick(_lastNames)}';
  String _who() => random.nextDouble() < 0.6 ? pick(_regulars) : _person();

  double _cents() {
    final share = random.nextDouble();
    if (share < 0.35) return (random.nextInt(90) + 1) * 50;
    if (share < 0.5) return (random.nextInt(40) + 1) * 1000;
    return random.nextInt(900000) / 100 + 5;
  }

  int _whole() {
    final share = random.nextDouble();
    if (share < 0.5) return (random.nextInt(90) + 1) * 50;
    if (share < 0.8) return (random.nextInt(40) + 1) * 1000;
    return random.nextInt(5000) + 5;
  }

  static String _money(double value) {
    final [whole, cents] = value.toStringAsFixed(2).split('.');
    return '${_commas(whole)}.$cents';
  }

  static String _commas(String whole) => whole.replaceAllMapped(
        RegExp(r'(\d)(?=(?:\d{3})+$)'),
        (match) => '${match[1]},',
      );

  String _digits(int count) =>
      [for (var k = 0; k < count; k++) random.nextInt(10)].join();
  String _code(int count) => [
        for (var k = 0; k < count; k++)
          '0123456789ABCDEFGHJKLMNPQRSTUVWXYZ'[random.nextInt(34)],
      ].join();
  int _day() => 1 + random.nextInt(28);
  int _month() => 1 + random.nextInt(12);
  String _time() => '${_two(1 + random.nextInt(12))}:'
      '${_two(random.nextInt(60))}:${_two(random.nextInt(60))}';
  static String _two(int value) => '$value'.padLeft(2, '0');

  static const _firstNames = [
    'Abebe', 'Hana', 'Dawit', 'Selam', 'Yonas', 'Marta', 'Kaleb', 'Rahel', //
    'Samuel', 'Liya', 'Mulu', 'Girma', 'Tigist', 'Bereket', 'Eden',
  ];
  static const _lastNames = [
    'Kebede', 'Tesfaye', 'Alemu', 'Bekele', 'Haile', 'Tadesse', 'Assefa', //
    'Desta', 'Mekonnen', 'Wolde', 'Girma', 'Ayele',
  ];
  static const _amharicNames = [
    'አበበ ከበደ', 'ሰላም ተስፋዬ', 'ዳዊት አለሙ', 'ሃና ግርማ', 'ሙሉ በቀለ', //
    'ሰላም ካፌ', 'ሸዋ ሱፐርማርኬት', 'ማርታ ኃይሌ',
  ];
  static const _shops = [
    'Lakeside Supermarket', 'Sunrise Telecom', 'Hilltop Cafe PLC', //
    'Riverside Fuel Station', 'Corner Coffee', 'Green Mart', 'City Transport',
    'Garden Market PLC',
  ];
  static const _banks = [
    'Highland Bank of Ethiopia', 'Lakeside Bank', 'Riverside Bank', //
    'Bank of Sunrise', 'Hilltop Bank',
  ];
  static const _desks = [
    'Head Office desk', 'Temporary Deposit Customer Account', //
    'Inter- Bank Settlement', 'Bole Branch', 'Piassa Branch', 'CMC Branch',
  ];
  static const _places = [
    'Bole Medhanealem', 'Kazanchis Branch', 'Edna Mall', 'Sarbet', //
    'Mexico Square', 'Megenagna',
  ];
  static const _branches = [
    'Bole', 'Piassa', 'Merkato', 'Sarbet', 'Megenagna', 'Kazanchis', 'CMC', //
    'Gerji', 'Ayat', 'Lideta', 'Gullele', 'Akaki',
  ];
  static const _reasons = [
    'rent', 'food', 'school fee', 'salary', 'coffee', 'a gift', 'transport', //
    'medicine', 'the wedding', 'monthly saving', 'fuel', 'house rent',
  ];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', //
    'Nov', 'Dec',
  ];
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
}

const Map<String, BankWording> allWordings = {
  ...bankWordings,
  ...trickyWordings,
};

/// The banks, by what is special about how they write.
const Map<String, BankWording> bankWordings = {
  'greets by name, fees with VAT': BankWording('1*********5678', [
    MessageType.moneyIn(5,
        'Dear {me} your Account [c|ACC] has been Credited with ETB [a|C]. Your Current Balance is ETB [b|C]. Thank you for Banking with us! https://receipts.example.et/slip/{FT}&12345678'),
    MessageType.moneyOut(6,
        'Dear {me}, You have transfered ETB [a|C] to [n|N] on {dmy} at {hms} from your account [c|ACC]. Your account has been debited with a S.charge of ETB [f|S] and  15% VAT of ETB[v|S], with a total of ETB{C}. Your Current Balance is ETB [b|C]. Thank you for Banking with us! https://receipts.example.et/?id={FT}12345678'),
    MessageType.moneyOut(4,
        'Dear {me} your Account [c|ACC] has been debited with ETB [a|C] . Service charge of  ETB [f|S] and VAT(15%) of ETB[v|S] with a total of ETB {C}. Your Current Balance is ETB [b|C]. Thank you for Banking with us! https://receipts.example.et/?id={FT}12345678'),
    MessageType.moneyOut(3,
        'Dear {me} your Account [c|ACC] has been debited with ETB [a|C]. Your Current Balance is ETB [b|C]. Thank you for Banking with us! https://receipts.example.et/?id={FT}12345678'),
    MessageType.moneyOut(1,
        'Dear {me} your Account [c|ACC] has been debited with ETB [a|C] including Service charge ETB[f|S] and VAT(15%) ETB[v|S]. Your Current Balance is ETB [b|C]. Thank you for Banking with us!'),
    MessageType.moneyOut(1,
        'Dear {me} your Account [c|ACC] has been debited for [n|M] with ETB [a|C] including Service charge ETB[f|S] and VAT(15%) ETB[v|S]. Your Current Balance is ETB [b|C]. Thank you for Banking with us! https://receipts.example.et/slip/{FT}'),
    MessageType.moneyIn(3,
        'Dear {me}, You have received ETB [a|C] from account 1*********{d4} ([n|N]) to your account [c|ACC]. Your current balance is ETB [b|C]. Thank you for Banking with us! https://receipts.example.et/{FT}'),
    MessageType.moneyOut(3,
        'Dear {me}, You have successfully transferred ETB [a|C] from account [c|ACC] to account 1*********{d4} ([n|N]). Service charge of ETB [f|S] and VAT(15%) of ETB [v|S] and Disaster Recovery(5%) of [o|S] with total of ETB {C}. Your current balance is ETB [b|C]. https://receipts.example.et/{FT}'),
  ]),
  'account hidden with x': BankWording('01304xxxxx5678', [
    MessageType.moneyOut(4,
        'Dear Customer, your account [c|ACC] has been debited with ETB [a|C] on {ymd} {hms}. Your current balance is ETB [b|C]. Thank you for using Lakeside Bank. https://pay.example.et/{R12}'),
    MessageType.moneyIn(3,
        'Dear Customer, your Account [c|ACC] has been Credited with ETB [a|C] by [n|N] on {ymd}. Your balance now is ETB [b|C]. Thank you for banking with Lakeside Bank.'),
    MessageType.moneyOut(2,
        'Dear Customer, Wallet Transfer of [a|C] ETB to [n|N] - 2519{d8} is successful. Your Balance is ETB [b|C]. Receipt Link: https://pay.example.et/{R12}'),
    MessageType.moneyOut(1,
        'Dear Customer, Merchant payment of [a|C] ETB to [n|M]. Ref [r|D12]. Receipt Link: https://pay.example.et/{R12}'),
    MessageType.moneyIn(1,
        'A deposit of ETB [a|C] was made to your a/c [c|ACC] on {ymd}. Your balance now is ETB [b|C]. Lakeside Bank'),
    MessageType.moneyOut(1,
        'A withdrawal of ETB [a|C] was made from your a/c [c|ACC] on {ymd}. Your balance now is ETB [b|C]. Lakeside Bank'),
    MessageType.moneyIn(1,
        'Dear Customer, ETB [a|C] has been credited to your account on {ymd}. Txn ID: [r|R10]. Your balance is now ETB [b|C]. Lakeside Bank'),
  ]),
  'a minus glued to the currency': BankWording('01304xxxxx5678', [
    MessageType.moneyOut(4,
        'Dear Customer, your Account [c|ACC] has been debited with ETB-[a|C] value date {ymd} applied on {ymd} {hms}. Current balance: ETB[b|C]. Lakeside Bank'),
    MessageType.moneyIn(3,
        'Dear Customer, your Account [c|ACC] has been Credited with ETB [a|C] by [n|N] on {ymd}. Your balance now is ETB [b|C]. Thank you for banking with Lakeside Bank.'),
  ]),
  'a full stop glued to the currency': BankWording('1*****78', [
    MessageType.moneyOut(5,
        'Dear {me}, your account [c|ACC] was debited with ETB [a|C]. Available Balance: ETB [b|C]. Receipt: https://cs.example.et/slip/?trx={FT}12345'),
    MessageType.moneyIn(4,
        'Dear {me}, your account [c|ACC] was credited with ETB [a|C] by [n|N]. Available Balance: ETB [b|C]. Receipt: https://cs.example.et/slip/?trx={FT}12345'),
    MessageType.moneyIn(1,
        'Dear Customer, [n|N] transferred you Br.[a|W] to your account [c|ACC]. Thank you for choosing Hilltop Bank.'),
  ]),
  'Amharic, in and out by one word': BankWording('1*****78', [
    MessageType.moneyIn(3,
        'ውድ ደንበኛ ወደ ሂሳብ ቁጥርዎ [c|ACC] [a|C] ብር በ{dmy} ገቢ ተደርጓል። ያለዎት ቀሪ ሂሳብ ብር [b|C] ነው። ሐይቅ ባንክ'),
    MessageType.moneyOut(4,
        'ውድ ደንበኛ ከሂሳብ ቁጥርዎ [c|ACC] [a|C] ብር በ{dmy} ወጪ ተደርጓል። ያለዎት ቀሪ ሂሳብ ብር [b|C] ነው። ሐይቅ ባንክ'),
  ]),
  'account in quotes': BankWording('5107******011', [
    MessageType.moneyOut(6,
        "Dear Customer, your account '[c|ACC]' is debited with ETB [a|C] on {dmy} at {hms} {ap}. Your current balance is ETB [b|C]. Thank you for banking with Riverside Bank."),
    MessageType.moneyIn(3,
        "Dear Customer, your account '[c|ACC]' has been credited with ETB [a|C] on {dmy} at {hms} {ap}. Your current balance is ETB [b|C]. Thank you for banking with Riverside Bank."),
    MessageType.moneyIn(2,
        "Dear Customer, [n|NU] has transferred ETB [a|C] to your account '[c|ACC]' on {dmy} at {hms} {ap}. Your current balance is ETB [b|C]. Thank you for banking with Riverside Bank."),
    MessageType.moneyIn(1,
        "Dear Customer, [n|NU] has deposited ETB [a|C] to your account '[c|ACC]' on {dmy} at {hms} {ap}. Your current balance is ETB [b|C]. Thank you for banking with Riverside Bank."),
    MessageType.moneyOut(1,
        "Dear Customer, You have withdrawn ETB [a|C] from your account '[c|ACC]' on {dmy} at {hms} {ap}. Your current balance is ETB [b|C]. Thank you for banking with Riverside Bank."),
  ]),
  "a bank's new app": BankWording('5107******011', [
    MessageType.moneyOut(6,
        'Dear {me}, ETB [a|C] has been debited from your account [c|ACC] to [n|N] on {ymd} at {hms}. Your current balance is ETB [b|C]. Download receipt: https://receipt.example.et/receipt/{R12}'),
    MessageType.moneyOut(3,
        'Dear {me}, your account [c|ACC] has been debited with ETB [a|C] for [n|M] on {ymd} at {hms}. Your current balance is ETB [b|C]. Download receipt: https://receipt.example.et/receipt/{R12}'),
  ]),
  'whole fees, and the bank after the name': BankWording('5107******011', [
    MessageType.moneyOut(5,
        'Dear {me}, you have successfully transferred ETB [a|C] from your account [c|ACC] to [n|N3] tele birr account +2519{d8} on {ymd} at {hms} with transaction reference [r|R12]. The service charge is ETB [f|F], VAT (15%) ETB [v|S] and DRRF (5%) ETB [o|S]. Your current balance is ETB [b|C].\nDownload receipt: https://receipts.example.et/receipt/{R12}\nShare us your feedback: https://forms.example.et/feedback\nContact us on: 6333\nThank you for using Lakeside Super app'),
    MessageType.moneyOut(2,
        'Dear {me}, you have successfully transferred ETB [a|C] from your account [c|ACC] to [n|N3] {bank} account {d13} on {ymd} at {hms} with transaction reference [r|R12]. The service charge is ETB [f|F], VAT (15%) ETB [v|S] and DRRF (5%) ETB [o|S]. Your current balance is ETB [b|C].\nThank you for using Lakeside Super app'),
    MessageType.moneyOut(2,
        'Dear {me}, you have successfully transferred ETB [a|C] from your account [c|ACC] to [n|N3] {bank} account {d13} on {ymd} at {hms} with transaction reference [r|R12]. Your current balance is ETB [b|C].\nThank you for using Lakeside Super app'),
  ]),
  'made from and made to': BankWording('107xxxxxxx5678', [
    MessageType.moneyOut(4,
        'Dear Customer, Birr [a|C] ATM cash withdrawal has been made from A/c No. [c|ACC] on {dMonY}. The A/c Available Bal. is Birr [b|C]. The transaction ATM location is {place}.'),
    MessageType.moneyOut(2,
        'Dear Customer, Birr [a|C] POS transaction has been made from A/c No. [c|ACC] on {dMonY}. The A/c Available Bal. is Birr [b|C].'),
    MessageType.moneyIn(2,
        'Dear Customer, Birr [a|C] Inward RTGS transfer from [n|M] has been made to A/c No. [c|ACC] on {dMonY}. The A/c Available Bal. is Birr [b|C].'),
    MessageType.moneyIn(1,
        'Dear Customer, Birr [a|C] Cash deposit has been made to A/c No. [c|ACC] on {dMonY}. The A/c Available Bal. is Birr [b|C].'),
    MessageType.moneyIn(3,
        'Dear Customer, Your account [c|ACC] has been credited with ETB [a|C] from [n|N] with reference [r|R12] on {dMonY}. Your Current Balance is ETB [b|C].'),
    MessageType.moneyOut(3,
        'Dear Customer, Your account [c|ACC] has been debited with ETB [a|C] to [n|N] with reference [r|R12] on {dMonY}. Your Current Balance is ETB [b|C]. To download the receipt https://share.example.et/ft/{R12}/pdf'),
  ]),
  'a wallet, lines and fees': BankWording('251911000111', [
    MessageType.moneyOut(5,
        'Dear {me}\nYou have transferred ETB [a|C] to [n|N] (2519****{d4}) on {dmy} {hms}. Your transaction number is [r|R10]. The service fee is  ETB [f|S] and  15% VAT on the service fee is ETB [v|S]. Your current E-Money Account  balance is ETB [b|C]. To download your payment information please click this link: https://info.example.et/receipt/{R10}.\n\nThank you for using QuickBirr\nSunrise telecom'),
    MessageType.moneyIn(3,
        'Dear {me}\nYou have received ETB [a|C] from [n|N](2519****{d4})  on {dmy} {hms}. Your transaction number is [r|R10]. Your current E-Money Account balance is ETB [b|C].\nThank you for using QuickBirr\nSunrise telecom'),
    MessageType.moneyOut(3,
        'Dear {me}\nYou have paid ETB [a|C] for goods purchased from {d6} - [n|M] on {dmy} {hms}. Your transaction number is  [r|R10]. Your current balance is ETB [b|C].\nTo download your payment information please click this link: https://info.example.et/receipt/{R10}\nThank you for using QuickBirr\nSunrise telecom'),
    MessageType.moneyOut(2,
        'Dear {me}\nYou have recharged ETB [a|C] airtime for 9{d8} on {dmy} {hms}. Your transaction number is [r|R10]. Your current balance is ETB [b|C].\nThank you for using QuickBirr'),
    MessageType.moneyIn(1,
        'Dear {me}\nYou have received  ETB [a|C] by transaction number [r|R10] on {ymd} {hms} from {bank} to your QuickBirr account [c|ACC] - {N}. Your current balance is ETB [b|C].\nThank you for using QuickBirr'),
    MessageType.moneyOut(1,
        'Dear {me}\nYou have transferred ETB [a|C] successfully from your QuickBirr account [c|ACC] to {bank} account number {d13} on {dmy} {hms}. Your QuickBirr transaction number is [r|R10] and your bank transaction number is {FT}. The service fee is  ETB [f|S] and  15% VAT on the service fee is ETB [v|S]. Your current balance is ETB [b|C]. Thank you for using QuickBirr'),
  ]),
  'a wallet, fees in some only': BankWording('', [
    MessageType.moneyOut(5,
        'Dear {me}\nYou have transferred ETB [a|C] to [n|N] (2519****{d4}) on {dmy} {hms}. Your transaction number is [r|R10]. The service fee is  ETB [f|S] and  15% VAT on the service fee is ETB [v|S]. Your current E-Money Account  balance is ETB [b|C]. To download your payment information please click this link: https://info.example.et/receipt/{R10}.\n\nThank you for using QuickBirr\nSunrise telecom'),
    MessageType.moneyOut(5,
        'Dear {me}\nYou have transferred ETB [a|C] to [n|N] (2519****{d4}) on {dmy} {hms}. Your transaction number is [r|R10]. Your current E-Money Account  balance is ETB [b|C]. To download your payment information please click this link: https://info.example.et/receipt/{R10}.\n\nThank you for using QuickBirr\nSunrise telecom'),
  ]),
  'Amharic wallet, three verbs': BankWording('', [
    MessageType.moneyOut(5,
        'ውድ {me}\nበ{dmy} {hms} [a|C] ብር [n|toNa] በስኬት ልከዋል። የግብይት ቁጥርዎ [r|R10] ነው። የፈጣን ብር ቀሪ ሂሳብ [b|C] ብር ነው። ፈጣን ብርን ስለተጠቀሙ እናመሰግናለን።'),
    MessageType.moneyIn(3,
        'ውድ {me}\nበ{dmy} {hms} [a|C] ብር [n|fromNa] ተቀብለዋል። የግብይት ቁጥርዎ [r|R10] ነው። የፈጣን ብር ቀሪ ሂሳብ [b|C] ብር ነው። ፈጣን ብርን ስለተጠቀሙ እናመሰግናለን።'),
    MessageType.moneyOut(3,
        'ውድ {me}\nበ{dmy} {hms} [a|C] ብር [n|toNa] ከፍለዋል። የግብይት ቁጥርዎ [r|R10] ነው። የፈጣን ብር ቀሪ ሂሳብ [b|C] ብር ነው። ፈጣን ብርን ስለተጠቀሙ እናመሰግናለን።'),
  ]),
  'Amharic wallet, name not tapped': BankWording('', [
    MessageType.moneyOut(5,
        'ውድ {me}\nበ{dmy} {hms} [a|C] ብር ለ{Na} በስኬት ልከዋል። የግብይት ቁጥርዎ [r|R10] ነው። የፈጣን ብር ቀሪ ሂሳብ [b|C] ብር ነው። ፈጣን ብርን ስለተጠቀሙ እናመሰግናለን።'),
    MessageType.moneyIn(3,
        'ውድ {me}\nበ{dmy} {hms} [a|C] ብር ከ{Na} ተቀብለዋል። የግብይት ቁጥርዎ [r|R10] ነው። የፈጣን ብር ቀሪ ሂሳብ [b|C] ብር ነው። ፈጣን ብርን ስለተጠቀሙ እናመሰግናለን።'),
    MessageType.moneyOut(3,
        'ውድ {me}\nበ{dmy} {hms} [a|C] ብር ለ{Na} ከፍለዋል። የግብይት ቁጥርዎ [r|R10] ነው። የፈጣን ብር ቀሪ ሂሳብ [b|C] ብር ነው። ፈጣን ብርን ስለተጠቀሙ እናመሰግናለን።'),
  ]),
  'a minus before the number': BankWording('700****5678', [
    MessageType.moneyOut(5,
        'Dear Customer, Your Account [c|ACC] has been Debited with ETB -[a|C] On {dMON} Ref: [r|FT]. Your Current Balance is ETB [b|C]. Garden International Bank'),
    MessageType.moneyIn(3,
        'Dear Customer, Your Account [c|ACC] has been Credited with ETB [a|C] On {dMON} BY [n|N] Ref: [r|FT]. Your Current Balance is ETB [b|C]. Garden International Bank'),
  ]),
  'desks and branches': BankWording('700****5678', [
    MessageType.moneyOut(5,
        'Dear Customer, Your Account [c|ACC] has been debited with ETB [a|C] Ref: [r|FT] from {desk} ON {dMON} {hm}. Your current balance is ETB [b|C]. Thank you for banking with GIB'),
    MessageType.moneyIn(3,
        'Dear Customer, Your Account [c|ACC] has been credited with ETB [a|C] Ref: [r|FT] ON {dMON} {hm} BY {desk}. Your current balance is ETB [b|C]. Thank you for banking with GIB'),
  ]),
  'the currency after the number': BankWording('', [
    MessageType.moneyOut(4,
        'Dear {me}, you have paid [a|C] Birr to {d6} - [n|M] on {dmy2} at {hm} {ap}. Transaction number [r|R10]. Transaction Fee 0.00 Birr.Your Q-PESA balance is [b|C] Birr.'),
    MessageType.moneyIn(3,
        'Dear {me}, you have received [a|C] Birr from {d6} – [n|N] on {dmy2} at {hm} {ap}. Transaction number is [r|R10]. Your current Q-PESA balance is [b|C] Birr.'),
    MessageType.moneyOut(3,
        'Dear {me}, you have bought [a|C] Birr of airtime for your phone on {dmy2} {hm} {ap}. Transaction number [r|R10]. Transaction Fee 0.00 Birr. Your new Q-PESA balance is [b|C] Birr.'),
    MessageType.moneyIn(1,
        'Dear {me}, you have deposited [a|C] Birr with agent [n|M] on {dmy2} at {hm} {ap}. Transaction number [r|R10]. Your current Q-PESA balance is [b|C] Birr.'),
  ]),
  'Amharic glued to the numbers': BankWording('', [
    MessageType.moneyOut(4,
        'ውድ {me}፣ የ[a|C] ብር የሳንራይዝ ጥቅል ለ2517{d8} በ{dmy2} በ{hm} {ap} ላይ ገዝተዋል። የገንዘብ ዝውውር መለያ ቁጥር [r|R10] ነው። የአገልግሎት ክፍያ 0.00 ብር ነው። አሁን ያለዎት የQ-PESA ቀሪ ሒሳብ [b|C] ብር ነው።'),
    MessageType.moneyOut(3,
        'ውድ {me}፣ የ[a|C] ብር የአየር ሰዓት ለራስዎ ስልክ በ{dmy2} {hm} {ap} ላይ ገዝተዋል። የገንዘብ ዝውውር መለያ ቁጥር [r|R10] ነው። የአገልግሎት ክፍያ 0.00 ብር ነው። አሁን ያልዎት የQ-PESA ቀሪ ሒሳብ [b|C] ብር ነው።'),
    MessageType.moneyIn(3,
        'ውድ {me}፣ [a|C] ብር ከ {d6} - Bank of Sunrise B2C በ {dmy2} በ {hm} {ap} ላይ ተቀብለዋል። የገንዘብ ዝውውር መለያ ቁጥር [r|R10] ነው። የQ-PESA ቀሪ ሒሳብ [b|C] ብር ነው።'),
  ]),
  'transfers with and without a number': BankWording('99****5678', [
    MessageType.moneyIn(3,
        'Dear customer, Your account [c|ACC] has been credited with ETB [a|C] by [n|N]. Your current balance is ETB [b|C]. Receipt: https://transaction.example.et/?trx={FT}'),
    MessageType.moneyOut(4,
        'Dear customer, Your account [c|ACC] has been debited with ETB [a|C]. Your current balance is ETB [b|C]. Receipt: https://transaction.example.et/?trx={FT}'),
    MessageType.moneyOut(2,
        'Dear customer, Your account [c|ACC] has been debited with ETB [a|C] and transfered to {d13} with reference number [r|FT]. Your current balance is ETB [b|C].'),
  ]),
  'credit of, debit of': BankWording('00012*****5678', [
    MessageType.moneyOut(3,
        'Dear Customer, Your Account [c|ACC] is debited with ETB [a|C] on {dmy}. Your available balance is ETB [b|C]. Corner Bank'),
    MessageType.moneyIn(3,
        'Dear Customer, Credit of ETB [a|C] to your account [c|ACC] on {dmy} by [n|N]. Your Current Balance is ETB [b|C]. Corner Bank'),
    MessageType.moneyOut(2,
        'Dear Customer, debit of ETB [a|C] from your account [c|ACC] on {dmy}. Your Current balance is ETB [b|C]. Corner Bank'),
    MessageType.moneyOut(1,
        'Withdrawn ETB [a|C] from account [c|ACC] on {dmy}. Your current Balance is ETB [b|C]. Corner Bank'),
  ]),
  'whole amounts, an alert and a notice': BankWording('00703***70215678', [
    MessageType.moneyOut(5,
        'Dear Customer, Your A/C [c|ACC] has been Debited with ETB [a|P] ON {dMonyy} {hms} {ap}. Available Balance:[b|C]. Thanks, Sunrise Bank!'),
    MessageType.moneyIn(3,
        'Dear Customer, Your A/C [c|ACC] has been Credited with ETB [a|P] ON {dMonyy} {hms} {ap}. Available Balance:[b|C]. Thanks, Sunrise Bank!'),
    MessageType.moneyOut(3,
        'Ref: [r|EC]. Dear {ME}, you have transfered ETB [a|P] to [n|NU3] in {bank}  on {ymd} {hms}. Thank You! Sunrise Bank.'),
    MessageType.moneyOut(2,
        'Dear Customer, you have transferred [a|P] ETB to your QuickBirr account 2519{d8} on {ymd} {hms} with transaction reference number. [r|EC] and QuickBirr transaction number:  {R10}.'),
    MessageType.moneyIn(2,
        'Ref: [r|EC] : Dear {ME}, you have successfully received ETB. [a|P] from [n|NU3] on {eat}.Thank you! Sunrise Bank\n{ymd} {hms}'),
    MessageType.moneyOut(2,
        'Dear {ME} , you have successfully transferred [a|P] ETB to [n|NU] on {dMonY}. Thank you! Sunrise Bank. Ref: [r|EC]. \n{ymd} {hms}'),
  ]),
  'no payment word in some': BankWording('100*****5678', [
    MessageType.moneyOut(3,
        'Dear Customer, ETB [a|C] has been withdrawn from A/C No. [c|ACC] on {dmy}. Your Balance is ETB [b|C]. Hilltop Bank'),
    MessageType.moneyIn(3,
        'Dear Customer, ETB [a|C] has been deposited to A/C No. [c|ACC] on {dmy}. Your Balance is ETB [b|C]. Hilltop Bank'),
    MessageType.moneyOut(2,
        'Transfer Completed. ETB [a|C] to [n|N]. Reference: [r|FT]. Your Balance is ETB [b|C]. Hilltop Bank'),
    MessageType.moneyOut(1,
        'ATM cash of ETB [a|C] from A/C No. [c|ACC] on {dmy}. Your Balance is ETB [b|C]. Hilltop Bank'),
  ]),
  'the name after a dash': BankWording('010*****5678', [
    MessageType.moneyOut(4,
        'Dear {me}, you have transferred [a|C] ETB from your account [c|ACC] to [n|N], Ref. no is: [r|FT]. Service Fee is ETB [f|S] Vat [v|S]. Thank you for banking with GARDEN'),
    MessageType.moneyIn(3,
        'Dear Customer, Your account [c|ACC] has been credited with [a|C] ETB CASH DEPOSIT-BY [n|N]. Your current balance is [b|C] ETB. Thank you. Garden Bank'),
  ]),
  'transfer is made to, is made from': BankWording('1201*****5678', [
    MessageType.moneyIn(3,
        'Dear Customer, Please be informed that ETB [a|C] Funds Transfer is made to your account [c|ACC] from [n|N]. Available Balance: [b|C] Current Balance: {C}. Riverside Bank'),
    MessageType.moneyOut(3,
        'Dear Customer, Please be informed that ETB [a|C] Funds Transfer is made from your account [c|ACC]. Available Balance: [b|C] Current Balance: {C}. Riverside Bank'),
    MessageType.moneyIn(1,
        'Dear Customer, Please be informed that ETB [a|C] Cash Deposit is made to your account [c|ACC] by [n|N]. Available Balance: [b|C] Current Balance: {C}. Riverside Bank'),
    MessageType.moneyOut(2,
        'Dear Customer, Please be informed that ETB [a|C] Cash Withdrawal is made from your account [c|ACC]. Available Balance: [b|C] Current Balance: {C}. Riverside Bank'),
  ]),
  'one star, whole amounts': BankWording('1*7160006', [
    MessageType.moneyOut(4,
        'Dear Customer, your Acc [c|ACC] has been debited ETB [a|P] on {dmy}. Your current balance is ETB [b|C].  Corner Bank'),
    MessageType.moneyIn(3,
        'Dear Customer, your Acc [c|ACC] has credited ETB [a|P] on {dmy}. {desk} Acc. Your current balance is ETB [b|C].  Corner Bank'),
    MessageType.moneyOut(2,
        'Dear Customer, you transferred ETB [a|P] to your QuickBirr Acc  on {dmy}. Your current balance is ETB [b|C].  Corner Bank'),
    MessageType.moneyOut(3,
        'Dear customer, you have transfered [a|C] Birr to 0936xxxx{d2}, [n|N3]. Thank you for banking with Corner Bank.'),
  ]),
  'transfer to, transfer from': BankWording('1*****78', [
    MessageType.moneyOut(4,
        'Dear Hello user, A/C No. [c|ACC] has been debited by ETB [a|C]. Info:Transfer to [n|N]. Avail balance: ETB [b|C]. Ref No. [r|FT]'),
    MessageType.moneyIn(3,
        'Dear Hello user, A/C No. [c|ACC] has been credited by ETB [a|C]. Info:Transfer from [n|N]. Avail balance: ETB [b|C]. Ref No. [r|FT]'),
  ]),
  'Br. after the number': BankWording('', [
    MessageType.moneyOut(3,
        'Dear Customer, you bought [a|C]Br. of airtime for 2519{d8} on {dmy2} {hm},Txn ID [r|R10]. your Quick Birr account balance is [b|C]Br. Thank you!'),
    MessageType.moneyIn(3,
        'Dear Customer, your Quick Birr account has been credited with [a|C]Br. from [n|N] on {dmy2} {hm},Txn ID [r|R10]. Your balance is [b|C]Br. Thank you!'),
    MessageType.moneyOut(3,
        'Dear Customer, you have successfully transferred [a|C]Br. to [n|N] on {dmy} {hm}, Txn ID [r|R10]. your Quick Birr account balance is [b|C]Br. Thank you!'),
    MessageType.moneyOut(1,
        'Dear Customer, you have paid [a|C]Br. bill payment to [n|M] on {dmy2} {hm}, Txn ID [r|R10]. Thank you!'),
  ]),
  'sent to, sent by': BankWording('', [
    MessageType.moneyOut(3,
        'ETB [a|C] sent to [n|NU] on {dmy} {hms}. Ref [r|FT]. New balance ETB [b|C]. Thank you for using QPay.'),
    MessageType.moneyIn(3,
        'ETB [a|C] sent by [n|NU] on {dmy} {hms}. Ref [r|FT]. New balance ETB [b|C]. Thank you for using QPay.'),
  ]),
  'DR and CR': BankWording('1000****5678', [
    MessageType.moneyOut(3,
        'Acct: [c|ACC] Amt: ETB [a|C] DR Date: {dmy} {hms} Desc: [n|NU] Bal: ETB [b|C]'),
    MessageType.moneyIn(3,
        'Acct: [c|ACC] Amt: ETB [a|C] CR Date: {dmy} {hms} Desc: [n|NU] Bal: ETB [b|C]'),
  ]),
  'transferred from, transferred to': BankWording('1000****5678', [
    MessageType.moneyOut(3,
        'Dear Customer, ETB [a|C] has been transferred from your account [c|ACC] to [n|NU] on {dmy}. Your balance is ETB [b|C].'),
    MessageType.moneyIn(3,
        'Dear Customer, ETB [a|C] has been transferred to your account [c|ACC] from [n|NU] on {dmy}. Your balance is ETB [b|C].'),
  ]),
  'Afaan Oromo, in and out by a word ending': BankWording('1000****5678', [
    MessageType.moneyOut(3,
        "Maamila kabajamoo, herrega keessan [c|ACC] irraa Qarshii [a|C] guyyaa {dmy} baasii ta'eera. Haftee Qarshii [b|C]."),
    MessageType.moneyIn(3,
        "Maamila kabajamoo, herrega keessan [c|ACC] irratti Qarshii [a|C] guyyaa {dmy} galii ta'eera. Haftee Qarshii [b|C]."),
  ]),
  'Amharic, three words before one verb': BankWording('1000****5678', [
    MessageType.moneyIn(3,
        'ውድ ደንበኛ ሂሳብዎ [c|ACC] ላይ ብር [a|C] በ{dmy} ገቢ ተደርጓል። ቀሪ ሂሳብዎ ብር [b|C] ነው። ማጣቀሻ [r|FT]'),
    MessageType.moneyOut(3,
        'ውድ ደንበኛ ሂሳብዎ [c|ACC] ላይ ብር [a|C] በ{dmy} ወጪ ተደርጓል። ቀሪ ሂሳብዎ ብር [b|C] ነው። ማጣቀሻ [r|FT]'),
    MessageType.moneyOut(2,
        'ውድ ደንበኛ ሂሳብዎ [c|ACC] ላይ ብር [a|C] በ{dmy} ተቀናሽ ተደርጓል። ቀሪ ሂሳብዎ ብር [b|C] ነው። ማጣቀሻ [r|FT]'),
  ]),
};

/// More banks. Here something else than a verb tells money in from money out,
/// or a word changes that has nothing to do with it.
const Map<String, BankWording> trickyWordings = {
  'nouns with capitals, and a debit card in the footer':
      BankWording('1000****5678', [
    MessageType.moneyIn(2,
        'Acct [c|ACC]: ETB [a|C] on {dmy}, Cash Deposit. Balance ETB [b|C]. Get a debit card today!'),
    MessageType.moneyOut(2,
        'Acct [c|ACC]: ETB [a|C] on {dmy}, Bill Payment. Balance ETB [b|C]. Get a debit card today!'),
    MessageType.moneyOut(1,
        'Acct [c|ACC]: ETB [a|C] on {dmy}, Fund Transfer. Balance ETB [b|C]. Get a debit card today!'),
  ]),
  'your deposit, your payment': BankWording('', [
    MessageType.moneyIn(2,
        'Dear Customer, your Cash Deposit of ETB [a|C] was successful on {dmy}. Your balance is ETB [b|C].'),
    MessageType.moneyOut(2,
        'Dear Customer, your Bill Payment of ETB [a|C] was successful on {dmy}. Your balance is ETB [b|C].'),
    MessageType.moneyOut(1,
        'Dear Customer, your Transfer of ETB [a|C] was successful on {dmy}. Your balance is ETB [b|C].'),
  ]),
  'a noun right after Br.': BankWording('', [
    MessageType.moneyIn(2,
        'Dear Customer, you made a [a|C]Br. Deposit at [n|NU] on {dmy}. Your balance is [b|C]Br.'),
    MessageType.moneyOut(2,
        'Dear Customer, you made a [a|C]Br. Payment at [n|NU] on {dmy}. Your balance is [b|C]Br.'),
    MessageType.moneyOut(1,
        'Dear Customer, you made a [a|C]Br. Cash Withdraw at [n|NU] on {dmy}. Your balance is [b|C]Br.'),
  ]),
  'the deciding word comes last': BankWording('1000****5678', [
    MessageType.moneyIn(
        2, 'Acct [c|ACC] ETB [a|C] on {dmy}. Balance ETB [b|C]. Cash Deposit'),
    MessageType.moneyOut(
        3, 'Acct [c|ACC] ETB [a|C] on {dmy}. Balance ETB [b|C]. Bill Payment'),
  ]),
  'a heading right after the greeting': BankWording('', [
    MessageType.moneyIn(
        2, 'Dear {me} Cash In: ETB [a|C] on {dmy}. Your balance is ETB [b|C].'),
    MessageType.moneyOut(3,
        'Dear {me} Cash Out: ETB [a|C] on {dmy}. Your balance is ETB [b|C].'),
  ]),
  'a heading on a line of its own': BankWording('', [
    MessageType.moneyIn(2,
        'Dear {me} Deposit Alert\nETB [a|C] on {dmy}. Your balance is ETB [b|C].'),
    MessageType.moneyOut(3,
        'Dear {me} Payment Alert\nETB [a|C] on {dmy}. Your balance is ETB [b|C].'),
  ]),
  'a sign before the currency': BankWording('1000****5678', [
    MessageType.moneyIn(2,
        'Acct [c|ACC] +ETB [a|C] from [n|NU] at {branch} on {dmy}. Bal ETB [b|C].'),
    MessageType.moneyOut(3,
        'Acct [c|ACC] -ETB [a|C] to [n|NU] at {branch} on {dmy}. Bal ETB [b|C].'),
  ]),
  'dates with dots, and an account after a #': BankWording('1000****5678', [
    MessageType.moneyOut(3,
        'Dear Customer, ETB [a|C] was debited from your A/C #[c|ACC] at {branch} {dots}. Balance: ETB [b|C].'),
    MessageType.moneyIn(2,
        'Dear Customer, ETB [a|C] was credited to your A/C #[c|ACC] from {N} {dots} {hm}. Balance: ETB [b|C].'),
  ]),
  'a branch or a reason after the name': BankWording('1000****5678', [
    MessageType.moneyIn(3,
        'Dear Customer, your account [c|ACC] has been credited with ETB [a|C] by [n|NU] at {branch} Branch on {dmy}. Balance: ETB [b|C].'),
    MessageType.moneyOut(2,
        'Dear Customer, your account [c|ACC] has been debited with ETB [a|C] for {why} on {dmy}. Balance: ETB [b|C].'),
    MessageType.moneyOut(3,
        'You have sent ETB [a|C] to [n|N] from account [c|ACC] on {dmy}. Reason: {why}. Your balance is ETB [b|C].'),
  ]),
  'the same without a verb': BankWording('1000****5678', [
    MessageType.moneyIn(2,
        'Dear Customer, a cash deposit of ETB [a|C] by [n|NU] at {branch} Branch was made to your account [c|ACC] on {dmy}. Balance: ETB [b|C].'),
    MessageType.moneyOut(3,
        'Dear Customer, a bill payment of ETB [a|C] to [n|M] for {why} was made from your account [c|ACC] on {dmy}. Balance: ETB [b|C].'),
  ]),
  'Amharic, two colons for a full stop': BankWording('', [
    MessageType.moneyOut(3,
        'ውድ ደንበኛ በ{dmy2} [a|C] ብር ለ{Na} በስኬት ልከዋል፡፡ የግብይት ቁጥርዎ [r|R10] ነው፡፡ ቀሪ ሂሳብዎ [b|C] ብር ነው፡፡'),
    MessageType.moneyIn(2,
        'ውድ ደንበኛ በ{dmy2} [a|C] ብር ከ{Na} ተቀብለዋል፡፡ የግብይት ቁጥርዎ [r|R10] ነው፡፡ ቀሪ ሂሳብዎ [b|C] ብር ነው፡፡'),
    MessageType.moneyOut(2,
        'ውድ ደንበኛ በ{dmy2} [a|C] ብር ለ{Na} ከፍለዋል፡፡ የግብይት ቁጥርዎ [r|R10] ነው፡፡ ቀሪ ሂሳብዎ [b|C] ብር ነው፡፡'),
  ]),
  'Amharic, from and to are a letter of the name': BankWording('', [
    MessageType.moneyIn(
        2, 'ውድ ደንበኛ [a|C] ብር [n|fromNa] ተላልፏል። ቀሪ ሂሳብዎ [b|C] ብር ነው።'),
    MessageType.moneyOut(
        3, 'ውድ ደንበኛ [a|C] ብር [n|toNa] ተላልፏል። ቀሪ ሂሳብዎ [b|C] ብር ነው።'),
  ]),
  'Tigrinya, from and to are words': BankWording('', [
    MessageType.moneyIn(
        2, 'ክቡር ዓሚል [a|C] ብር ካብ [n|Na] ተሰጋጊሩ። ተረፍ [b|C] ብር እዩ።'),
    MessageType.moneyOut(
        3, 'ክቡር ዓሚል [a|C] ብር ናብ [n|Na] ተሰጋጊሩ። ተረፍ [b|C] ብር እዩ።'),
  ]),
  'Afaan Oromo, five words before one verb': BankWording('1000****5678', [
    MessageType.moneyIn(2,
        "Maamila kabajamoo, herrega keessan [c|ACC] irratti Qarshii [a|C] guyyaa {dmy} galii ta'eera. Haftee Qarshii [b|C]."),
    MessageType.moneyOut(2,
        "Maamila kabajamoo, herrega keessan [c|ACC] irratti Qarshii [a|C] guyyaa {dmy} baasii ta'eera. Haftee Qarshii [b|C]."),
    MessageType.moneyOut(1,
        "Maamila kabajamoo, herrega keessan [c|ACC] irratti Qarshii [a|C] guyyaa {dmy} kaffaltii ta'eera. Haftee Qarshii [b|C]."),
    MessageType.moneyOut(1,
        "Maamila kabajamoo, herrega keessan [c|ACC] irratti Qarshii [a|C] guyyaa {dmy} dabarsa ta'eera. Haftee Qarshii [b|C]."),
    MessageType.moneyIn(1,
        "Maamila kabajamoo, herrega keessan [c|ACC] irratti Qarshii [a|C] guyyaa {dmy} dhala ta'eera. Haftee Qarshii [b|C]."),
  ]),
};
