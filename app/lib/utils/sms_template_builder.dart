/// Builds an SMS pattern from one example message the user labeled by tapping.
///
/// The user points at the amount (and optionally the balance, account, other
/// party and reference) in a real message. [SmsTemplateBuilder] turns that into
/// a regex with the named groups `PatternParser` already reads, so custom
/// patterns run through the same parser as the built-in ones. Words that change
/// between messages of the same kind (names, dates, references) are found by
/// [SmsTemplateAligner] and matched loosely; everything after the last labeled
/// field is dropped, because banks change their footers all the time.
library;

import 'dart:math' as math;

/// Parts of a message the user can point at.
enum SmsTemplateField {
  amount,
  balance,
  account,
  counterparty,
  reference,

  /// A service charge or fee.
  fee,
  vat,

  /// Any other charge, e.g. a disaster recovery levy. Counted as a fee.
  otherFee,
}

extension SmsTemplateFieldInfo on SmsTemplateField {
  /// Money fields: only number tokens can be picked.
  bool get isNumeric => switch (this) {
        SmsTemplateField.amount ||
        SmsTemplateField.balance ||
        SmsTemplateField.fee ||
        SmsTemplateField.vat ||
        SmsTemplateField.otherFee =>
          true,
        _ => false,
      };

  bool get isFee =>
      this == SmsTemplateField.fee ||
      this == SmsTemplateField.vat ||
      this == SmsTemplateField.otherFee;

  bool get isRequired => this == SmsTemplateField.amount;

  /// Names and references can span several words.
  bool get allowsRange =>
      this == SmsTemplateField.counterparty ||
      this == SmsTemplateField.reference;

  String get placeholder => switch (this) {
        SmsTemplateField.amount => '{amount}',
        SmsTemplateField.balance => '{balance}',
        SmsTemplateField.account => '{account}',
        SmsTemplateField.counterparty => '{name}',
        SmsTemplateField.reference => '{ref}',
        SmsTemplateField.fee => '{fee}',
        SmsTemplateField.vat => '{vat}',
        SmsTemplateField.otherFee => '{otherFee}',
      };

  /// The named group `PatternParser` reads for this field. The other party
  /// is a `sender` on money in (it becomes the creditor) and a `receiver` on
  /// money out. Other fees use `extraFee`, which the parser adds to the
  /// service charge.
  String groupName({required bool isCredit}) => switch (this) {
        SmsTemplateField.amount => 'amount',
        SmsTemplateField.balance => 'balance',
        SmsTemplateField.account => 'account',
        SmsTemplateField.counterparty => isCredit ? 'sender' : 'receiver',
        SmsTemplateField.reference => 'reference',
        SmsTemplateField.fee => 'serviceCharge',
        SmsTemplateField.vat => 'vat',
        SmsTemplateField.otherFee => 'extraFee',
      };
}

/// A word, number, punctuation mark or run of whitespace in a message.
class SmsToken {
  const SmsToken(this.text, this.start);

  final String text;

  /// Offset of the token in the tokenized body.
  final int start;

  int get end => start + text.length;
  bool get isSpace => text.trim().isEmpty;
  bool get hasDigit => SmsTokenizer._digit.hasMatch(text);
}

/// An inclusive range of token indices.
class SmsTokenRange {
  const SmsTokenRange(this.start, this.end);

  final int start;
  final int end;

  bool contains(int index) => index >= start && index <= end;

  @override
  bool operator ==(Object other) =>
      other is SmsTokenRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// Splits messages into tappable tokens.
///
/// Punctuation is peeled off words, so `1,250.00.` gives the number and the
/// period, and a currency glued to a number (`ETB1,250.00`) is split in two.
/// So are a sign before a number (`-1,250.00`, `ETB-1,250.00`) and the period
/// of `Br.500`: the number is a word of its own, whatever stands before it.
class SmsTokenizer {
  SmsTokenizer._();

  static final RegExp _digit = RegExp(r'\d');
  static final RegExp _chunks = RegExp(r'\s+|\S+');
  // Letters in any script, so Amharic, Tigrinya or Arabic words are words too.
  static final RegExp _alnum = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final RegExp _letter = RegExp(r'\p{L}', unicode: true);
  static final RegExp _url =
      RegExp(r'^(?:https?://|www\.)', caseSensitive: false);

  /// The currency words that stand beside a number, for a pattern.
  static const String currencyWords = '(?:ETB|BIRR|BR|USD|ብር)';
  static final RegExp _currency =
      RegExp('^$currencyWords\$', caseSensitive: false);
  // A number to its end, so a date, a time or a code ("BR-2026-0042") that
  // begins like one isn't cut in two.
  static const String _wholeNumber = r'\d[\d,]*(?:\.\d+)?(?![\d/:-])';
  static final RegExp _currencyPrefix = RegExp(
    '^($currencyWords)'
    r'(?:(?=\d)|([.:]?[-+−–]?)(?='
    '$_wholeNumber'
    r')|([-+−–])$)',
    caseSensitive: false,
  );
  static final RegExp _currencySuffix =
      RegExp(r'^(\d[\d,]*(?:\.\d+)?)(ETB|BIRR|BR)$', caseSensitive: false);

  /// A minus or a plus before a number, or before its currency. A plus before
  /// a long number is part of it: that's a phone number (+251911...).
  static final RegExp _sign = RegExp(
    '^(?:[-−–](?=(?:$currencyWords[.:]?)?$_wholeNumber)'
    r'|\+(?=(?:'
    '$currencyWords'
    r'[.:]?)?(?:\d{1,3}(?:,\d{3})+|\d{1,7})(?:\.\d+)?(?![\d,/:-]))'
    '|[-+−–](?=$currencyWords\$))',
    caseSensitive: false,
  );

  static const String _leading = '([{<"\'#';
  // Also the Ethiopic full stop, comma and colons: ፡ ። ፣ ፤ ፥ ፦ ፧ ፨.
  static const String _trailing = ')]}>"\'.,;:!?፡።፣፤፥፦፧፨';

  /// An account number with its first digits hidden, ####5678: there the # is
  /// part of it. In #1000****5678 it isn't.
  static final RegExp _hiddenStart = RegExp(r'##+\d');

  /// An Ethiopic mark ends the word before it, also with no space after it.
  /// Not the colon of a time (3፡30).
  static final RegExp _ethiopicMark = RegExp(r'[።-፨]|(?<!\d)፡|፡(?!\d)');

  /// Words that change between messages even without digits.
  static const Set<String> _volatileWords = <String>{
    'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'sept', //
    'oct', 'nov', 'dec', 'january', 'february', 'march', 'april', 'june',
    'july', 'august', 'september', 'october', 'november', 'december',
    'mon', 'tue', 'tues', 'wed', 'thu', 'thur', 'thurs', 'fri', 'sat', 'sun',
    'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday',
    'sunday', 'am', 'pm',
  };

  static List<SmsToken> tokenize(String body) {
    final tokens = <SmsToken>[];
    for (final match in _chunks.allMatches(body)) {
      final text = match.group(0)!;
      if (text.trim().isEmpty) {
        tokens.add(SmsToken(text, match.start));
      } else {
        _splitChunk(text, match.start, tokens);
      }
    }
    return tokens;
  }

  /// Dates, times, amounts, references and month names: tokens that are
  /// expected to differ from one message to the next.
  static bool isVolatile(String text) =>
      _digit.hasMatch(text) || _volatileWords.contains(text.toLowerCase());

  static bool isMonthOrDayWord(String text) =>
      !_digit.hasMatch(text) && _volatileWords.contains(text.toLowerCase());

  /// Comparison key used to line messages up against each other.
  static String normalize(String text) {
    if (_digit.hasMatch(text)) return '#';
    final lower = text.toLowerCase();
    if (_volatileWords.contains(lower)) return '@';
    return lower;
  }

  static bool hasAlnum(String text) => _alnum.hasMatch(text);

  static bool isCurrency(String text) => _currency.hasMatch(text);

  /// Whether [text] begins with a letter past the Latin ones.
  static bool isNonLatin(String text) =>
      text.isNotEmpty && _isNonLatinLetter(text.codeUnitAt(0));

  static void _splitChunk(String chunk, int offset, List<SmsToken> out) {
    if (_url.hasMatch(chunk)) {
      var end = chunk.length;
      while (end > 1 && '.,;:!?)]}>"\''.contains(chunk[end - 1])) {
        end--;
      }
      out.add(SmsToken(chunk.substring(0, end), offset));
      for (var i = end; i < chunk.length; i++) {
        out.add(SmsToken(chunk[i], offset + i));
      }
      return;
    }

    var start = 0;
    var end = chunk.length;
    final leading = <SmsToken>[];
    while (start < end &&
        _leading.contains(chunk[start]) &&
        _hiddenStart.matchAsPrefix(chunk, start) == null) {
      leading.add(SmsToken(chunk[start], offset + start));
      start++;
    }
    final trailing = <SmsToken>[];
    while (end > start && _trailing.contains(chunk[end - 1])) {
      trailing.insert(0, SmsToken(chunk[end - 1], offset + end - 1));
      end--;
    }

    out.addAll(leading);
    if (start < end) {
      _splitCore(chunk.substring(start, end), offset + start, out);
    }
    out.addAll(trailing);
  }

  static void _splitCore(String core, int offset, List<SmsToken> out) {
    if (core.isEmpty) return;
    final mark = _ethiopicMark.firstMatch(core)?.start;
    if (mark != null) {
      _splitCore(core.substring(0, mark), offset, out);
      out.add(SmsToken(core[mark], offset + mark));
      _splitCore(core.substring(mark + 1), offset + mark + 1, out);
      return;
    }

    if (_sign.hasMatch(core)) {
      out.add(SmsToken(core[0], offset));
      _splitCore(core.substring(1), offset + 1, out);
      return;
    }

    final prefix = _currencyPrefix.firstMatch(core);
    if (prefix != null) {
      final currency = prefix.group(1)!;
      out.add(SmsToken(currency, offset));
      // The period and the sign between the two: `Br.500`, `ETB-500`.
      for (var i = currency.length; i < prefix.end; i++) {
        out.add(SmsToken(core[i], offset + i));
      }
      if (prefix.end < core.length) {
        _splitCore(core.substring(prefix.end), offset + prefix.end, out);
      }
      return;
    }

    final suffix = _currencySuffix.firstMatch(core);
    if (suffix != null) {
      final number = suffix.group(1)!;
      out.add(SmsToken(number, offset));
      out.add(SmsToken(suffix.group(2)!, offset + number.length));
      return;
    }

    // `Customer,you` and `12:20,Txn`: a comma beside a letter comes after a
    // word, even without a space. Between two digits it's part of a number.
    for (var i = 1; i < core.length - 1; i++) {
      if (core[i] == ',' &&
          (_letter.hasMatch(core[i - 1]) || _letter.hasMatch(core[i + 1]))) {
        _splitChunk(core.substring(0, i), offset, out);
        out.add(SmsToken(',', offset + i));
        _splitChunk(core.substring(i + 1), offset + i + 1, out);
        return;
      }
    }

    // `350.62.To download`: a period between a number and a word ends the
    // sentence, even without a space after it.
    for (var i = 1; i < core.length - 1; i++) {
      if (core[i] == '.' &&
          _isAsciiDigit(core.codeUnitAt(i - 1)) &&
          _letter.hasMatch(core[i + 1])) {
        _splitCore(core.substring(0, i), offset, out);
        out.add(SmsToken('.', offset + i));
        _splitCore(core.substring(i + 1), offset + i + 1, out);
        return;
      }
    }

    // `የ2,000.00` and `በ17/1/26`: a word in a non-Latin script glued to a
    // number is a prefix or suffix ("of", "on"), not part of the number.
    // Latin letters stay glued, so references like FT25301XK9 stay whole.
    for (var i = 1; i < core.length; i++) {
      final before = core.codeUnitAt(i - 1);
      final after = core.codeUnitAt(i);
      if ((_isNonLatinLetter(before) && _isAsciiDigit(after)) ||
          (_isAsciiDigit(before) && _isNonLatinLetter(after))) {
        _splitCore(core.substring(0, i), offset, out);
        _splitCore(core.substring(i), offset + i, out);
        return;
      }
    }

    // `KEBEDE(2519****1234)` keeps the name and the number apart.
    for (var i = 1; i < core.length; i++) {
      if ('()[]'.contains(core[i])) {
        out.add(SmsToken(core.substring(0, i), offset));
        out.add(SmsToken(core[i], offset + i));
        if (i + 1 < core.length) {
          _splitCore(core.substring(i + 1), offset + i + 1, out);
        }
        return;
      }
    }

    // `Ref:FT123`, `No:2603...` and `Amt:-500.00` keep the label and the
    // value apart.
    for (var i = 1; i < core.length - 1; i++) {
      final char = core[i];
      if ((char == ':' || char == '=') &&
          _letter.hasMatch(core[i - 1]) &&
          (_alnum.hasMatch(core[i + 1]) ||
              _sign.hasMatch(core.substring(i + 1)))) {
        out.add(SmsToken(core.substring(0, i), offset));
        out.add(SmsToken(char, offset + i));
        _splitCore(core.substring(i + 1), offset + i + 1, out);
        return;
      }
    }

    out.add(SmsToken(core, offset));
  }

  static bool _isAsciiDigit(int unit) => unit >= 0x30 && unit <= 0x39;

  /// A letter past the Latin blocks (Ethiopic, Arabic, ...).
  static bool _isNonLatinLetter(int unit) =>
      unit > 0x024F && _letterOrMark.hasMatch(String.fromCharCode(unit));

  static final RegExp _letterOrMark = RegExp(r'[\p{L}\p{M}]', unicode: true);
}

/// What says which way the money went: an English verb ("debited"), if need be
/// with a small word ("sent to", "sent by"); only a noun ("Cash Deposit"); or
/// neither, so any word can ("ገቢ ተደርጓል", "CR").
enum SmsSaidBy { verb, noun, anyWord }

/// What a message gives away by how it's put together, in any language: where
/// a sentence ends, what says which way the money went, and the names in it.
class SmsWording {
  SmsWording._();

  /// English words that decide what kind of message it is. Two messages that
  /// differ in these are never of one type, however alike the rest is.
  static const Set<String> paymentWords = <String>{
    'debited', 'debit', 'credited', 'credit', 'received', 'sent', //
    'transferred', 'withdrawn', 'withdrawal', 'deposited', 'paid', 'purchase',
    'reversed', 'reversal', 'refund', 'refunded', 'failed', 'declined', 'otp',
    'airtime', 'loan', 'repaid',
  };

  /// Banks here write "transfered" as often as "transferred".
  static bool isPaymentWord(String text) {
    final word = text.toLowerCase();
    return paymentWords.contains(word) || word == 'transfered';
  }

  /// Payment words that leave open which way the money went.
  static const Set<String> _openWords = <String>{
    'failed', 'declined', 'otp', 'airtime', 'loan', //
  };

  /// Words for a payment that aren't among [paymentWords], so messages of one
  /// type can differ in them: "Cash Deposit", "Bill Payment".
  static bool isPaymentNoun(String text) => const {
        'deposit', 'payment', 'withdraw', 'transfer', //
      }.contains(text.toLowerCase());

  /// What in the message says which way the money went. Not what comes after
  /// the sentence with the last amount: a footer has a "debit card" too.
  static SmsSaidBy saidBy(List<SmsToken> tokens) {
    var last = tokens.length - 1;
    while (last >= 0 && !isMoney(tokens, last)) {
      last--;
    }
    final end = last < 0 ? tokens.length : sentenceEnd(tokens, last);
    var hasNoun = false;
    for (final SmsToken(:text) in tokens.take(end)) {
      if (isPaymentWord(text) && !_openWords.contains(text.toLowerCase())) {
        return SmsSaidBy.verb;
      }
      hasNoun = hasNoun || isPaymentNoun(text);
    }
    return hasNoun ? SmsSaidBy.noun : SmsSaidBy.anyWord;
  }

  static final RegExp _cents = RegExp(r'^\d[\d,]*\.\d\d$');

  /// Whether the token at [index] is part of an amount: a number with cents or
  /// beside a currency, or that currency.
  static bool isMoney(List<SmsToken> tokens, int index) {
    final text = tokens[index].text;
    if (SmsTokenizer.isCurrency(text) || _cents.hasMatch(text)) return true;
    return tokens[index].hasDigit &&
        [previousToken(tokens, index), nextToken(tokens, index)]
            .any((i) => i != null && SmsTokenizer.isCurrency(tokens[i].text));
  }

  static const Set<String> _prepositions = <String>{
    'to', 'from', 'by', 'into', 'in', 'at', 'for', 'via', 'with', 'through', //
    'of',
  };
  static const Set<String> _articles = <String>{'a', 'an', 'the'};
  static const Set<String> _otherSmallWords = <String>{
    'out', 'within', 'between', 'on', 'and', 'or', 'you', 'your', 'has', //
    'have', 'had', 'been', 'be', 'is', 'are', 'was', 'were', 'made', 'this',
    'that', 'it', 'we', 'our', 'including',
  };

  static bool isSmallWord(String text) {
    final word = text.toLowerCase();
    return _prepositions.contains(word) ||
        _articles.contains(word) ||
        _otherSmallWords.contains(word);
  }

  /// Small words that tell who paid whom, and which way.
  static const Set<String> _whoPaid = <String>{
    'to', 'from', 'by', 'into', 'within', 'between', //
  };
  static const Set<String> _inOrOut = <String>{'in', 'out'};

  static bool isWay(String text) =>
      _whoPaid.contains(text.toLowerCase()) ||
      _inOrOut.contains(text.toLowerCase());

  /// Whether the small word [text] says which way the money went, when other
  /// messages have [others] in its place: "to" where they have "from" or "by".
  /// Words like "you" and "has" always do.
  static bool tellsWay(String text, Set<String> others) {
    final word = text.toLowerCase();
    if (const {'you', 'your', 'has', 'have', 'been'}.contains(word)) {
      return true;
    }
    return [_whoPaid, _inOrOut].any((ways) =>
        ways.contains(word) &&
        others.any((other) => other != word && ways.contains(other)));
  }

  /// Whether the mark at [index] is a sign before a number or its currency.
  static bool isSign(List<SmsToken> tokens, int index) {
    if (!'+-−–'.contains(tokens[index].text)) return false;
    if (index + 1 >= tokens.length) return false;
    final next = tokens[index + 1];
    return next.hasDigit || SmsTokenizer.isCurrency(next.text);
  }

  /// What the words around [index] come after: "at" for both words of "at Bole
  /// Branch" and of "at the market", "your" for "your Cash Deposit", or a
  /// mark. Null after a number and at the start of the message.
  static String? _introducer(List<SmsToken> tokens, int index) {
    String? article;
    for (var i = previousToken(tokens, index);
        i != null;
        i = previousToken(tokens, i)) {
      final word = tokens[i].text.toLowerCase();
      final isMark = !SmsTokenizer.hasAlnum(word);
      if (word == '.' && _goesOnAfterPeriod(tokens, i)) continue;
      if (isMark || _prepositions.contains(word)) return word;
      if (article != null) return article;
      if (_articles.contains(word)) {
        article = word;
      } else if (isSmallWord(word)) {
        return word;
      } else if (tokens[i].hasDigit) {
        return null;
      }
    }
    return article;
  }

  /// Whether the word at [index] can only be a person, a place or a reason,
  /// going by how it stands: never what tells money in from money out. The
  /// less the message says about that, the less is certain ([saidBy]).
  static bool standsAsName(List<SmsToken> tokens, int index) {
    final word = tokens[index].text;
    if (!_latinWord.hasMatch(word) ||
        isSmallWord(word) ||
        isPaymentWord(word)) {
      return false;
    }
    final introducer = _introducer(tokens, index);
    final isAfterPreposition = _prepositions.contains(introducer);
    final isAfterMark =
        introducer != null && !SmsTokenizer.hasAlnum(introducer);
    final hasCapital = _capital.hasMatch(word);
    switch (saidBy(tokens)) {
      // "for rent", "Reason: rent", "(rent)", "HANA has sent": all but "your
      // Cash Deposit".
      case SmsSaidBy.verb:
        return isAfterPreposition ||
            !isPaymentNoun(word) &&
                (isAfterMark || hasCapital && !isSmallWord(introducer ?? ''));
      // A word with a capital after a mark can be "Incoming" or "CR".
      case SmsSaidBy.noun:
        return isAfterPreposition || isAfterMark && !hasCapital;
      // "for rent", "to Hana", "at Bole Branch", but not "by Cash".
      case SmsSaidBy.anyWord:
        return const {'to', 'from', 'at'}.contains(introducer) ||
            (hasCapital
                ? introducer == 'in'
                : const {'for', 'by', 'via', 'with', 'through'}
                    .contains(introducer));
    }
  }

  static final RegExp _latinWord = RegExp('^[A-Za-z]');

  static const String _sentenceMarks = '።፤፧፨;!?';
  static final RegExp _startsSmall = RegExp('^[a-z]');
  static final RegExp _initial = RegExp(r'^\p{L}$', unicode: true);

  /// Where the sentence that goes on after the token [from] ends: the index
  /// of the mark or the line break that ends it, or the number of tokens when
  /// nothing does.
  static int sentenceEnd(List<SmsToken> tokens, int from) {
    for (var i = from + 1; i < tokens.length; i++) {
      final text = tokens[i].text;
      if (tokens[i].isSpace) {
        if (text.contains('\n') && !_goesOnAfterBreak(tokens, i)) return i;
      } else if (text == '.') {
        if (!_goesOnAfterPeriod(tokens, i)) return i;
      } else if (_sentenceMarks.contains(text) || _isTypedFullStop(tokens, i)) {
        return i;
      }
    }
    return tokens.length;
  }

  /// "፡፡" and "::", the Ethiopic full stop typed as two colons.
  static bool _isTypedFullStop(List<SmsToken> tokens, int index) {
    final text = tokens[index].text;
    return (text == '፡' || text == ':') &&
        index + 1 < tokens.length &&
        tokens[index + 1].text == text;
  }

  static const String _partMarks = ',፣.$_sentenceMarks';

  /// Whether [token] can end a sentence or a part of one: any period, comma
  /// or line break.
  static bool endsPart(SmsToken token) => token.isSpace
      ? token.text.contains('\n')
      : _partMarks.contains(token.text);

  /// Whether the word at [index] is the last one before such a mark.
  static bool endsItsPart(List<SmsToken> tokens, int index) {
    for (var i = index + 1; i < tokens.length; i++) {
      if (endsPart(tokens[i]) || _isTypedFullStop(tokens, i)) return true;
      if (!tokens[i].isSpace) return false;
    }
    return true;
  }

  /// The first token of the sentence [index] is in.
  static int sentenceStart(List<SmsToken> tokens, int index) {
    var start = 0;
    while (true) {
      final end = sentenceEnd(tokens, start - 1);
      if (end >= index) return start;
      start = end + 1;
    }
  }

  /// Long messages are cut into lines in the middle of a sentence too: the
  /// next line begins with a small letter, a number or a currency.
  static bool _goesOnAfterBreak(List<SmsToken> tokens, int index) {
    if (index + 1 >= tokens.length) return false;
    final next = tokens[index + 1];
    return next.hasDigit ||
        SmsTokenizer.isCurrency(next.text) ||
        _startsSmall.hasMatch(next.text);
  }

  /// A period inside a number or a link isn't a token of its own. One that is
  /// can still belong to a word: "Br. 500", "A/c No. 1000", "Bal. is", or a
  /// name like "ABEBE K. BEKELE".
  static bool _goesOnAfterPeriod(List<SmsToken> tokens, int index) {
    if (index == 0 || index + 1 >= tokens.length) return false;
    final before = tokens[index - 1];
    if (before.isSpace || before.hasDigit) return false;
    var next = index + 1;
    final glued = !tokens[next].isSpace;
    if (!glued) {
      if (tokens[next].text.contains('\n')) return false;
      next++;
      if (next >= tokens.length) return false;
    }
    if (SmsTokenizer.isCurrency(before.text) && tokens[next].hasDigit) {
      // "ETB. 500", but not "of 500 Birr. 3 days".
      return glued || !_numberBefore(tokens, index - 1);
    }
    return !glued &&
        (_initial.hasMatch(before.text) ||
            tokens[next].hasDigit ||
            before.text.length <= _longestShortForm &&
                _startsSmall.hasMatch(tokens[next].text));
  }

  static const int _longestShortForm = 5;

  static bool _numberBefore(List<SmsToken> tokens, int index) {
    var i = index - 1;
    if (i >= 0 && tokens[i].isSpace) i--;
    return i >= 0 && tokens[i].hasDigit;
  }

  static final RegExp _capital = RegExp('^[A-Z]');
  static final RegExp _anySmall = RegExp('[a-z]');

  /// Whether the word at [index] begins with a capital in a message that has
  /// small letters too: a name, or the first word of a sentence.
  static bool isCapitalized(List<SmsToken> tokens, int index) =>
      _capital.hasMatch(tokens[index].text) &&
      tokens.any((token) => _anySmall.hasMatch(token.text));

  static const Set<String> _greetings = <String>{'dear', 'hi', 'hello', 'ውድ'};

  /// "Dear Customer" is the same for everyone: there's no name in it.
  static const Set<String> _anyone = <String>{
    'customer', 'customers', 'valued', 'user', 'client', 'member', 'sir', //
    'madam',
  };
  static const int _longestName = 4;

  /// The name the message greets, "Abebe" in "Dear Abebe," and in "Dear Abebe
  /// your account", or null when it greets nobody by name.
  ///
  /// Only what can't be anything but a name: the word after "Dear", and more
  /// words only when they are capitalized, a comma or a line break ends them,
  /// and a verb says which way the money went. "Dear Abebe Cash In: ETB 500"
  /// says that right after the name.
  static SmsTokenRange? greetedName(List<SmsToken> tokens) {
    for (var i = 0; i < tokens.length; i++) {
      if (isGreeting(tokens, i)) return _nameFrom(tokens, i + 1);
    }
    return null;
  }

  /// Whether another customer's name in the place of [name], from
  /// [greetedName], can have several words.
  static bool greetsByFullName(List<SmsToken> tokens, SmsTokenRange name) {
    if (saidBy(tokens) != SmsSaidBy.verb) return false;
    final next = nextToken(tokens, name.end);
    return next != null &&
        (const {',', '፣'}.contains(tokens[next].text) ||
            tokens[name.end + 1].text.contains('\n'));
  }

  /// Whether [index] is the word after "Dear", a name or "Customer".
  static bool isGreeted(List<SmsToken> tokens, int index) {
    final before = previousToken(tokens, index);
    return before != null && isGreeting(tokens, before);
  }

  /// "Dear" where it begins the message or a sentence of it.
  static bool isGreeting(List<SmsToken> tokens, int index) {
    if (!_greetings.contains(tokens[index].text.toLowerCase())) return false;
    final before = previousToken(tokens, index);
    return before == null || !SmsTokenizer.hasAlnum(tokens[before].text);
  }

  static SmsTokenRange? _nameFrom(List<SmsToken> tokens, int from) {
    final words = <int>[];
    for (var i = nextToken(tokens, from - 1);
        i != null && words.length < _longestName;
        i = nextToken(tokens, i)) {
      final token = tokens[i];
      if (token.text == '.' && words.isNotEmpty) continue;
      final canBeName = words.isEmpty
          ? SmsTokenizer.hasAlnum(token.text) &&
              !_anyone.contains(token.text.toLowerCase())
          : _capital.hasMatch(token.text) && !isPaymentWord(token.text);
      if (!canBeName || token.hasDigit) break;
      words.add(i);
      if (i + 1 < tokens.length && tokens[i + 1].text.contains('\n')) break;
    }
    if (words.isEmpty) return null;
    final whole = SmsTokenRange(words.first, words.last);
    return greetsByFullName(tokens, whole)
        ? whole
        : SmsTokenRange(words.first, words.first);
  }

  /// The word or mark right before [index], past the spaces.
  static int? previousToken(List<SmsToken> tokens, int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (!tokens[i].isSpace) return i;
    }
    return null;
  }

  /// The word or mark right after [index], past the spaces.
  static int? nextToken(List<SmsToken> tokens, int index) {
    for (var i = index + 1; i < tokens.length; i++) {
      if (!tokens[i].isSpace) return i;
    }
    return null;
  }
}

/// Finds the words of an example that change between messages of its kind.
class SmsTemplateAligner {
  SmsTemplateAligner._();

  /// Indices of [tokens] that a pattern needn't ask for: anything with digits
  /// or a month or weekday name, and the words that differ in more than a
  /// quarter of [siblings] (other messages of the same kind) and can't tell
  /// money in from money out.
  ///
  /// A word that may do that has to stay, or the pattern reads money out as
  /// money in. What it then refuses shows up as not read, and gets a pattern
  /// of its own.
  ///
  /// When the user didn't point at the name ([nameIsTapped] is false), words
  /// that change together can be a name, in a script without capitals too.
  static Set<int> variableTokenIndices(
    List<SmsToken> tokens,
    Iterable<String> siblings, {
    int maxSamples = 40,
    double minShare = 0.75,
    bool nameIsTapped = true,
  }) =>
      _Comparison(tokens, siblings, maxSamples: maxSamples, minShare: minShare)
          .freeTokens(nameIsTapped: nameIsTapped);

  /// [variableTokenIndices] with the words that may tell money in from money
  /// out: every word that changes, so every word that can be part of a name.
  static Set<int> changingTokenIndices(
    List<SmsToken> tokens,
    Iterable<String> siblings, {
    int maxSamples = 40,
    double minShare = 0.75,
  }) {
    final comparison = _Comparison(
      tokens,
      siblings,
      maxSamples: maxSamples,
      minShare: minShare,
    );
    return {
      for (var k = 0; k < comparison.words.length; k++)
        if (comparison.changes(k)) comparison.words[k],
    };
  }

  /// The words that change and end a part of the message without being the end
  /// of a name: the verb, "ተቀብለዋል" in "ከሰላም ካፌ ተቀብለዋል". It comes back in other
  /// messages after other names, where the last word of a name doesn't.
  static Set<int> verbIndices(
      List<SmsToken> tokens, Iterable<String> siblings) {
    final comparison = _Comparison(tokens, siblings);
    return {
      for (var k = 0; k < comparison.words.length; k++)
        if (comparison.isVerb(k)) comparison.words[k],
    };
  }

  /// Indices of [a] that are part of a longest common subsequence with [b].
  static List<int> lcsMatchedIndices(List<String> a, List<String> b) =>
      [for (final (i, _) in matchedPairs(a, b)) i];

  /// The words a longest common subsequence of [a] and [b] pairs up, as an
  /// index in each.
  static List<(int, int)> matchedPairs(List<String> a, List<String> b) {
    final n = math.min(a.length, 240);
    final m = math.min(b.length, 240);
    if (n == 0 || m == 0) return const <(int, int)>[];

    final dp = List<List<int>>.generate(
      n + 1,
      (_) => List<int>.filled(m + 1, 0),
      growable: false,
    );
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        dp[i][j] = a[i] == b[j]
            ? dp[i + 1][j + 1] + 1
            : math.max(dp[i + 1][j], dp[i][j + 1]);
      }
    }

    final matched = <(int, int)>[];
    var i = 0;
    var j = 0;
    while (i < n && j < m) {
      if (a[i] == b[j]) {
        matched.add((i, j));
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        i++;
      } else {
        j++;
      }
    }
    return matched;
  }
}

/// The words of a message lined up against other messages of its kind.
class _Comparison {
  _Comparison(
    this.tokens,
    Iterable<String> siblings, {
    int maxSamples = 40,
    this.minShare = 0.75,
  }) {
    final keys = <String>[
      for (final index in words) SmsTokenizer.normalize(tokens[index].text),
    ];
    // The same message twice (some banks send it twice) says nothing new.
    final pool = <String>{for (final body in siblings) body.trim()}
        .toList(growable: false);
    // Spread over the whole kind, not just the newest messages, so wording
    // the bank used a while ago counts too.
    final picked = pool.length <= maxSamples
        ? pool
        : [
            for (var k = 0; k < maxSamples; k++)
              pool[k * pool.length ~/ maxSamples],
          ];
    _others = [for (final sibling in picked) _LinedUp(keys, sibling)];
  }

  final List<SmsToken> tokens;

  /// The share of the messages a word has to be in to count as staying the
  /// same.
  final double minShare;

  /// The tokens that aren't spaces.
  late final List<int> words = [
    for (var i = 0; i < tokens.length; i++)
      if (!tokens[i].isSpace) i,
  ];
  late final List<_LinedUp> _others;
  late final SmsSaidBy _saidBy = SmsWording.saidBy(tokens);
  late final SmsTokenRange? _greeted = SmsWording.greetedName(tokens);

  String _text(int k) => tokens[words[k]].text;

  /// Whether word [k] is different in more than a few of [others].
  bool _changesIn(List<_LinedUp> others, int k) =>
      SmsTokenizer.isVolatile(_text(k)) ||
      others.where((other) => other.has(k)).length < others.length * minShare;

  bool changes(int k) => _changesIn(_others, k);

  Set<int> freeTokens({required bool nameIsTapped}) => {
        for (var k = 0; k < words.length; k++)
          if (changes(k) && _isFree(k, nameIsTapped: nameIsTapped)) words[k],
      };

  /// Whether word [k], which changes, can't tell money in from money out.
  bool _isFree(int k, {required bool nameIsTapped}) {
    final index = words[k];
    final text = _text(k);
    if (SmsTokenizer.isVolatile(text) ||
        SmsWording.isGreeted(tokens, index) ||
        (_greeted?.contains(index) ?? false)) {
      return true;
    }
    if (!SmsTokenizer.hasAlnum(text)) return !SmsWording.isSign(tokens, index);
    final fromLeft = _inPlaceOf(k, (other) => other.fromLeft(k));
    final fromRight = _inPlaceOf(k, (other) => other.fromRight(k));
    if (_saidBy != SmsSaidBy.anyWord && SmsWording.isSmallWord(text)) {
      return !SmsWording.tellsWay(text, {...fromLeft, ...fromRight});
    }
    return SmsWording.standsAsName(tokens, index) ||
        fromLeft.length >= _many && fromRight.length >= _many ||
        !nameIsTapped && _canBeUntappedName(k);
  }

  /// With this many different words in its place, a word is part of a name or
  /// a place: there aren't that many ways to say what happened.
  static const int _many = 5;

  /// The words the messages without word [k] have in its place.
  Set<String> _inPlaceOf(int k, int? Function(_LinedUp other) find) => {
        for (final other in _others)
          if (!other.has(k))
            if (find(other) case final at? when _isPlain(other.words[at]))
              other.words[at].toLowerCase(),
      };

  /// Not a number, a date or a mark: those say nothing about the wording.
  static bool _isPlain(String text) =>
      SmsTokenizer.hasAlnum(text) && !SmsTokenizer.isVolatile(text);

  /// Whether word [k] of a script without capitals can be part of a name that
  /// nobody tapped: one of several words that change together before the verb.
  bool _canBeUntappedName(int k) {
    if (_latin.hasMatch(_text(k)) &&
        !(SmsWording.isCapitalized(tokens, words[k]) && _isOtherLanguage)) {
      return false;
    }
    var verb = k;
    while (!SmsWording.endsItsPart(tokens, words[verb])) {
      verb++;
    }
    if (verb == k) return false;
    // One word that changes on its own is "ገቢ" or "ወጪ", not a name.
    bool isPart(List<_LinedUp> others, int j) =>
        j >= 0 &&
        j < words.length &&
        _isPlain(_text(j)) &&
        _changesIn(others, j);
    if (!isPart(_others, k - 1) && !isPart(_others, k + 1)) return false;
    // Messages with another verb aren't read anyway: that word stays.
    final sameVerb = [
      for (final other in _others)
        if (other.has(verb)) other,
    ];
    if (sameVerb.length < _sure && sameVerb.length == _others.length) {
      // Too few to tell. But when they all have the same small word glued to
      // the name, "ለአበበ ከበደ" and "ለሰላም ካፌ", that says which way already.
      var first = k;
      while (isPart(_others, first - 1)) {
        first--;
      }
      return hasGluedPrefix(words[first]) && _beginAlike(first);
    }
    final alike = sameVerb.isEmpty ? _others : sameVerb;
    if (!isPart(alike, k)) return false;
    final hasBefore = isPart(alike, k - 1);
    final hasAfter = isPart(alike, k + 1);
    if (!hasBefore && !hasAfter) return false;
    // At either end of the name it can say what happened too.
    return hasBefore && hasAfter ||
        !_comesBack(alike, k, step: hasBefore ? -1 : 1);
  }

  /// Whether word [k], or one that [others] have in its place, comes back with
  /// another word before it ([step] is -1) or after it (1). "ገቢ" does, after
  /// any name. A word of a name doesn't: "ከበደ" always comes after "አበበ".
  bool _comesBack(List<_LinedUp> others, int k, {required int step}) {
    if (k + step < 0 || k + step >= words.length) return false;
    final beside = <String, String>{_text(k): _text(k + step)};
    for (final other in others) {
      final at = step < 0 ? other.fromRight(k) : other.fromLeft(k);
      if (at == null || at + step < 0 || at + step >= other.words.length) {
        continue;
      }
      final next = other.words[at + step];
      if (beside.putIfAbsent(other.words[at], () => next) != next) return true;
    }
    return false;
  }

  /// Whether word [k] changes and ends its part of the message as a verb does.
  bool isVerb(int k) =>
      _isPlain(_text(k)) &&
      changes(k) &&
      SmsWording.endsItsPart(tokens, words[k]) &&
      !SmsWording.standsAsName(tokens, words[k]) &&
      _inPlaceOf(k, (other) => other.fromRight(k)).length < _many &&
      _comesBack(_others, k, step: -1);

  /// Whether the first letter of the word at [index] is a small word of its
  /// own, "ከአበበ" (from Abebe) and "ለአበበ" (to Abebe): then the words in its
  /// place begin with one of very few letters, and names don't.
  bool hasGluedPrefix(int index) {
    final k = words.indexOf(index);
    if (k < 0 || !SmsTokenizer.isNonLatin(_text(k))) return false;
    final inPlace = {
      _text(k),
      for (final other in _others)
        if (other.fromLeft(k) case final at? when _isPlain(other.words[at]))
          other.words[at],
    };
    final letters = {for (final word in inPlace) word[0]}.length;
    if (letters > 3) return false;
    // Right after an amount or a date there has to be a small word.
    if (_isNumber(k - 1)) return true;
    if (inPlace.length > _sure) return letters * 2 <= inPlace.length;
    // Too few to tell: better to think so. Not when the small word is one of
    // its own ("500 ብር ካብ አበበ"), or a mark comes before the name ("ላኪ፦ አበበ").
    return k > 0 && SmsTokenizer.hasAlnum(_text(k - 1)) && !_isNumber(k - 2);
  }

  /// Whether the others have other words in the place of [k], all with the same
  /// first letter.
  bool _beginAlike(int k) {
    final inPlace = [
      for (final other in _others)
        if (other.fromLeft(k) case final at?) other.words[at],
    ];
    return inPlace.length == _others.length &&
        inPlace.every((word) => word[0] == _text(k)[0]) &&
        inPlace.any((word) => word != _text(k));
  }

  bool _isNumber(int k) =>
      k >= 0 &&
      (tokens[words[k]].hasDigit || SmsTokenizer.isCurrency(_text(k)));

  /// It takes this many to tell the words of a name from the rest.
  static const int _sure = 3;

  static final RegExp _latin = RegExp('^[A-Za-z]');

  /// Sentences in Latin letters without one small English word: Afaan Oromo,
  /// Somali. There a capital means a name; in English "Cash Deposit" has them.
  late final bool _isOtherLanguage = () {
    final small = [
      for (final index in words)
        if (_smallLetter.hasMatch(tokens[index].text)) tokens[index].text,
    ];
    return small.length >= 3 && !small.any(SmsWording.isSmallWord);
  }();
  static final RegExp _smallLetter = RegExp('^[a-z]');
}

/// Another message of the kind, next to the taught one.
class _LinedUp {
  _LinedUp(List<String> keys, String body)
      : words = [
          for (final token in SmsTokenizer.tokenize(body))
            if (!token.isSpace) token.text,
        ] {
    var fromKey = 0;
    var from = 0;
    for (final (key, at) in [
      ...SmsTemplateAligner.matchedPairs(
        keys,
        [for (final text in words) SmsTokenizer.normalize(text)],
      ),
      (keys.length, words.length),
    ]) {
      // What the two have between the last word they share and this one.
      for (var k = fromKey; k < key; k++) {
        _stretches[k] =
            (start: from, end: at, left: k - fromKey, right: key - k);
      }
      if (key < keys.length) _shared[key] = at;
      fromKey = key + 1;
      from = at + 1;
    }
  }

  final List<String> words;

  /// Where each word of the taught message that this one has too stands.
  final Map<int, int> _shared = {};

  /// For each word it doesn't have, what it has there instead, and how far
  /// from either end of that the word stands.
  final Map<int, ({int start, int end, int left, int right})> _stretches = {};

  bool has(int k) => _shared.containsKey(k);

  /// The word in the place of [k], counted from the left end of the stretch
  /// that differs. Names are of any length, so what comes after one can only
  /// be found from the right.
  int? fromLeft(int k) {
    final there = _stretches[k];
    if (there == null) return _shared[k];
    if (there.start >= there.end) return null;
    return math.min(there.start + there.left, there.end - 1);
  }

  int? fromRight(int k) {
    final there = _stretches[k];
    if (there == null) return _shared[k];
    if (there.start >= there.end) return null;
    return math.max(there.end - there.right, there.start);
  }
}

class SmsTemplateException implements Exception {
  const SmsTemplateException(this.message, {this.field});

  final String message;

  /// The part that couldn't be followed, when it's known which one it is.
  final SmsTemplateField? field;

  @override
  String toString() => message;
}

class SmsTemplateBuildResult {
  const SmsTemplateBuildResult({
    required this.regex,
    required this.skeleton,
    required this.values,
  });

  /// Pattern for [PatternParser] (case-insensitive, multi-line, dot-all).
  final String regex;

  /// The message with labeled values as placeholders and changing words as
  /// `…`, e.g. `Dear …, ETB {amount} was debited to {name}`. Words that never
  /// change stay as they are.
  final String skeleton;

  /// What the pattern captured from the example, per field.
  final Map<SmsTemplateField, String> values;
}

/// Turns a labeled example into a regex.
///
/// Besides the labels, some words of the example always have to be there,
/// whatever changes in the other messages: the word right before each part
/// ("from" or "to" before the name, "ETB" before a number), "credited" and the
/// like, and, where no English word says what happened, every word that may
/// say it. They tell money in from money out, so a pattern never reads both.
/// The messages it refuses show up as not read, which people can see and
/// teach; a payment in the wrong direction they would have to find.
class SmsTemplateBuilder {
  SmsTemplateBuilder._();

  static const int _maxSkeletonLength = 110;

  /// How many words of the sentence after the last label are part of the
  /// pattern. Footers often have no full stop at all.
  static const int _maxWordsAfterLast = 12;

  /// Flags [PatternParser] compiles patterns with.
  static RegExp compile(String regex) => RegExp(
        regex,
        caseSensitive: false,
        multiLine: true,
        dotAll: true,
      );

  /// Builds the regex for [tokens] (from [SmsTokenizer.tokenize] on the
  /// trimmed example) with [fields] labeled. [others] are the other messages of
  /// its kind: they show which words change. A caller that knows those already
  /// can give their indices as [variableTokens] instead.
  ///
  /// Throws a [SmsTemplateException] when the labels can't make a pattern that
  /// reads the example back.
  static SmsTemplateBuildResult build({
    required List<SmsToken> tokens,
    required Map<SmsTemplateField, SmsTokenRange> fields,
    required bool isCredit,
    Iterable<String> others = const <String>[],
    Set<int>? variableTokens,
  }) {
    SmsTemplateBuildResult attempt({required bool greetsAnyone}) => _build(
          tokens: tokens,
          fields: fields,
          isCredit: isCredit,
          others: others,
          variableTokens: variableTokens,
          greetsAnyone: greetsAnyone,
        );
    try {
      return attempt(greetsAnyone: true);
    } on SmsTemplateException {
      // Banks write "Dear" in every way there is. One that can't be made to
      // fit another customer is kept as it stands: it's still this user's.
      if (SmsWording.greetedName(tokens) != null) {
        try {
          return attempt(greetsAnyone: false);
        } on SmsTemplateException {
          // It wasn't the greeting.
        }
      }
      rethrow;
    }
  }

  static SmsTemplateBuildResult _build({
    required List<SmsToken> tokens,
    required Map<SmsTemplateField, SmsTokenRange> fields,
    required bool isCredit,
    required Iterable<String> others,
    required Set<int>? variableTokens,
    required bool greetsAnyone,
  }) {
    if (!fields.containsKey(SmsTemplateField.amount)) {
      throw const SmsTemplateException(
        'Tap the amount first.',
        field: SmsTemplateField.amount,
      );
    }

    final labelOf = <int, SmsTemplateField>{};
    final trimmedFields = <SmsTemplateField, SmsTokenRange>{};
    for (final entry in fields.entries) {
      final range = _trimToWords(tokens, entry.value);
      if (range == null) {
        throw SmsTemplateException(
          'Pick at least one word.',
          field: entry.key,
        );
      }
      trimmedFields[entry.key] = range;
      for (var i = range.start; i <= range.end; i++) {
        final existing = labelOf[i];
        if (existing != null && existing != entry.key) {
          throw SmsTemplateException(
            'Two fields overlap. Pick different words for each.',
            field: entry.key,
          );
        }
        labelOf[i] = entry.key;
      }
    }
    for (final field in trimmedFields.keys) {
      if (!field.isNumeric) continue;
      final range = trimmedFields[field]!;
      if (range.start != range.end || !tokens[range.start].hasDigit) {
        throw SmsTemplateException(
          'Amounts have to be a single number.',
          field: field,
        );
      }
    }

    // The name in the greeting is the user's own: a customer with another
    // name gets the same message.
    final greeting = greetsAnyone ? SmsWording.greetedName(tokens) : null;
    final greeted = greeting != null && labelOf.keys.any(greeting.contains)
        ? null
        : greeting;
    final fixed = _wordsToKeep(tokens, trimmedFields, labelOf, greeted);

    final comparison = _Comparison(tokens, others);
    final variable = variableTokens ??
        comparison.freeTokens(
          nameIsTapped: fields.containsKey(SmsTemplateField.counterparty),
        );
    // "from" and "to" can be the first letter of the name.
    String firstLetter(int i) =>
        comparison.hasGluedPrefix(i) ? '(?=${tokens[i].text[0]})' : '';

    final lastField = trimmedFields.entries
        .reduce((a, b) => a.value.end >= b.value.end ? a : b);

    // Nothing is read after the last field, so a name or a place from there on
    // can be any, also when no other message shows that it changes.
    var readUpTo = tokens.length;
    bool isWildcard(int i) =>
        !tokens[i].isSpace &&
        !labelOf.containsKey(i) &&
        !fixed.contains(i) &&
        ((greeted?.contains(i) ?? false) ||
            variable.contains(i) ||
            SmsTokenizer.isVolatile(tokens[i].text) ||
            i > readUpTo && SmsWording.standsAsName(tokens, i));

    // End at the last labeled field, plus the next fixed word when the field
    // needs something to stop at (names, multi-word references).
    var end = lastField.value.end;
    var anchorAtLineEnd = false;
    if (_needsRightAnchor(lastField.key, lastField.value)) {
      int? anchor;
      var lastWord = end;
      for (var i = end + 1; i < tokens.length; i++) {
        if (tokens[i].isSpace) continue;
        if (!isWildcard(i) && SmsTokenizer.hasAlnum(tokens[i].text)) {
          anchor = i;
          break;
        }
        lastWord = i;
      }
      if (anchor == null) {
        // Nothing fixed after the field: run to the end of the line, past any
        // trailing dates, so the field doesn't swallow them.
        end = lastWord;
        anchorAtLineEnd = true;
      } else {
        end = anchor;
      }
    }
    readUpTo = end;
    var ending = r'\s*$';
    if (!anchorAtLineEnd) {
      end = math.max(
        end,
        _restOfSentence(tokens, lastField.value.end, isWildcard),
      );
      // When nothing so far says what happened, the next sentence has to.
      while (!_saysWhatHappened(tokens, labelOf, end)) {
        final stop = SmsWording.sentenceEnd(tokens, end - 1);
        if (stop == tokens.length) break;
        final next = _restOfSentence(tokens, stop, isWildcard);
        if (next == end) break;
        end = next;
      }
      ending = _afterLast(tokens, lastField.value.end, end);
    }

    bool isNumericField(int i) => labelOf[i]?.isNumeric ?? false;
    bool isLoose(int i) => labelOf.containsKey(i) || isWildcard(i);

    SmsTemplateBuildResult assemble({required bool strict}) {
      // Start at the first word that's labeled or stays the same, so the
      // pattern doesn't begin with a wildcard.
      var first = -1;
      for (var i = 0; i < tokens.length; i++) {
        if (!tokens[i].isSpace && !isWildcard(i)) {
          first = i;
          break;
        }
      }

      final regex = StringBuffer();
      final skeleton = StringBuffer();
      final groupFields = <String, SmsTemplateField>{};

      var i = first;
      var previousWord = -1;
      while (i <= end) {
        final token = tokens[i];
        if (token.isSpace) {
          final before = previousWord;
          final after = SmsWording.nextToken(tokens, i);
          final loose = (before >= 0 && isNumericField(before)) ||
              (after != null && isNumericField(after));
          // A line break ends a name too, when no word after it does.
          final endsName = labelOf[before] == SmsTemplateField.counterparty &&
              token.text.contains('\n') &&
              after != null &&
              isWildcard(after);
          regex.write(
            endsName ? r'[^\S\r\n]*[\r\n]\s*' : (loose ? r'\s*' : r'\s+'),
          );
          skeleton.write(' ');
          i++;
          continue;
        }

        // Values glued to a word (`ETB1,250.00`, `KEBEDE(2519...`) may have a
        // space in other messages.
        final glued = previousWord >= 0 && previousWord == i - 1;
        if (glued && (isLoose(previousWord) || isLoose(i))) {
          regex.write(r'\s*');
        }

        final field = labelOf[i];
        if (field != null) {
          final range = trimmedFields[field]!;
          final group = field.groupName(isCredit: isCredit);
          groupFields[group] = field;
          final after = field == SmsTemplateField.counterparty &&
                  !_markAfterWord.hasMatch(rangeText(tokens, range))
              ? _changingWordsAfter(tokens, range.end, end, isWildcard)
              : const <int>[];
          if (after.isNotEmpty) {
            final (name, rest) = _nameAndRest(tokens, range, after);
            regex.write('(?<$group>${firstLetter(range.start)}$name)$rest');
            skeleton.write('${field.placeholder} …');
            previousWord = after.last;
            i = after.last + 1;
            continue;
          }
          regex.write('(?<$group>${firstLetter(range.start)}'
              '${_fieldPattern(field, tokens, range)})');
          skeleton.write(field.placeholder);
          previousWord = range.end;
          i = range.end + 1;
          continue;
        }

        if (greeted != null && i == greeted.start) {
          regex.write(_greetedPattern(tokens, greeted));
          skeleton.write('…');
          previousWord = greeted.end;
          i = greeted.end + 1;
          continue;
        }

        if (isWildcard(i)) {
          final run = <int>[i];
          var j = i;
          while (true) {
            final k = SmsWording.nextToken(tokens, j);
            if (k == null || k > end || !isWildcard(k)) break;
            if (firstLetter(k).isNotEmpty) break;
            run.add(k);
            j = k;
          }
          // Next to a name a loose match could take part of it: there each
          // changing word is one word.
          final afterName = previousWord >= 0 &&
              labelOf[previousWord] == SmsTemplateField.counterparty;
          final wildcard =
              _wildcardFor(tokens, run, strict: strict || afterName);
          skeleton.write('…');
          previousWord = j;
          i = j + 1;
          // Words that change, other than dates and numbers, are often left
          // out of some messages ("from Head Office" on some transfers
          // only), so the run and the space after it are optional.
          if (wildcard == _looseWords && i <= end && tokens[i].isSpace) {
            final after = SmsWording.nextToken(tokens, i);
            final space =
                after != null && isNumericField(after) ? r'\s*' : r'\s+';
            regex.write('(?:${firstLetter(run.first)}$_looseWords$space)?');
            skeleton.write(' ');
            i++;
            continue;
          }
          regex.write('${firstLetter(run.first)}$wildcard');
          continue;
        }

        regex.write(RegExp.escape(token.text));
        skeleton.write(token.text);
        previousWord = i;
        i++;
      }
      regex.write(ending);

      final pattern = regex.toString();
      final values = _verify(pattern, tokens, trimmedFields, groupFields);
      return SmsTemplateBuildResult(
        regex: pattern,
        skeleton: _shorten(skeleton.toString()),
        values: values,
      );
    }

    try {
      return assemble(strict: false);
    } on SmsTemplateException {
      // Words that change can take a part along that comes after them: match
      // each of them as one word and try again.
      try {
        return assemble(strict: true);
      } on SmsTemplateException {
        // The first try's message: it's about the user's picks.
      }
      rethrow;
    }
  }

  /// Text of [range] as it appears in the message.
  static String rangeText(List<SmsToken> tokens, SmsTokenRange range) {
    final buffer = StringBuffer();
    for (var i = range.start; i <= range.end; i++) {
      buffer.write(tokens[i].text);
    }
    return buffer.toString().trim();
  }

  /// The words that have to be the same in every message the pattern reads,
  /// also when they change between messages of the kind.
  static Set<int> _wordsToKeep(
    List<SmsToken> tokens,
    Map<SmsTemplateField, SmsTokenRange> fields,
    Map<int, SmsTemplateField> labelOf,
    SmsTokenRange? greeted,
  ) {
    final keep = <int>{};
    // Dates, numbers and other labels never are, nor is a greeting.
    bool canKeep(int i) =>
        !labelOf.containsKey(i) &&
        !SmsTokenizer.isVolatile(tokens[i].text) &&
        !(greeted?.contains(i) ?? false);

    for (final entry in fields.entries) {
      // The word right before the part, and the marks in between: "ETB" in
      // "ETB-500.00", "from" before a name.
      for (var i = SmsWording.previousToken(tokens, entry.value.start);
          i != null && canKeep(i);
          i = SmsWording.previousToken(tokens, i)) {
        keep.add(i);
        if (SmsTokenizer.hasAlnum(tokens[i].text)) break;
      }
    }

    // The mark right after a name is where it stops.
    if (fields[SmsTemplateField.counterparty] case final name?) {
      final after = SmsWording.nextToken(tokens, name.end);
      if (after != null &&
          canKeep(after) &&
          !SmsTokenizer.hasAlnum(tokens[after].text)) {
        keep.add(after);
      }
    }

    // "credited", "sent", or without a verb "Deposit" and "Payment".
    final nounsStay = SmsWording.saidBy(tokens) == SmsSaidBy.noun;
    for (var i = 0; i < tokens.length; i++) {
      final text = tokens[i].text;
      if ((SmsWording.isPaymentWord(text) ||
              nounsStay && SmsWording.isPaymentNoun(text)) &&
          canKeep(i)) {
        keep.add(i);
      }
    }

    keep.addAll(_verbs(tokens, fields, canKeep));
    return keep;
  }

  /// The words that can be the verb, where no English word says what happened
  /// (in an Amharic message with "airtime" in it, the Amharic ones).
  ///
  /// In Amharic, and many other languages, the verb ends the sentence: so the
  /// last word of the sentence with the amount, and of each part of it. It
  /// stays however many others there are. [_Comparison] sees to the rest of
  /// the wording.
  static Set<int> _verbs(
    List<SmsToken> tokens,
    Map<SmsTemplateField, SmsTokenRange> fields,
    bool Function(int) canKeep,
  ) {
    final hasVerb = SmsWording.saidBy(tokens) == SmsSaidBy.verb;
    // A name that nobody tapped can end a sentence too, "... to ABEBE KEBEDE."
    bool canBeVerb(int i) =>
        SmsTokenizer.hasAlnum(tokens[i].text) &&
        !SmsTokenizer.isCurrency(tokens[i].text) &&
        !(hasVerb && _latin.hasMatch(tokens[i].text)) &&
        !SmsWording.isSmallWord(tokens[i].text) &&
        !SmsWording.isCapitalized(tokens, i) &&
        !SmsWording.standsAsName(tokens, i) &&
        canKeep(i);

    final verbs = <int>{};
    final amount = fields[SmsTemplateField.amount]!.start;
    final stop = SmsWording.sentenceEnd(tokens, amount);
    int? last;
    for (var i = amount + 1; i <= stop; i++) {
      if (i == stop || SmsWording.endsPart(tokens[i])) {
        if (last != null) verbs.add(last);
        last = null;
      } else if (canBeVerb(i)) {
        last = i;
      }
    }
    if (verbs.isEmpty) {
      // Nothing after the amount: it's the last word before it.
      final start = SmsWording.sentenceStart(tokens, amount);
      for (var i = amount - 1; i >= start && verbs.isEmpty; i--) {
        if (canBeVerb(i)) verbs.add(i);
      }
    }
    return verbs;
  }

  /// The last token of the sentence after [from] that has to be there: its
  /// last word that stays the same, and the mark that ends the sentence when
  /// it comes right after. "... has been credited" and "... has failed" are
  /// different messages.
  static int _restOfSentence(
    List<SmsToken> tokens,
    int from,
    bool Function(int) isWildcard,
  ) {
    final stop = SmsWording.sentenceEnd(tokens, from);
    var last = from;
    var words = 0;
    var changesAtEnd = false;
    for (var i = from + 1; i < stop && words < _maxWordsAfterLast; i++) {
      if (!SmsTokenizer.hasAlnum(tokens[i].text)) continue;
      words++;
      changesAtEnd = isWildcard(i);
      if (!changesAtEnd) last = i;
    }
    if (stop < tokens.length &&
        words < _maxWordsAfterLast &&
        !changesAtEnd &&
        !tokens[stop].isSpace &&
        !isWildcard(stop)) {
      last = stop;
    }
    return last;
  }

  /// Whether anything up to [end] can say what happened. "Acct 1000****5678 ETB
  /// 500.00 on 27/10/2026. Balance ETB 900.00." only names its numbers: then
  /// it's the next sentence, "Cash Deposit".
  static bool _saysWhatHappened(
    List<SmsToken> tokens,
    Map<int, SmsTemplateField> labelOf,
    int end,
  ) {
    // A word right before a number only says what the number is.
    final next = SmsWording.nextToken(tokens, end);
    var namesNext = next != null && tokens[next].hasDigit;
    for (var i = end; i >= 0; i--) {
      final text = tokens[i].text;
      if (labelOf.containsKey(i) || SmsTokenizer.isVolatile(text)) {
        namesNext = true;
      } else if (SmsTokenizer.hasAlnum(text) &&
          !SmsTokenizer.isCurrency(text)) {
        if (SmsWording.isPaymentWord(text) ||
            SmsWording.isPaymentNoun(text) ||
            !namesNext &&
                !SmsWording.isGreeting(tokens, i) &&
                !SmsWording.isGreeted(tokens, i) &&
                (!SmsWording.isSmallWord(text) || SmsWording.isWay(text))) {
          return true;
        }
        namesNext = false;
      }
    }
    return false;
  }

  /// What can't come after [end], the last token of the pattern, when the
  /// sentence of the last label ([lastLabel]) goes on in words that change or
  /// just stops: "... with ETB 500 including a fee of ETB 5" is worded
  /// differently, and reading it would lose the fee.
  static String _afterLast(List<SmsToken> tokens, int lastLabel, int end) {
    if (end >= SmsWording.sentenceEnd(tokens, lastLabel)) return '';
    final next = SmsWording.nextToken(tokens, end);
    if (next == null || tokens[next - 1].text.contains('\n')) {
      return end == lastLabel ? r'(?:[^\S\r\n]|\.)*$' : '';
    }
    final rest = tokens.skip(end + 1).map((token) => token.text).join();
    return compile('^$_moneyInSentence').hasMatch(rest)
        ? ''
        : '(?!$_moneyInSentence)';
  }

  static Map<SmsTemplateField, String> _verify(
    String pattern,
    List<SmsToken> tokens,
    Map<SmsTemplateField, SmsTokenRange> fields,
    Map<String, SmsTemplateField> groupFields,
  ) {
    final body = tokens.map((token) => token.text).join();
    RegExpMatch? match;
    try {
      match = compile(pattern).firstMatch(body.trim());
    } on FormatException {
      throw const SmsTemplateException(
        "Couldn't make a pattern from this message.",
      );
    }
    if (match == null) {
      throw const SmsTemplateException(
        "The pattern couldn't read this message back. Try picking the values again.",
      );
    }

    final values = <SmsTemplateField, String>{};
    for (final entry in groupFields.entries) {
      final captured = match.namedGroup(entry.key)?.trim() ?? '';
      final expected = rangeText(tokens, fields[entry.value]!);
      if (captured != expected) {
        throw SmsTemplateException(
          'The pattern read "$captured" instead of "$expected". Try picking '
          'the values again.',
          field: entry.value,
        );
      }
      values[entry.value] = captured;
    }
    return values;
  }

  static SmsTokenRange? _trimToWords(
    List<SmsToken> tokens,
    SmsTokenRange range,
  ) {
    var start = math.max(0, range.start);
    var end = math.min(tokens.length - 1, range.end);
    while (start <= end && tokens[start].isSpace) {
      start++;
    }
    while (end >= start && tokens[end].isSpace) {
      end--;
    }
    if (start > end) return null;
    return SmsTokenRange(start, end);
  }

  static bool _needsRightAnchor(SmsTemplateField field, SmsTokenRange range) {
    return switch (field) {
      SmsTemplateField.counterparty => true,
      SmsTemplateField.reference => range.start != range.end,
      _ => false,
    };
  }

  /// A number that is a word of its own, all of it and nothing more. It can
  /// follow a period ("Br.500"), and it ends on a digit, so "5000, Ref" leaves
  /// the comma. Without the checks around it, a changing word next to it could
  /// take its last digit ("104,575.7" + "1"), and the start of an account
  /// number, a date or a time would do for an amount.
  static const String _number =
      r'(?<!\d)(?<!\d[.,:/-])(?<!\*|##|xx)\d(?:[\d,]*\d)?(?:\.\d+)?'
      r'(?![.,]?\d)(?![*#%]|xx|[:/-]\d)';

  /// Where money begins: an amount with cents, but not a date like 27.10.2026,
  /// or a number beside a currency.
  static const String _money = r'(?<!\d)(?<!\d\.)\d[\d,]*\.\d\d(?!\d|\.\d)'
      r'|(?<![A-Za-z\u1200-\u137F])'
      '${SmsTokenizer.currencyWords}'
      r'[)\]]?[.:]?\s*[-+]?\d'
      r'|\d[\d,]*\s*[(\[]?'
      '${SmsTokenizer.currencyWords}'
      r'(?![A-Za-z\u1200-\u137F])';

  /// An amount further on in the same sentence.
  static const String _moneyInSentence = r'(?:(?!፡፡|::)[^.\r\n።፤!?;])*?'
      '(?:$_money)';

  static String _fieldPattern(
    SmsTemplateField field,
    List<SmsToken> tokens,
    SmsTokenRange range,
  ) {
    switch (field) {
      case SmsTemplateField.amount:
      case SmsTemplateField.balance:
      case SmsTemplateField.fee:
      case SmsTemplateField.vat:
      case SmsTemplateField.otherFee:
        return _number;
      case SmsTemplateField.account:
        if (range.start != range.end) return '.+?';
        // All of it: not the end of a longer number. The # of "#1000****5678"
        // may stand before it, the ones of "1000##5678" may not.
        return r'(?<![A-Za-z0-9*])(?<![0-9*xX#]#)'
            '${_charClassFor(tokens[range.start].text)}+'
            r'(?![A-Za-z0-9*#])';
      case SmsTemplateField.reference:
        if (range.start != range.end) return '.+?';
        // Letters and digits both, whatever the example has: "DHAKOASCFL" and
        // "DHA9OASCFL" are the same kind of number. All of it, because
        // payments are told apart by it, and it ends on a letter or a digit so
        // a trailing period stays out.
        return r'(?<![A-Za-z0-9])'
            '${_charClassFor(tokens[range.start].text, lettersAndDigits: true)}'
            r'*[A-Za-z0-9](?![/_-]?[A-Za-z0-9])';
      case SmsTemplateField.counterparty:
        return _namePattern(rangeText(tokens, range));
    }
  }

  /// A name of any length, but never one that runs into something else: an
  /// amount ("HANA with service charge of ETB 5"), a longer number, the next
  /// line or the next sentence. What the tapped name has itself may be there.
  static String _namePattern(String tapped) =>
      '(?:(?!${_nameStops(tapped).join('|')}).)+?';

  /// A number that is no part of a name. One of one or two digits can be:
  /// "4 KILO", "SHOP 7", "HILLTOP 22 CAFE". But not of a date, a time or a
  /// percentage, nor after a word that says what it is: "a fee of 5".
  static const String _numberAfterName = r'(?<![A-Za-z0-9\u1200-\u137F])\d'
      r'(?:(?<=(?<![A-Za-z])(?:of|fee|fees|charge|vat|is|with|and|by|at|on|no'
      r'|id|ref|acc|acct|account)[\s:.]+\d)|\d\d|\d?[/.:,-]\d|\d?\s*%)';

  static List<String> _nameStops(String tapped) {
    const notInNames = [
      _money,
      _numberAfterName,
      r'[\r\n]',
      '[።፤!?;]|፡፡|::',
    ];
    return [
      for (final stop in notInNames)
        if (!compile(stop).hasMatch(tapped)) stop,
    ];
  }

  /// The words right after a name that change as well, up to a word that
  /// stays: "Awash Bank" in "to HANA GIRMA Awash Bank account". Empty when
  /// something shows where the name ends, as it mostly does: a word that
  /// stays, a mark or a small word.
  static List<int> _changingWordsAfter(
    List<SmsToken> tokens,
    int nameEnd,
    int end,
    bool Function(int) isWildcard,
  ) {
    bool changes(int i) =>
        isWildcard(i) &&
        SmsTokenizer.hasAlnum(tokens[i].text) &&
        !SmsTokenizer.isVolatile(tokens[i].text);

    final run = <int>[];
    for (var i = nameEnd + 1; i <= end; i++) {
      if (tokens[i].isSpace) {
        if (tokens[i].text.contains('\n')) break;
        continue;
      }
      if (run.isEmpty && SmsWording.isSmallWord(tokens[i].text)) break;
      // "Bank" is in most of the messages, but part of a name that changes.
      final next = SmsWording.nextToken(tokens, i);
      final isSameName = SmsWording.isCapitalized(tokens, i) &&
          SmsWording.standsAsName(tokens, i) &&
          (run.isNotEmpty || next != null && changes(next));
      if (changes(i) || isSameName) {
        run.add(i);
        continue;
      }
      final isWord = SmsTokenizer.hasAlnum(tokens[i].text) &&
          !SmsTokenizer.isVolatile(tokens[i].text);
      return isWord ? run : const <int>[];
    }
    return const <int>[];
  }

  static const int _wordsOfName = 3;
  static final RegExp _markAfterWord = RegExp(r'(?:[,:;]|\S\S\.)(?=\s|$)');

  /// The patterns for a name with [after], from [_changingWordsAfter], right
  /// behind it. Only the number of words can tell where the one stops: people
  /// have three names at most, banks here two words ("Awash Bank") to four
  /// ("Commercial Bank of Ethiopia"). So the first three words are the name,
  /// or as many as the tapped one has, and at least two are left for the rest.
  /// The words after the tapped name are never part of one.
  static (String, String) _nameAndRest(
    List<SmsToken> tokens,
    SmsTokenRange name,
    List<int> after,
  ) {
    final tapped = rangeText(tokens, name);
    final stops = [
      ..._nameStops(tapped),
      [for (final i in after) RegExp.escape(tokens[i].text)].join(r'\s+'),
    ];
    final most = math.max(tapped.split(RegExp(r'\s+')).length, _wordsOfName);
    final least = math.min(after.length, 2);
    // No mark after a word, so neither runs into the next sentence. "K." can
    // be part of a name.
    final word = '(?:(?!${stops.join('|')})' r'\S)+(?<![,:;]|\S\S\.)';
    const other = '(?!$_money)' r'\S+(?<![.,:;])';
    return (
      '$word(?:' r'[^\S\r\n]+' '$word){0,${most - 1}}',
      r'\s+' '$other(?:' r'\s+' '$other){${least - 1},5}?',
    );
  }

  /// A character class covering every character of [example], e.g.
  /// `1000****5678` gives `[0-9*]`.
  static String _charClassFor(String example, {bool lettersAndDigits = false}) {
    var digits = lettersAndDigits;
    var maskX = false;
    var letters = lettersAndDigits;
    final others = <String>{};
    for (final char in example.split('')) {
      if (RegExp(r'\d').hasMatch(char)) {
        digits = true;
      } else if (char == 'x' || char == 'X') {
        maskX = true;
      } else if (RegExp(r'[A-Za-z]').hasMatch(char)) {
        letters = true;
      } else {
        others.add(char);
      }
    }
    final buffer = StringBuffer('[');
    if (digits) buffer.write('0-9');
    if (letters) {
      buffer.write('A-Za-z');
    } else if (maskX) {
      buffer.write('Xx');
    }
    for (final char in others) {
      buffer.write(_escapeForClass(char));
    }
    buffer.write(']');
    return buffer.toString();
  }

  static String _escapeForClass(String char) {
    return r'\^-]['.contains(char) ? '\\$char' : char;
  }

  /// Any words, but never an amount: where one message has a few words and
  /// another "Service charge ETB7.00 and VAT ETB1.05", the second is worded
  /// differently, and reading it without its fees would lose them.
  static const String _looseWords = '(?:(?!$_money).)+?';

  /// Loose match for a run of words that change between messages. [strict]
  /// matches each word as one word, for when a loose run would take along a
  /// part that comes next to it.
  static String _wildcardFor(
    List<SmsToken> tokens,
    List<int> run, {
    bool strict = false,
  }) {
    final allDatesAndNumbers =
        run.every((i) => SmsTokenizer.isVolatile(tokens[i].text));
    if (!strict &&
        !allDatesAndNumbers &&
        !run.any((i) => SmsWording.isMoney(tokens, i))) {
      return _looseWords;
    }

    // Word by word, as the message spaces them: tokens glued together
    // ("10:46:52.The") are one word. With the spaces asked for, a long link
    // can't be cut up into the words of a date in a thousand ways.
    final words = <String>[];
    for (var k = 0; k < run.length; k++) {
      final text = tokens[run[k]].text;
      // No amount here either, unless the example has one there.
      final noMoney = allDatesAndNumbers || SmsWording.isMoney(tokens, run[k])
          ? ''
          : '(?!$_money)';
      if (k > 0 && run[k] == run[k - 1] + 1) {
        words.last = r'\S+';
      } else if (SmsTokenizer.isMonthOrDayWord(text)) {
        words.add('[A-Za-z]+');
      } else if (_onlyNumber.hasMatch(text)) {
        // A date or a time has digits in every message. A code may not.
        words.add(noMoney + r'(?=\S*\d)\S+');
      } else {
        words.add(noMoney + r'\S+');
      }
    }
    return words.join(r'\s+');
  }

  static final RegExp _latin = RegExp('^[A-Za-z]');

  static final RegExp _onlyNumber = RegExp(r'^[^A-Za-z]*\d[^A-Za-z]*$');

  /// The name in the greeting, whoever it is.
  static String _greetedPattern(List<SmsToken> tokens, SmsTokenRange name) {
    const word = r'[^\s,፣:;\d]+';
    return SmsWording.greetsByFullName(tokens, name)
        ? '$word(?:[^\\S\\r\\n]+$word){0,3}?'
        : word;
  }

  static String _shorten(String skeleton) {
    final collapsed = skeleton.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.length <= _maxSkeletonLength) return collapsed;
    return '${collapsed.substring(0, _maxSkeletonLength - 1).trimRight()}…';
  }
}
