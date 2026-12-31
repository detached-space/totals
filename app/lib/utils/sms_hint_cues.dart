import 'package:totals/utils/sms_template_builder.dart';

/// A message the user taught, with the pattern made from it.
class TaughtExample {
  const TaughtExample({
    required this.body,
    required this.regex,
    required this.isCredit,
  });

  final String body;
  final String regex;
  final bool isCredit;
}

/// The words a bank puts before each part of its messages, learned from the
/// messages the user already taught for it. "Show me" uses them to point at
/// the same part of the bank's other kinds of messages, in any language:
/// once the amount came after "ብር" in one message, a number after "ብር" in
/// the next is likely the amount too.
class SmsHintCues {
  const SmsHintCues._(this._twoWords, this._lastWord);

  static const SmsHintCues none = SmsHintCues._(
    <SmsTemplateField, Set<String>>{},
    <SmsTemplateField, Set<String>>{},
  );

  /// For each part, the two words before it.
  final Map<SmsTemplateField, Set<String>> _twoWords;

  /// For each part, the word right before it.
  final Map<SmsTemplateField, Set<String>> _lastWord;

  bool get isEmpty => _twoWords.isEmpty;

  /// How well the words before [index] match the words [field] had before:
  /// 2 when both words match, 1 when the last one does and no other part
  /// had it, 0 otherwise.
  int score(SmsTemplateField field, List<SmsToken> tokens, int index) {
    final words = _wordsBefore(tokens, index);
    if (words.isEmpty) return 0;
    if (_twoWords[field]?.contains(words.join(' ')) ?? false) return 2;
    final last = words.last;
    if (!(_lastWord[field]?.contains(last) ?? false)) return 0;
    for (final entry in _lastWord.entries) {
      if (entry.key != field && entry.value.contains(last)) return 0;
    }
    return 1;
  }

  static SmsHintCues learn(Iterable<TaughtExample> examples) {
    final twoWords = <SmsTemplateField, Set<String>>{};
    final lastWord = <SmsTemplateField, Set<String>>{};
    for (final example in examples) {
      final body = example.body.trim();
      RegExpMatch? match;
      try {
        match = SmsTemplateBuilder.compile(example.regex).firstMatch(body);
      } on FormatException {
        continue;
      }
      if (match == null) continue;
      final tokens = SmsTokenizer.tokenize(body);
      final fields = <String, SmsTemplateField>{
        for (final field in SmsTemplateField.values)
          field.groupName(isCredit: example.isCredit): field,
      };
      final starts = _groupTokens(example.regex, body, match, tokens);
      for (final entry in starts.entries) {
        final field = fields[entry.key];
        if (field == null) continue;
        final words = _wordsBefore(tokens, entry.value);
        if (words.isEmpty) continue;
        twoWords.putIfAbsent(field, () => <String>{}).add(words.join(' '));
        lastWord.putIfAbsent(field, () => <String>{}).add(words.last);
      }
    }
    return SmsHintCues._(twoWords, lastWord);
  }

  static final RegExp _namedGroup = RegExp(r'\(\?<([A-Za-z][A-Za-z0-9]*)>');
  static const String _gapName = 'gapBetweenParts';

  /// The token each named group of [regex] begins at in [body].
  ///
  /// By where the group matched, so the same text twice (an amount and a
  /// balance of 500.00) is told apart. When that can't be worked out, by
  /// what it read, going through the message in the pattern's order.
  static Map<String, int> _groupTokens(
    String regex,
    String body,
    RegExpMatch match,
    List<SmsToken> tokens,
  ) {
    final starts = <String, int>{};
    final offsets = _groupOffsets(regex, body, match);
    if (offsets != null) {
      for (final entry in offsets.entries) {
        // The word the part begins in, or the next one when it begins with
        // a space.
        final index = tokens.indexWhere(
          (token) => !token.isSpace && token.end > entry.value,
        );
        if (index >= 0) starts[entry.key] = index;
      }
      return starts;
    }

    var from = tokens.indexWhere((token) => token.end > match.start);
    if (from < 0) return starts;
    for (final found in _namedGroup.allMatches(regex)) {
      final name = found.group(1)!;
      if (!match.groupNames.contains(name) || starts.containsKey(name)) {
        continue;
      }
      final value = match.namedGroup(name)?.trim();
      if (value == null || value.isEmpty) continue;
      final first = SmsTokenizer.tokenize(value)
          .where((token) => !token.isSpace)
          .firstOrNull
          ?.text;
      if (first == null) continue;
      final index = tokens.indexWhere((token) => token.text == first, from);
      if (index < 0) continue;
      starts[name] = index;
      from = index + 1;
    }
    return starts;
  }

  /// Where in [body] each named group of [regex] matched.
  ///
  /// Dart says what a group read but not where. So the text between the
  /// groups is captured too, in a copy of the pattern, and the lengths are
  /// added up. Null when that copy can't be made or doesn't read the message
  /// the same way: the groups aren't one after another at the top of the
  /// pattern, as they are in the ones Totals builds.
  static Map<String, int>? _groupOffsets(
    String regex,
    String body,
    RegExpMatch match,
  ) {
    final pieces = _splitAtNamedGroups(regex);
    if (pieces == null) return null;
    final named = pieces.where((piece) => piece.$1 != null).length;
    if (named != _namedGroup.allMatches(regex).length) return null;

    final copy = StringBuffer();
    var gaps = 0;
    for (final (name, source) in pieces) {
      copy.write(name == null ? '(?<$_gapName${gaps++}>$source)' : source);
    }
    final RegExpMatch? located;
    try {
      located = SmsTemplateBuilder.compile(copy.toString()).firstMatch(body);
    } on FormatException {
      return null;
    }
    if (located == null ||
        located.start != match.start ||
        located.end != match.end) {
      return null;
    }

    final offsets = <String, int>{};
    var at = located.start;
    gaps = 0;
    for (final (name, _) in pieces) {
      final text = located.namedGroup(name ?? '$_gapName${gaps++}');
      if (name != null) {
        if (text != match.namedGroup(name)) return null;
        if (text != null && text.trim().isNotEmpty) offsets[name] = at;
      }
      at += text?.length ?? 0;
    }
    return at == located.end ? offsets : null;
  }

  /// [regex] cut into its top-level named groups (with their names) and the
  /// stretches between them (without). Null when the brackets don't pair up.
  static List<(String?, String)>? _splitAtNamedGroups(String regex) {
    final pieces = <(String?, String)>[];
    var depth = 0;
    var inClass = false;
    var pieceStart = 0;
    String? openName;
    var groupStart = 0;
    for (var i = 0; i < regex.length; i++) {
      final char = regex[i];
      if (char == r'\') {
        i++;
      } else if (inClass) {
        if (char == ']') inClass = false;
      } else if (char == '[') {
        inClass = true;
      } else if (char == '(') {
        if (depth == 0) {
          final name = _namedGroup.matchAsPrefix(regex, i)?.group(1);
          if (name != null) {
            pieces.add((null, regex.substring(pieceStart, i)));
            openName = name;
            groupStart = i;
          }
        }
        depth++;
      } else if (char == ')') {
        depth--;
        if (depth < 0) return null;
        if (depth == 0 && openName != null) {
          pieces.add((openName, regex.substring(groupStart, i + 1)));
          openName = null;
          pieceStart = i + 1;
        }
      }
    }
    if (depth != 0 || inClass) return null;
    pieces.add((null, regex.substring(pieceStart)));
    return pieces;
  }

  /// Up to two words before [index], numbers written as `#`.
  static List<String> _wordsBefore(List<SmsToken> tokens, int index) {
    final words = <String>[];
    for (var i = index - 1; i >= 0 && words.length < 2; i--) {
      final token = tokens[i];
      if (token.isSpace || !SmsTokenizer.hasAlnum(token.text)) continue;
      words.insert(0, SmsTokenizer.normalize(token.text));
    }
    return words;
  }
}
