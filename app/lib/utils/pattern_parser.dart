import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/transaction_link_utils.dart';

/// Nothing here is printed: a message, what it says and the patterns (a taught
/// one can hold the user's own name) don't belong in the phone's log.
class PatternParser {
  /// In the details: which pattern read the message, by its regex. Two
  /// messages with the same one are messages of the same type.
  static const String patternDetail = 'patternRegex';

  /// In the details: whether the transaction number stands in the message.
  /// Without one, Totals makes a reference from the date.
  static const String hasNumberDetail = 'hasTransactionNumber';

  /// In the details: whether the name is a guess from the words around it,
  /// because the pattern reads none.
  static const String nameIsGuessDetail = 'nameIsGuess';

  /// In the details: the account number as it stands in the message. At a bank
  /// that hides digits, `accountNumber` is only the end of it.
  static const String shownAccountDetail = 'shownAccountNumber';

  /// Resolves [senderAddress] to a bank, then checks only that bank's patterns.
  /// Returns a map of extracted data if a match is found, or null otherwise.
  static Future<Map<String, dynamic>?> extractTransactionDetails(
      String messageBody,
      String senderAddress,
      DateTime? messageDate,
      List<SmsPattern> patterns,
      {required List<Bank> banks}) async {
    String cleanBody = messageBody.trim();
    final senderBank = findBestBankForSenderAddress(senderAddress, banks);
    if (senderBank == null) return null;

    final bankPatterns = patterns
        .where((pattern) => pattern.bankId == senderBank.id)
        .toList(growable: false);

    for (final pattern in bankPatterns) {
      // 2. Try to match regex
      try {
        RegExp regExp = RegExp(pattern.regex,
            caseSensitive: false, multiLine: true, dotAll: true);
        RegExpMatch? match = regExp.firstMatch(cleanBody);

        if (match != null) {
          final Map<String, dynamic> extracted = {};

          // Extract known named groups
          // We support: amount, balance, account, reference, creditor, receiver,
          // sender/source (for incoming transfers), time

          extracted['type'] = pattern.type;
          extracted['bankId'] = pattern.bankId; // Default bank ID from pattern
          extracted['patternDescription'] = pattern.description;
          extracted[patternDetail] = pattern.regex;

          if (match.groupNames.contains('amount')) {
            final cleanedAmount = _cleanNumber(match.namedGroup('amount'));
            extracted['amount'] = double.tryParse(cleanedAmount ?? "");
          }
          if (match.groupNames.contains('balance')) {
            extracted['currentBalance'] =
                _cleanNumber(match.namedGroup('balance'));
          }
          if (match.groupNames.contains('account')) {
            String? raw = match.namedGroup('account');

            if (raw != null) {
              extracted[shownAccountDetail] = raw;
              // Use bank configuration for account extraction
              if (senderBank.uniformMasking == true &&
                  senderBank.maskPattern != null) {
                // Extract last N digits based on mask pattern
                if (raw.length >= senderBank.maskPattern!) {
                  extracted['accountNumber'] =
                      raw.substring(raw.length - senderBank.maskPattern!);
                } else {
                  extracted['accountNumber'] = raw;
                }
              } else {
                // No masking or uniformMasking is false - use full account number
                extracted['accountNumber'] = raw;
              }
            }
          }

          final captured = match.groupNames.contains('reference')
              ? match.namedGroup('reference')?.trim()
              : null;
          final wordOnly = captured != null && !_digit.hasMatch(captured);
          if (captured != null) {
            extracted['reference'] =
                wordOnly ? _followingReference(match, captured) : captured;
          }
          if (match.groupNames.contains('type')) {
            final rawType = match.namedGroup('type');
            final normalized = _normalizeType(rawType);
            if (normalized != null) {
              extracted['type'] = normalized;
            }
          }
          if (match.groupNames.contains('creditor')) {
            extracted['creditor'] = match.namedGroup('creditor');
          }
          if (match.groupNames.contains("receiver")) {
            extracted['receiver'] = match.namedGroup('receiver');
          }
          _assignOptionalAmount(
            extracted,
            'serviceCharge',
            match,
            const [
              'serviceCharge',
              'ServiceCharge',
              'servicecharge',
              'service_charge'
            ],
          );
          _assignOptionalAmount(
            extracted,
            'vat',
            match,
            const ['vat', 'VAT'],
          );
          // Other charges taught in the app (e.g. a disaster recovery levy)
          // have no column of their own, so they count as service charge.
          final extraFees = <String, dynamic>{};
          _assignOptionalAmount(
            extraFees,
            'extraFee',
            match,
            const ['extraFee'],
          );
          final extraFee = extraFees['extraFee'] as double?;
          if (extraFee != null) {
            final serviceCharge =
                (extracted['serviceCharge'] as num?)?.toDouble() ?? 0.0;
            extracted['serviceCharge'] = serviceCharge + extraFee;
          }
          String? counterparty = _firstNamedGroup(match, const [
            'sender',
            'source',
            'agent',
            'payer',
            'from',
          ]);
          final rawType = (extracted['type'] ?? pattern.type).toString();
          final normalized = rawType.toUpperCase();
          if (normalized.contains('CREDIT')) {
            // Someone who taught the pattern said there is no name, so
            // Totals doesn't look for one ("from Google Play").
            if (counterparty == null && !_isTaught(pattern)) {
              counterparty = _fallbackCounterparty(cleanBody);
              if (counterparty != null && extracted['creditor'] == null) {
                extracted[nameIsGuessDetail] = true;
              }
            }
            if (counterparty != null && counterparty.trim().isNotEmpty) {
              extracted['creditor'] ??= counterparty.trim();
            }
          }
          if (match.groupNames.contains('time')) {
            // Date parsing is complex, for now store raw string or try basic parse
            // Ideally the regex extracts ISO-like or we have a date parser helper
            extracted['raw_time'] = match.namedGroup('time');
            extracted['time'] = DateTime.now()
                .toIso8601String(); // Default to now if parse fails
          } else {
            extracted['time'] = DateTime.now().toIso8601String();
          }

          final transactionLink =
              TransactionLinkUtils.extractTransactionLinkFromMessage(
            messageBody: cleanBody,
            pattern: pattern,
            reference: extracted['reference']?.toString(),
          );
          if (transactionLink != null) {
            extracted['transactionLink'] = transactionLink;
            final linkedReference =
                TransactionLinkUtils.extractReferenceFromLink(
              transactionLink,
            );
            if ((extracted['reference']?.toString().trim().isEmpty ?? true) &&
                linkedReference != null &&
                _digit.hasMatch(linkedReference)) {
              extracted['reference'] = linkedReference;
            }
          }

          extracted[hasNumberDetail] =
              extracted['reference']?.toString().trim().isNotEmpty ?? false;
          if ((pattern.refRequired == false || wordOnly) &&
              extracted["reference"] == null) {
            final fallbackDate = messageDate ?? DateTime.now();
            extracted["reference"] =
                "${pattern.bankId}_${fallbackDate.toIso8601String()}";
          }

          final requiresReference = pattern.refRequired == true;
          final requiresAccount = pattern.hasAccount == true &&
              match.groupNames.contains('account');

          // Something the pattern needs is missing: try the next one.
          if (extracted['amount'] == null) continue;
          if (match.groupNames.contains('balance') &&
              extracted['currentBalance'] == null) {
            continue;
          }
          if (requiresReference && extracted['reference'] == null) continue;
          if (requiresAccount && extracted['accountNumber'] == null) continue;
          if (pattern.bankId != senderBank.id ||
              extracted['bankId'] != senderBank.id) {
            continue;
          }

          // CBE sometimes reports the gross debit, including the named fees.
          // Expense totals add those fees back to the principal.
          if (pattern.bankId == 1 &&
              !_isTaught(pattern) &&
              pattern.type == 'DEBIT' &&
              _inclusive.hasMatch(match[0]!)) {
            _assignOptionalAmount(
                extraFees, 'levy', match, const ['disasterRecovery']);
            int cents(Object? value) => (((value as num?) ?? 0) * 100).round();
            final charge =
                cents(extracted['serviceCharge']) + cents(extraFees['levy']);
            final fees = charge + cents(extracted['vat']);
            final gross = cents(extracted['amount']);
            if (fees > 0 && fees <= gross) {
              extracted['amount'] = (gross - fees) / 100;
              extracted['serviceCharge'] = charge / 100;
            }
          }

          return extracted;
        }
      } catch (e) {
        print("debug: A pattern could not be tried: ${e.runtimeType}");
        // Continue to next pattern
      }
    }

    return null; // No match found
  }

  static final _inclusive = RegExp(
    r'\bincluding\s+\.?(?:service\s+charge|s\.charge)\b',
    caseSensitive: false,
  );
  static final _digit = RegExp(r'\d');

  // Some downloaded patterns stop at "number is". Only the next token
  // can repair that capture, never a balance or date later in the SMS.
  static String? _followingReference(RegExpMatch match, String word) {
    if (word.isEmpty) return null;
    final next = RegExp(
      r'(?:number|reference|ref|id|no\.?)\s*[:#-]?\s*\b' +
          RegExp.escape(word) +
          r'\b[\s:#-]+([a-z0-9@.\-]*[a-z0-9])(?=\s|[.,;!?)]|$)',
      caseSensitive: false,
    ).firstMatch(match.input.substring(match.start))?.group(1);
    return next != null && _digit.hasMatch(next) ? next : null;
  }

  static bool _isTaught(SmsPattern pattern) =>
      pattern.description.startsWith(CustomSmsPattern.descriptionPrefix);

  static void _assignOptionalAmount(
    Map<String, dynamic> target,
    String key,
    RegExpMatch match,
    List<String> groupNames,
  ) {
    for (final name in groupNames) {
      if (!match.groupNames.contains(name)) continue;
      final cleaned = _cleanNumber(match.namedGroup(name));
      final value = cleaned == null ? null : double.tryParse(cleaned);
      if (value != null) {
        target[key] = value;
      }
      return;
    }
  }

  static String? _firstNamedGroup(
    RegExpMatch match,
    List<String> groupNames,
  ) {
    for (final name in groupNames) {
      if (!match.groupNames.contains(name)) continue;
      final value = match.namedGroup(name);
      if (value != null && value.trim().isNotEmpty) return value;
    }
    return null;
  }

  static String? _fallbackCounterparty(String body) {
    final patterns = [
      RegExp(
        r'from\s+(.+?)\s+(?:to|on|at|ref|reference|transaction|balance)',
        caseSensitive: false,
      ),
      RegExp(
        r'by\s+(.+?)\s+(?:on|through|ref|reference|transaction|balance)',
        caseSensitive: false,
      ),
      RegExp(
        r'with\s+agent\s+(.+?)\s+(?:on|at|ref|reference|transaction|balance)',
        caseSensitive: false,
      ),
    ];

    for (final pattern in patterns) {
      final match = pattern.firstMatch(body);
      if (match == null) continue;
      final value = match.group(1)?.trim();
      if (value == null || value.isEmpty) continue;
      if (value.toLowerCase().contains('your account')) continue;
      if (value.toLowerCase().contains('your telebirr')) continue;
      if (value.toLowerCase().contains('your mpesa')) continue;
      return value;
    }
    return null;
  }

  static String? _cleanNumber(String? input) {
    if (input == null) return null;

    String cleaned = input.replaceAll(',', '').trim();
    cleaned = cleaned.replaceAll(RegExp(r'[^0-9.]$'), '');
    cleaned = cleaned.replaceAll(RegExp(r'\.+$'), '');

    return cleaned;
  }

  static String? _normalizeType(String? rawType) {
    if (rawType == null) return null;
    final lower = rawType.toLowerCase();
    if (lower.contains('debit')) return 'DEBIT';
    if (lower.contains('credit')) return 'CREDIT';
    return null;
  }
}
