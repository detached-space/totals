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
class SmsTokenizer {
  SmsTokenizer._();

  static final RegExp _digit = RegExp(r'\d');
  static final RegExp _chunks = RegExp(r'\s+|\S+');
  // Letters in any script, so Amharic, Tigrinya or Arabic words are words too.
  static final RegExp _alnum = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final RegExp _letter = RegExp(r'\p{L}', unicode: true);
  static final RegExp _url =
      RegExp(r'^(?:https?://|www\.)', caseSensitive: false);
  static final RegExp _currencyPrefix =
      RegExp(r'^(?:ETB|BIRR|BR|USD)(?=\d)', caseSensitive: false);
  static final RegExp _currencySuffix =
      RegExp(r'^(\d[\d,]*(?:\.\d+)?)(ETB|BIRR|BR)$', caseSensitive: false);

  static const String _leading = '([{<"\'#';
  // Also the Ethiopic full stop, comma and colons: ። ፣ ፤ ፥ ፦ ፧ ፨.
  static const String _trailing = ')]}>"\'.,;:!?።፣፤፥፦፧፨';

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
    while (start < end && _leading.contains(chunk[start])) {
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
    final prefix = _currencyPrefix.firstMatch(core);
    if (prefix != null && prefix.end < core.length) {
      out.add(SmsToken(core.substring(0, prefix.end), offset));
      _splitCore(core.substring(prefix.end), offset + prefix.end, out);
      return;
    }

    final suffix = _currencySuffix.firstMatch(core);
    if (suffix != null) {
      final number = suffix.group(1)!;
      out.add(SmsToken(number, offset));
      out.add(SmsToken(suffix.group(2)!, offset + number.length));
      return;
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

    // `Ref:FT123` and `No:2603...` keep the label and the value apart.
    for (var i = 1; i < core.length - 1; i++) {
      final char = core[i];
      if ((char == ':' || char == '=') &&
          _letter.hasMatch(core[i - 1]) &&
          _alnum.hasMatch(core[i + 1])) {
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

/// Finds the words of an example that change between messages of its kind.
class SmsTemplateAligner {
  SmsTemplateAligner._();

  /// Indices of [tokens] that differ in more than a quarter of [siblings]
  /// (other messages of the same kind), plus anything with digits or a month
  /// or weekday name.
  static Set<int> variableTokenIndices(
    List<SmsToken> tokens,
    Iterable<String> siblings, {
    int maxSamples = 40,
    double minShare = 0.75,
  }) {
    final wordIndices = <int>[
      for (var i = 0; i < tokens.length; i++)
        if (!tokens[i].isSpace) i,
    ];
    final exampleKeys = <String>[
      for (final i in wordIndices) SmsTokenizer.normalize(tokens[i].text),
    ];

    // Spread over the whole kind, not just the newest messages, so wording
    // the bank used a while ago counts too.
    final pool = siblings.toList(growable: false);
    final picked = pool.length <= maxSamples
        ? pool
        : [
            for (var k = 0; k < maxSamples; k++)
              pool[k * pool.length ~/ maxSamples],
          ];
    final matchCounts = List<int>.filled(wordIndices.length, 0);
    var samples = 0;
    for (final sibling in picked) {
      final siblingKeys = SmsTokenizer.tokenize(sibling.trim())
          .where((token) => !token.isSpace)
          .map((token) => SmsTokenizer.normalize(token.text))
          .toList(growable: false);
      for (final k in lcsMatchedIndices(exampleKeys, siblingKeys)) {
        matchCounts[k]++;
      }
      samples++;
    }

    final variable = <int>{};
    for (var k = 0; k < wordIndices.length; k++) {
      final index = wordIndices[k];
      if (SmsTokenizer.isVolatile(tokens[index].text)) {
        variable.add(index);
      } else if (samples > 0 && matchCounts[k] / samples < minShare) {
        variable.add(index);
      }
    }
    return variable;
  }

  /// Indices of [a] that are part of a longest common subsequence with [b].
  static List<int> lcsMatchedIndices(List<String> a, List<String> b) {
    final n = math.min(a.length, 240);
    final m = math.min(b.length, 240);
    if (n == 0 || m == 0) return const <int>[];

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

    final matched = <int>[];
    var i = 0;
    var j = 0;
    while (i < n && j < m) {
      if (a[i] == b[j]) {
        matched.add(i);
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

class SmsTemplateException implements Exception {
  const SmsTemplateException(this.message);

  final String message;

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
  /// `…`, e.g. `debited with ETB {amount} to {name}`. Words that never change
  /// stay as they are, so a greeting with the user's own name is kept.
  final String skeleton;

  /// What the pattern captured from the example, per field.
  final Map<SmsTemplateField, String> values;
}

/// Turns a labeled example into a regex.
class SmsTemplateBuilder {
  SmsTemplateBuilder._();

  static const int _maxSkeletonLength = 110;

  /// Flags [PatternParser] compiles patterns with.
  static RegExp compile(String regex) => RegExp(
        regex,
        caseSensitive: false,
        multiLine: true,
        dotAll: true,
      );

  /// Builds the regex for [tokens] (from [SmsTokenizer.tokenize] on the
  /// trimmed example) with [fields] labeled. [variableTokens] are the indices
  /// [SmsTemplateAligner] found changing between messages.
  ///
  /// Throws a [SmsTemplateException] when the labels can't make a pattern that
  /// reads the example back.
  static SmsTemplateBuildResult build({
    required List<SmsToken> tokens,
    required Map<SmsTemplateField, SmsTokenRange> fields,
    required bool isCredit,
    Set<int> variableTokens = const <int>{},
  }) {
    if (!fields.containsKey(SmsTemplateField.amount)) {
      throw const SmsTemplateException('Tap the amount first.');
    }

    final labelOf = <int, SmsTemplateField>{};
    final trimmedFields = <SmsTemplateField, SmsTokenRange>{};
    for (final entry in fields.entries) {
      final range = _trimToWords(tokens, entry.value);
      if (range == null) {
        throw const SmsTemplateException('Pick at least one word.');
      }
      trimmedFields[entry.key] = range;
      for (var i = range.start; i <= range.end; i++) {
        final existing = labelOf[i];
        if (existing != null && existing != entry.key) {
          throw const SmsTemplateException(
            'Two fields overlap. Pick different words for each.',
          );
        }
        labelOf[i] = entry.key;
      }
    }
    for (final field in trimmedFields.keys) {
      if (!field.isNumeric) continue;
      final range = trimmedFields[field]!;
      if (range.start != range.end || !tokens[range.start].hasDigit) {
        throw const SmsTemplateException('Amounts have to be a single number.');
      }
    }

    bool isWildcard(int i) =>
        !tokens[i].isSpace &&
        !labelOf.containsKey(i) &&
        (variableTokens.contains(i) || SmsTokenizer.isVolatile(tokens[i].text));

    // The word right before each number ("ETB" in "ETB1.50"). A last try
    // keeps these as they are, so a loose match before a number can't stop
    // at a smaller number on the way ("15" in "VAT(15%) of ETB1.50").
    final numberAnchors = <int>{};
    for (final entry in trimmedFields.entries) {
      if (!entry.key.isNumeric) continue;
      for (var i = entry.value.start - 1; i >= 0; i--) {
        if (tokens[i].isSpace) continue;
        if (!tokens[i].hasDigit && !labelOf.containsKey(i)) {
          numberAnchors.add(i);
        }
        break;
      }
    }

    // End at the last labeled field, plus the next fixed word when the field
    // needs something to stop at (names, multi-word references).
    final lastField = trimmedFields.entries
        .reduce((a, b) => a.value.end >= b.value.end ? a : b);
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

    bool isNumericField(int i) => labelOf[i]?.isNumeric ?? false;

    SmsTemplateBuildResult assemble({
      required bool strict,
      bool anchored = false,
    }) {
      bool wild(int i) =>
          isWildcard(i) && !(anchored && numberAnchors.contains(i));
      bool isLoose(int i) => labelOf.containsKey(i) || wild(i);

      // Start at the first word that's labeled or stays the same, so the
      // pattern doesn't begin with a wildcard.
      var first = -1;
      for (var i = 0; i < tokens.length; i++) {
        if (!tokens[i].isSpace && !wild(i)) {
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
          final after = _nextWord(tokens, i);
          final loose = (before >= 0 && isNumericField(before)) ||
              (after != null && isNumericField(after));
          regex.write(loose ? r'\s*' : r'\s+');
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
          regex.write('(?<$group>${_fieldPattern(field, tokens, range)})');
          skeleton.write(field.placeholder);
          previousWord = range.end;
          i = range.end + 1;
          continue;
        }

        if (wild(i)) {
          final run = <int>[i];
          var j = i;
          while (true) {
            var k = j + 1;
            while (k <= end && tokens[k].isSpace) {
              k++;
            }
            if (k <= end && wild(k)) {
              run.add(k);
              j = k;
            } else {
              break;
            }
          }
          final wildcard = _wildcardFor(tokens, run, strict: strict);
          skeleton.write('…');
          previousWord = j;
          i = j + 1;
          // Words that change, other than dates and numbers, are often left
          // out of some messages ("from Head Office" on some transfers
          // only), so the run and the space after it are optional.
          if (wildcard == _looseWords && i <= end && tokens[i].isSpace) {
            final after = _nextWord(tokens, i);
            final space = after != null && isNumericField(after) ? r'\s*' : r'\s+';
            regex.write('(?:$_looseWords$space)?');
            skeleton.write(' ');
            i++;
            continue;
          }
          regex.write(wildcard);
          continue;
        }

        regex.write(RegExp.escape(token.text));
        skeleton.write(token.text);
        previousWord = i;
        i++;
      }
      if (anchorAtLineEnd) {
        regex.write(r'\s*$');
      }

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
      // A name next to a word that changes can swap words with it, e.g.
      // "ለአበበ ከበደ ተልኳል" when some messages of the kind say "ገቢ ተደርጓል"
      // instead: match each changing word as one word and try again. Then
      // keep the word before each number as it is.
      final retries = [
        () => assemble(strict: true),
        if (numberAnchors.isNotEmpty) ...[
          () => assemble(strict: false, anchored: true),
          () => assemble(strict: true, anchored: true),
        ],
      ];
      for (final retry in retries) {
        try {
          return retry();
        } on SmsTemplateException {
          // Next try.
        }
      }
      // The first try's message: it's about the user's picks.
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

  static int? _nextWord(List<SmsToken> tokens, int from) {
    for (var i = from + 1; i < tokens.length; i++) {
      if (!tokens[i].isSpace) return i;
    }
    return null;
  }

  static bool _needsRightAnchor(SmsTemplateField field, SmsTokenRange range) {
    return switch (field) {
      SmsTemplateField.counterparty => true,
      SmsTemplateField.reference => range.start != range.end,
      _ => false,
    };
  }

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
        // The whole number, always: without the lookarounds a changing word
        // next to it could take its last digit ("104,575.7" + "1").
        return r'(?<![\d.,])\d[\d,]*(?:\.\d+)?(?![.,]?\d)';
      case SmsTemplateField.account:
        if (range.start != range.end) return '.+?';
        return '${_charClassFor(tokens[range.start].text)}+';
      case SmsTemplateField.reference:
        if (range.start != range.end) return '.+?';
        // Has to end on a letter or digit so a trailing period stays out.
        return '${_charClassFor(tokens[range.start].text)}*[A-Za-z0-9]';
      case SmsTemplateField.counterparty:
        return '.+?';
    }
  }

  /// A character class covering every character of [example], e.g.
  /// `1000****5678` gives `[0-9*]`.
  static String _charClassFor(String example) {
    var digits = false;
    var maskX = false;
    var letters = false;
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

  /// Any words, but never an amount with cents: where one message has a few
  /// words and another "Service charge ETB7.00 and VAT ETB1.05", the second
  /// is worded differently, and reading it without its fees would lose them.
  static const String _looseWords = r'(?:(?!\d[\d,]*\.\d\d(?!\d)).)+?';

  /// Loose match for a run of words that change between messages. [strict]
  /// matches each word as one word, for when a loose run next to a name
  /// would let the two swap words.
  static String _wildcardFor(
    List<SmsToken> tokens,
    List<int> run, {
    bool strict = false,
  }) {
    final texts = [for (final i in run) tokens[i].text];
    final allDatesAndNumbers =
        texts.every((text) => SmsTokenizer.isVolatile(text));
    if (!allDatesAndNumbers) {
      if (!strict) return _looseWords;
      // One `\S+` per word as the message spaces them: tokens glued
      // together ("10:46:52.The") are one word.
      var words = 1;
      for (var k = 1; k < run.length; k++) {
        if (run[k] != run[k - 1] + 1) words++;
      }
      return [for (var k = 0; k < words; k++) r'\S+'].join(r'\s+');
    }

    final parts = <String>[];
    for (final text in texts) {
      parts.add(
        SmsTokenizer.isMonthOrDayWord(text) ? r'[A-Za-z]+' : r'\S+',
      );
    }
    return parts.join(r'\s*');
  }

  static String _shorten(String skeleton) {
    final collapsed = skeleton.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.length <= _maxSkeletonLength) return collapsed;
    return '${collapsed.substring(0, _maxSkeletonLength - 1).trimRight()}…';
  }
}
