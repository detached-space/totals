import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/utils/account_number.dart';

/// Canonicalizes an account identifier for matching.
///
/// Ethiopian wallets commonly expose the same user-entered number as
/// `09xxxxxxxx`, `9xxxxxxxx`, `2519xxxxxxxx`, or `+2519xxxxxxxx`.
/// Those representations must resolve to one account identity, at every bank:
/// Totals doesn't know that one the user named is a wallet.
String? canonicalAccountNumber(Bank bank, String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;

  if (bank.simBased == true) {
    var digits = value.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('00251') && digits.length == 14) {
      digits = digits.substring(2);
    }
    if (digits.startsWith('251') && digits.length == 12) {
      return '0${digits.substring(3)}';
    }
    if (digits.length == 9 &&
        (digits.startsWith('9') || digits.startsWith('7'))) {
      return '0$digits';
    }
    return digits.isEmpty ? null : digits;
  }

  final compact = value.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (compact.isEmpty) return null;
  return _asPhoneNumber(compact) ?? compact;
}

/// The one way to write a phone number, `09xxxxxxxx`, or null when [number]
/// isn't one. Its hidden digits are `?`.
String? _asPhoneNumber(String number) {
  final match = _phoneNumber.firstMatch(number);
  return match == null ? null : '0${match.group(1)}';
}

final RegExp _phoneNumber = RegExp(r'^(?:(?:00)?251|0)?([79][0-9?]{8})$');

String? canonicalAccountHolderName(String? raw) {
  final value = raw?.trim().toLowerCase();
  if (value == null || value.isEmpty) return null;
  return value.replaceAll(RegExp(r'\s+'), ' ');
}

bool accountNumbersMatch(Bank bank, String? left, String? right) {
  final leftValue = canonicalAccountNumber(bank, left);
  final rightValue = canonicalAccountNumber(bank, right);
  if (leftValue == null || rightValue == null) return false;

  if (bank.simBased == true) return leftValue == rightValue;

  final maskLength = bank.uniformMasking == true ? bank.maskPattern : null;
  if (_maskedAccountNumbersMatch(
    left,
    right,
    minimumEvidence: maskLength != null && maskLength > 0 ? maskLength : 3,
  )) {
    return true;
  }
  if (maskLength != null && maskLength > 0) {
    if (leftValue.length < maskLength || rightValue.length < maskLength) {
      return false;
    }
    return leftValue.substring(leftValue.length - maskLength) ==
        rightValue.substring(rightValue.length - maskLength);
  }

  return leftValue == rightValue;
}

/// Matches account masks by the digit positions they actually reveal.
///
/// Banks sometimes change a mask from `5107*****4011` to `5107********1`.
/// Comparing only a fixed trailing suffix loses the useful `5107` prefix and
/// leaves older messages unassigned. This matcher keeps wildcard positions,
/// requires at least the bank's configured amount of shared evidence, and is
/// still followed by a unique-account check in the ownership resolver.
///
/// A number that is just the end of the other one fits it too: a bank can
/// write "your account 5678", and a user can add an account with that.
bool _maskedAccountNumbersMatch(
  String? left,
  String? right, {
  required int minimumEvidence,
}) {
  final patterns = _accountMaskPatterns(left, right);
  if (patterns == null) return false;
  final (leftPattern, rightPattern) = patterns;
  if (_endEvidence(leftPattern, rightPattern) >= minimumEvidence) return true;
  if (!leftPattern.contains('?') && !rightPattern.contains('?')) return false;

  if (leftPattern.length == rightPattern.length) {
    var evidence = 0;
    for (var index = 0; index < leftPattern.length; index++) {
      final leftCharacter = leftPattern[index];
      final rightCharacter = rightPattern[index];
      if (leftCharacter == '?' || rightCharacter == '?') continue;
      if (leftCharacter != rightCharacter) return false;
      evidence++;
    }
    return evidence >= minimumEvidence;
  }

  final prefixEvidence = _matchingEdgeEvidence(
    _literalMaskPrefix(leftPattern),
    _literalMaskPrefix(rightPattern),
  );
  if (prefixEvidence < 0) return false;
  final suffixEvidence = _matchingEdgeEvidence(
    _literalMaskSuffix(leftPattern),
    _literalMaskSuffix(rightPattern),
    fromEnd: true,
  );
  if (suffixEvidence < 0) return false;
  return prefixEvidence + suffixEvidence >= minimumEvidence;
}

/// How many digits the shorter of two patterns shares with the end of the
/// longer one, or -1 when one of them differs or the shorter one hides any.
int _endEvidence(String left, String right) {
  if (left.length == right.length) return -1;
  final (short, long) =
      left.length < right.length ? (left, right) : (right, left);
  if (short.contains('?')) return -1;
  final end = long.substring(long.length - short.length);
  var evidence = 0;
  for (var index = 0; index < short.length; index++) {
    if (end[index] == '?') continue;
    if (end[index] != short[index]) return -1;
    evidence++;
  }
  return evidence;
}

/// Both numbers as patterns, with `?` for a hidden digit. Two phone numbers
/// are written the same way first.
(String, String)? _accountMaskPatterns(String? left, String? right) {
  final leftPattern = _accountMaskPattern(left);
  final rightPattern = _accountMaskPattern(right);
  if (leftPattern == null || rightPattern == null) return null;
  final leftPhone = _asPhoneNumber(leftPattern);
  final rightPhone = _asPhoneNumber(rightPattern);
  return leftPhone != null && rightPhone != null
      ? (leftPhone, rightPhone)
      : (leftPattern, rightPattern);
}

String? _accountMaskPattern(String? raw) {
  final value = raw?.trim().toUpperCase();
  if (value == null || value.isEmpty) return null;

  final pattern = StringBuffer();
  for (final character in value.split('')) {
    if (character == '*' ||
        character == 'X' ||
        character == '•' ||
        character == '#') {
      pattern.write('?');
    } else if (RegExp(r'[A-Z0-9]').hasMatch(character)) {
      pattern.write(character);
    }
  }
  return pattern.isEmpty ? null : pattern.toString();
}

String _literalMaskPrefix(String pattern) {
  final wildcard = pattern.indexOf('?');
  return wildcard < 0 ? pattern : pattern.substring(0, wildcard);
}

String _literalMaskSuffix(String pattern) {
  final wildcard = pattern.lastIndexOf('?');
  return wildcard < 0 ? pattern : pattern.substring(wildcard + 1);
}

int _matchingEdgeEvidence(
  String left,
  String right, {
  bool fromEnd = false,
}) {
  final overlap = left.length < right.length ? left.length : right.length;
  for (var offset = 0; offset < overlap; offset++) {
    final leftIndex = fromEnd ? left.length - offset - 1 : offset;
    final rightIndex = fromEnd ? right.length - offset - 1 : offset;
    if (left[leftIndex] != right[rightIndex]) return -1;
  }
  return overlap;
}

/// Whether two numbers can't be the same account, because a digit that both of
/// them show differs. Two masks that show too little to compare don't differ.
bool accountNumbersDiffer(Bank bank, String? left, String? right) {
  if (bank.simBased == true) {
    final leftValue = canonicalAccountNumber(bank, left);
    final rightValue = canonicalAccountNumber(bank, right);
    return leftValue != null && rightValue != null && leftValue != rightValue;
  }
  final patterns = _accountMaskPatterns(left, right);
  if (patterns == null) return false;
  final (leftPattern, rightPattern) = patterns;

  if (leftPattern.length == rightPattern.length) {
    for (var index = 0; index < leftPattern.length; index++) {
      if (leftPattern[index] != rightPattern[index] &&
          leftPattern[index] != '?' &&
          rightPattern[index] != '?') {
        return true;
      }
    }
    return false;
  }

  if (_matchingEdgeEvidence(
        _literalMaskSuffix(leftPattern),
        _literalMaskSuffix(rightPattern),
        fromEnd: true,
      ) <
      0) {
    return true;
  }
  // "9911" is the end of a number, so its first digit says nothing.
  final (short, long) = leftPattern.length < rightPattern.length
      ? (leftPattern, rightPattern)
      : (rightPattern, leftPattern);
  if (!short.contains('?')) return false;
  return _matchingEdgeEvidence(
        _literalMaskPrefix(short).replaceFirst(_leadingZeros, ''),
        _literalMaskPrefix(long).replaceFirst(_leadingZeros, ''),
      ) <
      0;
}

/// A bank can leave them out in one message and not in the other.
final RegExp _leadingZeros = RegExp('^0+');

/// Compares two durable, user-entered account identities.
///
/// Unlike [accountNumbersMatch], this never falls back to a bank's displayed
/// suffix. It is used for persisted ownership and account-to-account checks,
/// where the complete registered number is available on both sides.
bool registeredAccountNumbersMatch(Bank bank, String? left, String? right) {
  final leftValue = canonicalAccountNumber(bank, left);
  final rightValue = canonicalAccountNumber(bank, right);
  return leftValue != null && rightValue != null && leftValue == rightValue;
}

/// Whether two numbers of [bank] are one account, also when one of them is
/// written the way an SMS shows it: "5107******011", "6011".
///
/// For telling the user's accounts apart. Unlike [accountNumbersMatch], two
/// whole numbers that only end the same are two accounts.
bool isSameAccount(Bank bank, String? left, String? right) =>
    registeredAccountNumbersMatch(bank, left, right) ||
    _maskedAccountNumbersMatch(left, right, minimumEvidence: 3);

/// Whether [typed] can be the whole number of an account that Totals only has
/// as [number]. "5107011" can't, for "5107******011": those are just the
/// digits that the SMS shows.
bool completesAccountNumber({
  required String number,
  required String typed,
}) {
  final patterns = _accountMaskPatterns(number, typed);
  if (patterns == null || !isWholeAccountNumber(typed)) return false;
  final (part, whole) = patterns;
  if (whole.length <= part.replaceAll('?', '').length) return false;
  if (!part.contains('?')) return whole.endsWith(part);
  if (part.length == whole.length) {
    return Iterable<int>.generate(part.length)
        .every((index) => part[index] == '?' || part[index] == whole[index]);
  }
  // A bank isn't exact about the number of stars.
  final beginning = _literalMaskPrefix(part).replaceFirst(_leadingZeros, '');
  return whole.replaceFirst(_leadingZeros, '').startsWith(beginning) &&
      whole.endsWith(_literalMaskSuffix(part));
}

bool accountHolderNamesMatch(String? left, String? right) {
  final leftValue = canonicalAccountHolderName(left);
  final rightValue = canonicalAccountHolderName(right);
  return leftValue != null && leftValue == rightValue;
}

/// Finds the registered account that owns parsed SMS data.
///
/// A unique greeting name is strongest because parsed numbers in a transfer
/// can describe the counterparty. For a wallet, a learned device-local SIM
/// subscription is next, followed by a uniquely matching parsed number. This
/// precedence is deliberate: wallet transfer parsers can extract the
/// counterparty number, while the greeting and delivering SIM describe the
/// user's wallet. A bank account isn't tied to a SIM (one SIM gets the
/// messages of all of someone's accounts), so there the number comes first.
Account? resolveAccountOwnership({
  required Bank bank,
  required Iterable<Account> accounts,
  String? parsedAccountNumber,
  String? parsedAccountHolderName,
  int? sourceSubscriptionId,
}) {
  final bankAccounts =
      accounts.where((account) => account.bank == bank.id).toList();
  if (bankAccounts.isEmpty) return null;

  final subscriptionMatches = sourceSubscriptionId != null &&
          sourceSubscriptionId >= 0
      ? bankAccounts
          .where((account) => account.smsSubscriptionId == sourceSubscriptionId)
          .toList()
      : const <Account>[];
  final numberMatches = parsedAccountNumber?.trim().isNotEmpty == true
      ? bankAccounts
          .where((account) => accountNumbersMatch(
                bank,
                parsedAccountNumber,
                account.accountNumber,
              ))
          .toList()
      : const <Account>[];
  final nameMatches = parsedAccountHolderName?.trim().isNotEmpty == true
      ? bankAccounts
          .where((account) => accountHolderNamesMatch(
                parsedAccountHolderName,
                account.accountHolderName,
              ))
          .toList()
      : const <Account>[];

  // A greeting match is explicit owner context. A different parsed number is
  // commonly the transfer counterparty, so it must not override the greeting.
  if (nameMatches.length == 1) {
    return nameMatches.single;
  }

  if (bank.simBased != true && numberMatches.length == 1) {
    return numberMatches.single;
  }

  // The delivering SIM identifies the user's wallet. A parsed number can
  // still be the receiver/sender mentioned inside the transaction body.
  if (subscriptionMatches.length == 1) {
    return subscriptionMatches.single;
  }

  if (numberMatches.length == 1) return numberMatches.single;

  return null;
}

/// Finds the registered account an SMS is about, or null when it doesn't say.
///
/// At a bank, "your account 1000****9911" says it best. The greeting only
/// names the person, and one person can have two accounts there: the number
/// tells them apart. A wallet goes by its greeting and SIM alone.
///
/// A message that says nothing goes to the default account, unless
/// [allowDefault] is false.
Account? resolveSmsOwnership({
  required Bank bank,
  required Iterable<Account> accounts,
  required String messageBody,
  String? parsedAccountNumber,
  int? sourceSubscriptionId,
  bool allowDefault = true,
}) {
  final bankAccounts =
      accounts.where((account) => account.bank == bank.id).toList();
  if (bank.simBased != true) {
    final greeted = _accountsGreetedByName(messageBody, bankAccounts);
    // The bank greets someone who isn't registered. Whatever else the message
    // says, it isn't about one of these accounts.
    if (greeted != null && greeted.isEmpty) return null;
    final named = accountNamedInSms(
      bank: bank,
      accounts: bankAccounts,
      messageBody: messageBody,
    );
    if (named != null) return named;
    if (greeted != null) {
      // No number, or one that fits none of the accounts: people mistype
      // numbers, so the person greeted still gets the payment.
      if (greeted.length == 1) return greeted.single;
      final fitting = greeted
          .where((account) => accountNumbersMatch(
                bank,
                parsedAccountNumber,
                account.accountNumber,
              ))
          .toList(growable: false);
      return fitting.length == 1 ? fitting.single : null;
    }
  }

  final greeting = _openingAccountGreeting(messageBody);
  final greetingOwner = _accountHolderNameFromGreeting(
    greeting,
    bankAccounts,
  );

  // A concrete name in the opening greeting describes the wallet owner. If
  // that person has not been added, lower-priority SIM/number evidence must
  // not make the SMS look like it belongs to a registered counterparty.
  if (greeting != null &&
      !_isGenericAccountGreeting(greeting) &&
      greetingOwner == null) {
    return null;
  }
  if (greetingOwner != null) {
    return resolveAccountOwnership(
      bank: bank,
      accounts: bankAccounts,
      parsedAccountHolderName: greetingOwner,
    );
  }

  // Some bank messages mention both a counterparty account and the user's
  // destination/source account. Old parsers could pick the first number in
  // the body (for example, the Telebirr sender in a Dashen credit), so prefer
  // an account number explicitly anchored to "your account". Treat ambiguous
  // or unmatched explicit context as a veto instead of falling back to the
  // counterparty number.
  final contextualNumbers = _ownerAccountNumbersFromMessage(messageBody);
  if (contextualNumbers.isNotEmpty) {
    final contextualMatches = bankAccounts
        .where(
          (account) => contextualNumbers.any(
            (number) => accountNumbersMatch(
              bank,
              number,
              account.accountNumber,
            ),
          ),
        )
        .toList(growable: false);
    if (contextualMatches.length == 1) {
      return contextualMatches.single;
    }
    return null;
  }

  final resolved = resolveAccountOwnership(
    bank: bank,
    accounts: bankAccounts,
    // Wallet parsers frequently expose the transfer counterparty as the raw
    // account number. Owner name/SIM evidence is required for SIM wallets.
    parsedAccountNumber: bank.simBased == true ? null : parsedAccountNumber,
    parsedAccountHolderName: greetingOwner,
    sourceSubscriptionId: sourceSubscriptionId,
  );
  if (resolved != null) return resolved;

  // The bank's one user-designated default is the safe destination only after
  // the message has passed the explicit greeting and "your account" vetoes
  // above. This handles genuinely generic SMS without swallowing transactions
  // that clearly name another owner or account.
  if (!allowDefault) return null;
  final defaultAccounts = bankAccounts
      .where((account) => account.isDefault)
      .toList(growable: false);
  if (defaultAccounts.length == 1) return defaultAccounts.single;
  return null;
}

/// The one registered account that the message's "your account <number>"
/// fits, or null when it names none of them or more than one.
Account? accountNamedInSms({
  required Bank bank,
  required Iterable<Account> accounts,
  required String messageBody,
}) {
  final numbers = _yourAccountNumbers(messageBody).toSet();
  if (numbers.isEmpty) return null;
  final matches = accounts
      .where((account) => account.bank == bank.id)
      .where((account) => numbers.any(
            (number) =>
                accountNumbersMatch(bank, number, account.accountNumber),
          ))
      .toList(growable: false);
  return matches.length == 1 ? matches.single : null;
}

/// The one account whose number a saved [payment] carries, or null when the
/// number fits none of them or more than one. [messageBody] is the payment's
/// SMS, when it's at hand: it can say that the number is someone else's.
Account? accountByOwnNumber({
  required Bank bank,
  required Iterable<Account> accounts,
  required Transaction payment,
  String? messageBody,
}) {
  // A wallet's number can be the other person's.
  if (bank.simBased == true || payment.bankId != bank.id) return null;
  final bankAccounts =
      accounts.where((account) => account.bank == bank.id).toList();
  List<Account>? greeted;
  if (messageBody != null) {
    greeted = _accountsGreetedByName(messageBody, bankAccounts);
    if (greeted != null && greeted.isEmpty) return null;
    final named = accountNamedInSms(
      bank: bank,
      accounts: bankAccounts,
      messageBody: messageBody,
    );
    if (named != null) return named;
  }
  final fitting = bankAccounts
      .where((account) => accountNumbersMatch(
            bank,
            payment.accountNumber,
            account.accountNumber,
          ))
      .toList(growable: false);
  if (fitting.length != 1) return null;
  final account = fitting.single;
  return greeted == null || greeted.contains(account) ? account : null;
}

/// The person an SMS is about: the one it greets by name, or the holder of the
/// account number it shows. Null when it says neither.
///
/// Someone who has no account here only counts when the message opens with the
/// name, as everywhere in Totals. After "Ref: ..." it can just as well be the
/// user, who called the account "My salary".
AccountHolderInSms? accountHolderInSms({
  required Bank bank,
  required Iterable<Account> accounts,
  required String messageBody,
  String? parsedAccountNumber,
}) {
  final bankAccounts =
      accounts.where((account) => account.bank == bank.id).toList();
  final greeting = _openingAccountGreeting(messageBody);
  final greeted = _accountsGreetedByName(messageBody, bankAccounts);
  if (greeted != null && greeted.isEmpty) {
    return (name: greeting!, isRegistered: false);
  }

  if (bank.simBased != true) {
    final named = accountNamedInSms(
      bank: bank,
      accounts: bankAccounts,
      messageBody: messageBody,
    );
    if (named != null) return _holderOf(named);
  }
  if (greeted != null) {
    final holders = {for (final account in greeted) _holderOf(account)};
    // "Dear Abebe" can be either of two people called Abebe.
    return holders.length == 1
        ? holders.single
        : (name: greeting!, isRegistered: true);
  }
  final laterGreeting = _nameInGreeting(_laterGreeting.firstMatch(messageBody));
  if (laterGreeting != null) {
    final holders = {
      for (final account in bankAccounts)
        if (_hasWords(
          laterGreeting,
          canonicalAccountHolderName(account.accountHolderName),
        ))
          _holderOf(account),
    };
    if (holders.length == 1) return holders.single;
  }

  // A wallet's number can be the other person's.
  if (bank.simBased == true) return null;
  final fitting = bankAccounts
      .where((account) => accountNumbersMatch(
            bank,
            parsedAccountNumber,
            account.accountNumber,
          ))
      .toList(growable: false);
  return fitting.length == 1 ? _holderOf(fitting.single) : null;
}

/// The person's name, and whether one of the accounts is theirs.
typedef AccountHolderInSms = ({String name, bool isRegistered});

AccountHolderInSms _holderOf(Account account) =>
    (name: account.accountHolderName, isRegistered: true);

/// "Ref: EC100028708889. Dear HANA GIRMA, you have ..."
final RegExp _laterGreeting = RegExp(
  r'^[^\r\n]{1,60}?[:.,;-]\s*dear\s+([^,;:\r\n]{1,100})',
  caseSensitive: false,
);

bool _hasWords(String text, String? words) =>
    words != null &&
    RegExp('(?:^|\\s)${RegExp.escape(words)}(?:\\s|\$)').hasMatch(text);

/// The numbers in "your account 1000****9911", also written as "your A/C",
/// "your Acc" or "your Dashen account", and also when the number starts with
/// its hidden digits. Only good for finding an account: a number that fits
/// none proves nothing, unlike one of [_ownerAccountNumbersFromMessage].
Iterable<String> _yourAccountNumbers(String messageBody) sync* {
  for (final match in _yourAccountNumber.allMatches(messageBody)) {
    // "your telebirr account 2519..." is not an account at this bank.
    if (_walletWord.hasMatch(match.group(1) ?? '')) continue;
    final value = match.group(2)!.trim();
    if (!value.contains(RegExp(r'\d'))) continue;
    yield value;
    // An amount or a date can follow the number: "1000****9911 500.00".
    final firstWord = value.split(RegExp(r'\s')).first;
    if (firstWord != value && firstWord.length > 4) yield firstWord;
  }
}

final RegExp _yourAccountNumber = RegExp(
  r'''\byour\s+((?:(?!to\b|from\b|into\b|in\b|for\b|of\b|on\b|and\b)[a-z-]+\s+){0,2}?)'''
  r'''(?:account|acct|acc|a/c)(?![a-z])\.?\s*(?:(?:number|no)(?![a-z])\.?\s*)?'''
  r'''(?:(?:is|ending(?:\s+(?:in|with))?)\s+|:\s*)?['"\u2018\u2019(]?'''
  r'''([+0-9*x#\u2022][+0-9x*#\u2022\\/\-\s]{2,39})''',
  caseSensitive: false,
);
final RegExp _walletWord =
    RegExp(r'birr|pesa|wallet|e-?money', caseSensitive: false);

List<String> _ownerAccountNumbersFromMessage(String messageBody) {
  final matches = RegExp(
    r'''\byour\s+(?:(?:e-?money|bank|telebirr)\s+)?account(?:\s+(?:number|no\.?))?\s*(?:is|:)?\s*['"\u2018\u2019]?([+0-9][+0-9Xx*\\/\-\s]{2,39})''',
    caseSensitive: false,
    multiLine: true,
  ).allMatches(messageBody);
  final values = <String>[];
  for (final match in matches) {
    final value = match.group(1)?.trim();
    if (value == null || !RegExp(r'\d').hasMatch(value)) continue;
    if (!values.contains(value)) values.add(value);
  }
  return values;
}

/// Returns a user-entered holder name only when it appears in a greeting at
/// the beginning of the SMS. Arbitrary body matches are deliberately rejected
/// because counterparties may share a name with another registered owner.
String? accountHolderNameFromGreeting(
  String messageBody,
  Iterable<Account> accounts,
) {
  return _accountHolderNameFromGreeting(
    _openingAccountGreeting(messageBody),
    accounts,
  );
}

/// Extracts a non-generic account-holder suggestion from the opening SMS
/// greeting. This is intentionally limited to the first line so names of
/// transfer counterparties in the body cannot become onboarding suggestions.
String? suggestedAccountHolderNameFromSms(String messageBody) {
  final match = RegExp(
    r'^\s*(?:dear|hi|hello)\s+([^,;:\r\n]{1,100})',
    caseSensitive: false,
  ).firstMatch(messageBody);
  final raw = match
      ?.group(1)
      ?.trim()
      .replaceFirst(_sentenceAfterGreeting, '')
      .replaceAll(RegExp(r'[\s.!]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ');
  final canonical = canonicalAccountHolderName(raw);
  if (canonical == null || _isGenericAccountGreeting(canonical)) return null;
  return raw;
}

/// Whether the SMS explicitly greets a person who is not uniquely represented
/// by one of the supplied accounts.
///
/// This is useful when repairing old rows: `Dear KIDIST ... to EYOSIAS` proves
/// that an Eyosias owner assignment is wrong even if Kidist is not currently a
/// registered account.
bool hasUnmatchedSpecificAccountGreeting(
  String messageBody,
  Iterable<Account> accounts,
) {
  final greeting = _openingAccountGreeting(messageBody);
  if (greeting == null || _isGenericAccountGreeting(greeting)) return false;
  return _accountHolderNameFromGreeting(greeting, accounts) == null;
}

/// Whether the SMS greets a person by name who holds none of these accounts.
/// Unlike [hasUnmatchedSpecificAccountGreeting], a name that two of them share
/// is not someone else's.
bool greetsSomeoneElse(String messageBody, Iterable<Account> accounts) {
  final greeted = _accountsGreetedByName(messageBody, accounts);
  return greeted != null && greeted.isEmpty;
}

/// Whether "Dear [name]" means someone who is called [holder] in Totals.
bool isGreetedAs(String name, {required String holder}) => !greetsSomeoneElse(
      'Dear $name,',
      [
        Account(
          accountNumber: '',
          bank: 0,
          balance: 0,
          accountHolderName: holder,
        ),
      ],
    );

/// The accounts of the person the SMS greets, empty when that person has none
/// here, or null when it greets nobody by name.
List<Account>? _accountsGreetedByName(
  String messageBody,
  Iterable<Account> accounts,
) {
  final greeting = _openingAccountGreeting(messageBody);
  if (greeting == null || _isGenericAccountGreeting(greeting)) return null;

  bool greets(String name) => _hasWords(greeting, name);
  final byFullName = <Account>[];
  final byFirstName = <Account>[];
  for (final account in accounts) {
    final name = canonicalAccountHolderName(account.accountHolderName);
    if (name == null) continue;
    if (greets(name)) byFullName.add(account);
    if (greets(name.split(' ').first)) byFirstName.add(account);
  }
  return byFullName.isNotEmpty ? byFullName : byFirstName;
}

String? _openingAccountGreeting(String messageBody) {
  final greetingMatch = RegExp(
    r'^\s*(?:dear|hi|hello)\s+([^,;:\r\n]{1,100})',
    caseSensitive: false,
  ).firstMatch(messageBody);
  return _nameInGreeting(greetingMatch);
}

String? _nameInGreeting(RegExpMatch? greeting) => canonicalAccountHolderName(
      greeting?.group(1)?.replaceFirst(_sentenceAfterGreeting, ''),
    );

/// Without a comma the sentence runs on right after the name: "Dear Abebe your
/// Account ... from Kidist Alemu" greets Abebe, not Kidist.
final RegExp _sentenceAfterGreeting = RegExp(
  r'(?<=\S)\s+(?:you|your|we|this|the|etb|birr)\b.*$',
  caseSensitive: false,
);

bool _isGenericAccountGreeting(String greeting) {
  return RegExp(
    r'^(?:(?:valued|dear)\s+)?(?:customer|user|client|member|sir|madam)\b',
    caseSensitive: false,
  ).hasMatch(greeting);
}

String? _accountHolderNameFromGreeting(
  String? greeting,
  Iterable<Account> accounts,
) {
  if (greeting == null || _isGenericAccountGreeting(greeting)) return null;

  final fullMatches = <String>[];
  final firstNameMatches = <String>[];
  for (final account in accounts) {
    final name = canonicalAccountHolderName(account.accountHolderName);
    if (name == null) continue;
    final nameParts = name.split(' ').where((part) => part.isNotEmpty).toList();
    final firstName = nameParts.isEmpty ? name : nameParts.first;
    final fullNameMatch = RegExp(
      '(?:^|\\s)${RegExp.escape(name)}(?:\\s|\$)',
      caseSensitive: false,
    ).hasMatch(greeting);
    final firstNameMatch = RegExp(
      '(?:^|\\s)${RegExp.escape(firstName)}(?:\\s|\$)',
      caseSensitive: false,
    ).hasMatch(greeting);
    if (fullNameMatch && !fullMatches.contains(account.accountHolderName)) {
      fullMatches.add(account.accountHolderName);
    }
    if (firstNameMatch &&
        !firstNameMatches.contains(account.accountHolderName)) {
      firstNameMatches.add(account.accountHolderName);
    }
  }
  if (fullMatches.length == 1) return fullMatches.single;
  if (fullMatches.length > 1) return null;
  return firstNameMatches.length == 1 ? firstNameMatches.single : null;
}

/// Shared predicate for summaries, lists, APIs, reparse, and deletion.
Account? resolveTransactionOwnership({
  required Transaction transaction,
  required Bank bank,
  required Iterable<Account> accounts,
}) {
  if (transaction.bankId != bank.id) return null;
  final bankAccounts =
      accounts.where((account) => account.bank == bank.id).toList();
  if (bankAccounts.isEmpty) return null;

  final ownedNumber = transaction.ownerAccountNumber?.trim();
  if (ownedNumber != null && ownedNumber.isNotEmpty) {
    final matches = bankAccounts
        .where((account) => registeredAccountNumbersMatch(
              bank,
              ownedNumber,
              account.accountNumber,
            ))
        .toList();
    if (matches.isNotEmpty) return matches.length == 1 ? matches.single : null;
    // The account got its whole number after this was written down, by an
    // import that was still at work or in a backup.
    final fitting = bankAccounts
        .where((account) =>
            isSameAccount(bank, ownedNumber, account.accountNumber))
        .toList();
    return fitting.length == 1 ? fitting.single : null;
  }

  return resolveAccountOwnership(
    bank: bank,
    accounts: bankAccounts,
    // For SIM-backed wallets this field may identify the transfer recipient,
    // not the user's wallet. Only persisted owner/SIM evidence is safe here.
    parsedAccountNumber:
        bank.simBased == true ? null : transaction.accountNumber,
    sourceSubscriptionId: transaction.sourceSubscriptionId,
  );
}

bool transactionBelongsToAccount({
  required Transaction transaction,
  required Account account,
  required Bank bank,
  required Iterable<Account> accounts,
}) {
  final owner = resolveTransactionOwnership(
    transaction: transaction,
    bank: bank,
    accounts: accounts,
  );
  return owner != null &&
      registeredAccountNumbersMatch(
        bank,
        owner.accountNumber,
        account.accountNumber,
      );
}
