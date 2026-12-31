/// 1000****5678, 0130xxxx5678 and 1*7160006.
final RegExp _hiddenDigit = RegExp(r'[*#•]|[xX]{2}|\d[xX]\d');

/// With fewer digits it is only the end of a number: the last four are enough
/// to add an account.
const int _fewestDigits = 6;

/// Whether an account number hides some of its digits, the way a bank writes
/// it in its SMS. Nobody can send money to it, so it is never copied, shared
/// or put in a QR code.
bool hasHiddenDigits(String? number) =>
    number != null && _hiddenDigit.hasMatch(number);

/// Whether [number] is the user's whole account number. An account can do
/// without: "5107******011" and "6011" are enough to tell whose message it is.
bool isWholeAccountNumber(String? number) =>
    number != null &&
    !hasHiddenDigits(number) &&
    RegExp(r'\d').allMatches(number).length >= _fewestDigits;
