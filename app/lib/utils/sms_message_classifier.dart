/// Classifies SMS messages that look financial but are not ledger entries.
class SmsMessageClassifier {
  SmsMessageClassifier._();

  static const String _codeWord =
      r'(?:otp(?:\s+(?:code|number))?|one[ -]?time\s+(?:pass(?:word|code)?|pin|code)|'
      r'(?:verification|confirmation|authentication|authorization|security|login|secret|access|your)\s+(?:code|pin|password)|passcode)';
  static const String _amharicCodeWord =
      r'(?:(?:ማረጋገጫ|የይለፍ|የአንድ\s*ጊዜ|ሚስጥር|ምስጢር|ምስጥር)\s*(?:ኮድ|ቁጥር|ቃል)|ኮድዎ)[^\s\d]*';

  /// "874392", "G-874392" or "874 392", but not the year of a date.
  static const String _code =
      r'(?:[a-z]{1,3}-)?(?:\d{4,8}|\d{3,4}[ -]\d{3,4})(?!\d|[.,/:-]\d)';
  static const String _notInNumber = r'(?:^|[^\d.,/:-])';

  /// Settles it at once for nearly every message. This runs over whole inboxes.
  static final RegExp _mayNameCode =
      RegExp('otp|code|pin|pass|ኮድ|ቁጥር|ቃል', caseSensitive: false);

  static final RegExp _handsOverCode = RegExp(
    // "Your code to pay ETB 50 is 874392", "OTP: 874392".
    r'\b'
    '$_codeWord'
    r'\b(?:\s*\(otp\))?(?:\s+(?:for|to)\b[^\n]{1,90}?)?'
    r'(?:\s+is(?![a-z])\s*[:=]?|\s*[:=#-])\s*'
    '$_code'
    // "OTP 874392", but not "withdrawn via secret code 874392".
    r'|(?:^|[.,!?\n])\s*(?:your\s+)?'
    '$_codeWord'
    r'\s+'
    '$_code'
    // "874392 is your one-time password".
    '|$_notInNumber$_code'
    r'\s+(?:is\s+)?(?:(?:your|the)\s+)?(?:[a-z]+\s+)?'
    '$_codeWord'
    r'\b'
    '|$_amharicCodeWord'
    r'(?:\s+ለ[^\n]{0,90}?)?[\s:፡፦=-]*'
    '$_code'
    '|$_notInNumber$_code'
    r'\s+(?:የማረጋገጫ ኮድ|የአንድ ጊዜ የይለፍ ቃል)',
    caseSensitive: false,
  );

  /// Money that has moved. A receipt can name a code too, the one that was
  /// used at the ATM or to confirm it.
  static final RegExp _receipt = RegExp(
    r'\bbalance\b|\btransaction\s+(?:number|no\b|id\b|ref)|\breceipt\b|'
    r'\byou\s+(?:have\s+)?(?:paid|sent|received|transferred|withdrawn)\b|'
    r'\bsuccessful(?:ly)?\b|\bcompleted\b|ቀሪ|ደረሰኝ',
    caseSensitive: false,
  );

  /// Whether a message only hands over a code to log in or to pay with, like
  /// "Your OTP to pay ETB 50 is 874392". Totals never asks about one, never
  /// keeps it, and no lesson makes a payment of it.
  ///
  /// It's no reason to drop what Totals' own patterns read: that's a payment.
  static bool isVerification(String text) =>
      _mayNameCode.hasMatch(text) &&
      _handsOverCode.hasMatch(text) &&
      !_receipt.hasMatch(text);

  static final RegExp _telebirrAtmAuthorization = RegExp(
    r'\bATM\s+withdraw(?:al)?\s+secret\s+code\s+is\s+(\d{4,8})\b',
    caseSensitive: false,
  );

  static final List<RegExp> _telebirrAirtimeReceiptPatterns = <RegExp>[
    RegExp(
      r'you\s+have\s+received\s+ETB\s+[\d,.]+\s+airtime\s+from\s+\S+[\s\S]*?transaction\s+number\s+is\s+([A-Z0-9@-]+)',
      caseSensitive: false,
    ),
    RegExp(
      r'[\d,.]+\s+ብር[\s\S]*?ተሞልቶሎታል[\s\S]*?ቁጥርዎ\s+([A-Z0-9@-]+)',
      caseSensitive: false,
    ),
  ];

  /// Telebirr sends this authorization notice before the ATM withdrawal is
  /// completed. It contains an amount and code, but no money has moved yet.
  static bool isTelebirrAtmAuthorization(String messageBody) {
    return _telebirrAtmAuthorization.hasMatch(messageBody);
  }

  static String? telebirrAtmAuthorizationCode(String messageBody) {
    return _telebirrAtmAuthorization.firstMatch(messageBody)?.group(1);
  }

  /// Telebirr also sends the receiving phone an airtime acknowledgement.
  /// Airtime was delivered, but the recipient's E-Money balance was not
  /// credited, so treating this acknowledgement as income double-counts the
  /// sender-side recharge (and invents income for third-party airtime gifts).
  static bool isTelebirrAirtimeReceipt(String messageBody) {
    return telebirrAirtimeReceiptReference(messageBody) != null;
  }

  /// Bank reference carried by a non-ledger airtime acknowledgement.
  static String? telebirrAirtimeReceiptReference(String messageBody) {
    for (final pattern in _telebirrAirtimeReceiptPatterns) {
      final value = pattern.firstMatch(messageBody)?.group(1)?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }
}
