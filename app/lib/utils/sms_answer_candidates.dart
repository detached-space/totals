import 'package:totals/utils/sms_template_builder.dart';

/// Which words of a message can be the answer to each question of the teach
/// screen. It goes by the shape of a word, by what stands beside it and by the
/// other messages of its type, so it works in any language.
///
/// Two things are kept apart:
///  * [lightsUp] is what the screen shows as tappable. People tap what is lit,
///    so that is only what the answer can really be: not a whole amount on the
///    account question, not a hotline among the amounts.
///  * [canAnswer] is what a tap may pick. That is more, so nobody is stuck
///    where a rule is wrong for their bank.
///
/// A question with nothing lit has no answer in the message and needn't be
/// asked: see [asks] and [asksForAccount].
class SmsAnswerCandidates {
  /// [tokens] is the message, from [SmsTokenizer.tokenize] on the trimmed
  /// body. [others] are the bodies of the other messages of its type.
  SmsAnswerCandidates({
    required this.tokens,
    required Iterable<String> others,
  })  : _others = others,
        changing = SmsTemplateAligner.changingTokenIndices(tokens, others) {
    _countWordsIn(others);
  }

  final List<SmsToken> tokens;
  final Iterable<String> _others;

  /// The words that are different in the other messages: numbers, dates, and
  /// what a name can be made of.
  final Set<int> changing;

  /// How many of the others have each word, out of [_compared].
  final Map<String, int> _wordsInOthers = <String, int>{};
  int _compared = 0;

  /// The numbers that can be an account in the others, by the word before
  /// each: after "account" it's one of the user's own, after "to" it isn't.
  final Map<String, List<String>> _numbersAfter = <String, List<String>>{};

  static const int _maxCompared = 60;

  /// With fewer other messages than this there's nothing to conclude from a
  /// word being in them or not.
  static const int _enoughOthers = 2;

  static final RegExp _digit = RegExp(r'\d');
  static final RegExp _amount = RegExp(r'^\d(?:[\d,]*\d)?(?:\.\d+)?$');
  static final RegExp _withCents = RegExp(r'^\d[\d,]*\.\d+$');
  static final RegExp _dateOrTime =
      RegExp(r'^\d{1,4}[/.-]\d{1,2}(?:[/.-]\d{1,4})?$|^\d{1,2}:\d{2}');
  static final RegExp _dateInWords = RegExp(
    r'^\d{1,2}[/.-]?([A-Za-z]+)[/.-]?\d{2,4}$'
    r'|^([A-Za-z]+)[/.-]?\d{1,2}[/.-]\d{2,4}$',
  );
  static final RegExp _phone = RegExp(r'^\+\d+$|^(?:251|0)[79]\d{8}$');
  static final RegExp _link =
      RegExp(r'^(?:https?://|www\.)', caseSensitive: false);

  /// A transaction number that happens to have no digit in it, DHAKOASCFL.
  static final RegExp _lettersOnlyCode = RegExp(r'^[A-Z]{6,}$');

  /// Digits, dashes and marks, as account numbers are written.
  static final RegExp _accountLike = RegExp(r'^[0-9*xX#•-]+$');

  /// Some of the digits are hidden: 1000****5678, 1*7160006, 0130xxxx5678.
  static final RegExp _hidden = RegExp(r'[*#•]|[xX]{2}');

  /// A code to dial, *847# or *804*1#.
  static final RegExp _dialCode = RegExp(r'^\*[\d*]+#$');

  /// A word of a name, in any script.
  static final RegExp _nameWord =
      RegExp(r"^[\p{L}\p{M}][\p{L}\p{M}.'&-]*$", unicode: true);

  /// Phone, account and transaction numbers: more digits in a row than an
  /// amount has.
  static final RegExp _longNumber = RegExp(r'^\d{9,}$');

  /// The international code or sign of a currency that isn't the birr.
  static const String _foreign =
      r'(?:[Uu][Ss][Dd]|EUR|GBP|SAR|AED|QAR|KWD|OMR|BHD|JOD|LBP|ILS|TRY|EGP|SDG'
      r'|SSP|KES'
      r'|UGX|TZS|RWF|DJF|SOS|ERN|YER|ZAR|NGN|GHS|XAF|XOF|MAD|CHF|SEK|NOK|DKK'
      r'|PLN|CZK|HUF|RON|RUB|CAD|AUD|NZD|CNY|JPY|KRW|INR|PKR|BDT|LKR|THB|MYR'
      r'|SGD|HKD|IDR|PHP|BRL|MXN|[$€£¥₹₽₺₪])';
  static final RegExp _foreignCurrency = RegExp('^$_foreign\$');

  /// "37.50USD", "USD37.50" and "\$37.50" are one word.
  static final RegExp _foreignAmount = RegExp(
    '^$_foreign' r'?(\d(?:[\d,]*\d)?(?:\.\d+)?)' '$_foreign' r'?$',
  );

  /// Whether [index] is lit on the question about [field]. The three kinds of
  /// fees are one question.
  bool lightsUp(SmsTemplateField field, int index) =>
      candidates(field).contains(index);

  /// Every word that is lit on the question about [field].
  Set<int> candidates(SmsTemplateField field) => switch (field) {
        SmsTemplateField.account => _accounts,
        SmsTemplateField.counterparty => _names,
        SmsTemplateField.reference => _references,
        SmsTemplateField.amount ||
        SmsTemplateField.balance ||
        SmsTemplateField.fee ||
        SmsTemplateField.vat ||
        SmsTemplateField.otherFee =>
          _amounts,
      };

  /// Whether the message has anything the question about [field] can be
  /// answered with, besides the words that already answer another one
  /// ([taken]). The amount is always asked for, and so is the name: with no
  /// other message to compare, none of its words can be told from the rest.
  bool asks(SmsTemplateField field, {Set<int> taken = const <int>{}}) =>
      switch (field) {
        SmsTemplateField.amount || SmsTemplateField.counterparty => true,
        _ => candidates(field).any((index) => !taken.contains(index)),
      };

  bool get asksForAccount => asks(SmsTemplateField.account);

  /// Whether a tap on [index] can answer the question about [field], lit or
  /// not.
  bool canAnswer(SmsTemplateField field, int index) {
    if (!isWord(index)) return false;
    final text = tokens[index].text;
    return switch (field) {
      SmsTemplateField.account => tokens[index].hasDigit &&
          !_withCents.hasMatch(text) &&
          !_isDateOrTime(text),
      SmsTemplateField.counterparty => true,
      SmsTemplateField.reference => !isInMostOthers(index) &&
          (tokens[index].hasDigit || _lettersOnlyCode.hasMatch(text)),
      _ => isAmount(index),
    };
  }

  bool isWord(int index) =>
      !tokens[index].isSpace && SmsTokenizer.hasAlnum(tokens[index].text);

  /// Whether [index] can be read as an amount: 5, 5000 or 1,250.00.
  bool isAmount(int index) => _amount.hasMatch(tokens[index].text);

  /// Whether [index] is an account number with some of its digits hidden.
  bool isPartlyHidden(int index) => _isPartlyHidden(tokens[index].text);

  static bool _isPartlyHidden(String text) =>
      _accountLike.hasMatch(text) &&
      _hidden.hasMatch(text) &&
      !_dialCode.hasMatch(text) &&
      _digitsIn(text) >= 2;

  /// Whether a currency goes with the number at [index]: "ETB 500", "Br.500",
  /// "500 ብር". Not the "ETB" after the account in "1000123456 ETB 500".
  bool isNextToCurrency(int index) => _besideCurrency.contains(index);

  /// Whether the word at [index] is in most of the other messages too. A
  /// transaction number never is: it's different every time, and Totals tells
  /// payments apart by it, so one that repeats would make it keep a single
  /// payment and drop the rest as copies.
  bool isInMostOthers(int index) =>
      _compared >= _enoughOthers && _timesInOthers(index) * 2 > _compared;

  int _timesInOthers(int index) =>
      _wordsInOthers[tokens[index].text.toLowerCase()] ?? 0;

  // ── What lights up ────────────────────────────────────────────────────

  Set<int> _where(bool Function(int index) test) => {
        for (var i = 0; i < tokens.length; i++)
          if (isWord(i) && test(i)) i,
      };

  /// Every plain number, except a hotline and the like: the same in all the
  /// other messages, no cents and no currency beside it. A monthly fee of ETB
  /// 30.00 is the same every time as well.
  late final Set<int> _amounts = _where((index) {
    if (!isAmount(index) || _exchange.contains(index)) return false;
    final text = tokens[index].text;
    if (isNextToCurrency(index) || _withCents.hasMatch(text)) return true;
    return !_longNumber.hasMatch(text) &&
        !(_compared >= _enoughOthers && _timesInOthers(index) == _compared);
  });

  /// A number with hidden digits, or a long one that most of the other
  /// messages have too, or another one of the user's in its place. Never an
  /// amount: those stand beside a currency.
  late final Set<int> _accounts = _where((index) {
    if (isPartlyHidden(index)) return !_isSomeoneElses(index);
    final text = tokens[index].text;
    if (!_accountLike.hasMatch(text) ||
        _hidden.hasMatch(text) ||
        _isDateOrTime(text) ||
        isNextToCurrency(index)) {
      return false;
    }
    // Without other messages to go by, any number could be it.
    if (_compared < _enoughOthers) return _digitsIn(text) >= 3;
    return _digitsIn(text) >= 5 &&
        (isInMostOthers(index) || _isAnotherOfTheUsers(index));
  });

  /// The words that change, without the ones that can't be part of a name.
  late final Set<int> _names = () {
    final greeted = SmsWording.greetedName(tokens);
    final verbs = SmsTemplateAligner.verbIndices(tokens, _others);
    final beforeLinks = _wordsBeforeLinks();
    return _where((index) {
      final text = tokens[index].text;
      return _nameWord.hasMatch(text) &&
          changing.contains(index) &&
          !SmsTokenizer.isMonthOrDayWord(text) &&
          !SmsWording.isPaymentWord(text) &&
          !SmsWording.isPaymentNoun(text) &&
          !isInMostOthers(index) &&
          !(greeted?.contains(index) ?? false) &&
          !verbs.contains(index) &&
          !beforeLinks.contains(index);
    });
  }();

  /// A number or code that is different every time. Not a date or a phone
  /// number: two payments on one day, or to one person, would be taken for
  /// copies. A link has a number in it, so it lights up when nothing else can
  /// be it.
  late final Set<int> _references = () {
    final all = _where((index) {
      final text = tokens[index].text;
      return tokens[index].hasDigit &&
          text.length >= 5 &&
          !_withCents.hasMatch(text) &&
          !(text.contains('.') && _foreignAmount.hasMatch(text)) &&
          !_isDateOrTime(text) &&
          !_phone.hasMatch(text) &&
          !text.contains('%') &&
          !text.contains('*') &&
          !isPartlyHidden(index) &&
          !isNextToCurrency(index) &&
          !isInMostOthers(index);
    });
    final codes = {
      for (final index in all)
        if (!_link.hasMatch(tokens[index].text)) index,
    };
    return codes.isEmpty ? all : codes;
  }();

  // ── How the words stand ───────────────────────────────────────────────

  static int _digitsIn(String text) => _digit.allMatches(text).length;

  /// 27/10/2026, 10:30 and 12-AUG-26.
  static bool _isDateOrTime(String text) {
    if (_dateOrTime.hasMatch(text)) return true;
    final date = _dateInWords.firstMatch(text);
    final month = date?.group(1) ?? date?.group(2);
    return month != null && SmsTokenizer.isMonthOrDayWord(month);
  }

  /// Whether the hidden number at [index] is surely the other party's: it
  /// stands beside the user's own, comes after a name ("ABEBE (2519****1234)"),
  /// or is another one nearly every time ("to 0936xxxx10").
  bool _isSomeoneElses(int index) {
    if (_compared < _enoughOthers || isInMostOthers(index)) return false;
    if (_where(isPartlyHidden).any(isInMostOthers)) return true;
    final before = _wordBefore(tokens, index);
    if (before == null) return false;
    final isAfterName = changing.contains(before) &&
        (SmsWording.standsAsName(tokens, before) ||
            SmsTokenizer.isNonLatin(tokens[before].text));
    final there = _numbersAfterWord(before);
    return isAfterName ||
        there.length >= _enoughOthers && !_isOneOfAFew(index, there);
  }

  /// Whether the full number at [index] is another account of the user's: most
  /// of the others have one after the same word, "your account 1000...". Not
  /// after "to", where a payee's number comes back as well.
  bool _isAnotherOfTheUsers(int index) {
    final before = _wordBefore(tokens, index);
    if (before == null || SmsWording.isWay(tokens[before].text)) return false;
    final there = _numbersAfterWord(before);
    return there.length * 2 > _compared && _isOneOfAFew(index, there);
  }

  List<String> _numbersAfterWord(int index) =>
      _numbersAfter[tokens[index].text.toLowerCase()] ?? const <String>[];

  /// People have two or three accounts, and each comes back. The numbers of
  /// others are many.
  bool _isOneOfAFew(int index, List<String> there) {
    final different = {tokens[index].text, ...there}.length;
    return different <= 3 && different <= there.length;
  }

  /// The word before the token at [index], past any marks: "account" in "your
  /// account (1000****5678)".
  static int? _wordBefore(List<SmsToken> tokens, int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (SmsTokenizer.hasAlnum(tokens[i].text)) return i;
    }
    return null;
  }

  /// For each word, how many of the other messages have it.
  void _countWordsIn(Iterable<String> others) {
    final own = tokens.map((token) => token.text).join().trim();
    // The same message twice (some banks send it twice) says nothing.
    final bodies = <String>{
      for (final body in others)
        if (body.trim() != own) body.trim(),
    }.toList(growable: false);
    final picked = bodies.length <= _maxCompared
        ? bodies
        : [
            for (var k = 0; k < _maxCompared; k++)
              bodies[k * bodies.length ~/ _maxCompared],
          ];
    for (final body in picked) {
      final tokens = SmsTokenizer.tokenize(body);
      // The user's own name in "Dear Abebe Tesfaye," says nothing about
      // someone else called Tesfaye.
      final greeted = SmsWording.greetedName(tokens);
      final words = <String>{
        for (var i = 0; i < tokens.length; i++)
          if (SmsTokenizer.hasAlnum(tokens[i].text) &&
              !(greeted?.contains(i) ?? false))
            tokens[i].text.toLowerCase(),
      };
      for (final word in words) {
        _wordsInOthers[word] = (_wordsInOthers[word] ?? 0) + 1;
      }
      for (var i = 0; i < tokens.length; i++) {
        final text = tokens[i].text;
        if (!_accountLike.hasMatch(text) ||
            !_isPartlyHidden(text) && _digitsIn(text) < 5 ||
            _isDateOrTime(text)) {
          continue;
        }
        if (_wordBefore(tokens, i) case final before?) {
          (_numbersAfter[tokens[before].text.toLowerCase()] ??= []).add(text);
        }
      }
    }
    _compared = picked.length;
  }

  /// The numbers a currency goes with. One between two numbers goes with the
  /// one after it ("1000123456 ETB 500"), unless a period parts them ("500
  /// Birr. 1000123456") or this bank writes the currency last.
  late final Set<int> _besideCurrency = () {
    final beside = <int>{};
    final between = <(int, int)>[];
    var first = 0;
    var last = 0;
    for (var i = 0; i < tokens.length; i++) {
      if (!SmsTokenizer.isCurrency(tokens[i].text)) continue;
      final before = _amountBefore(i);
      final (after, isParted) = _amountAfter(i);
      if (before != null && after != null && !isParted) {
        between.add((before, after));
      } else if (before != null) {
        beside.add(before);
        last++;
      } else if (after != null) {
        beside.add(after);
        first++;
      }
    }
    for (final (before, after) in between) {
      beside.add(last > first ? before : after);
    }
    return beside;
  }();

  /// The money that was sent in another currency, and what one of it was
  /// worth: 37.50 USD at a rate of 161.19 make the 6,044.63 birr of the
  /// payment. Neither is an answer to anything. Only when the numbers show
  /// it, so this needs no word for "exchange rate".
  late final Set<int> _exchange = () {
    bool isForeign(String text) => _foreignCurrency.hasMatch(text);
    bool isBirr(String text) =>
        SmsTokenizer.isCurrency(text) && !isForeign(text);
    bool isBeside(int index, bool Function(String text) test) => [
          SmsWording.previousToken(tokens, index),
          SmsWording.nextToken(tokens, index),
        ].nonNulls.any((near) => test(tokens[near].text));

    final sent = <(int, double)>[];
    final paid = <(int, double)>[];
    final numbers = <(int, double)>[];
    for (var i = 0; i < tokens.length; i++) {
      final digits = _foreignAmount.firstMatch(tokens[i].text)?.group(1);
      final value = double.tryParse(digits?.replaceAll(',', '') ?? '');
      if (value == null || value <= 0) continue;
      // "1 USD = 161.19 ETB" only says what the rate is.
      if (value != 1 && (!isAmount(i) || isBeside(i, isForeign))) {
        sent.add((i, value));
      }
      if (!isAmount(i)) continue;
      numbers.add((i, value));
      if (isNextToCurrency(i) &&
          (isBeside(i, isBirr) || !isBeside(i, isForeign))) {
        paid.add((i, value));
      }
    }

    final found = <int>{};
    for (final (from, much) in sent) {
      for (final (at, rate) in numbers) {
        // Both are rounded to cents, and so is what they make.
        final off = 0.005 * (much + rate) + 0.01;
        if (at != from &&
            paid.any(
              (birr) =>
                  birr.$1 != at &&
                  birr.$1 != from &&
                  (much * rate - birr.$2).abs() <= off,
            )) {
          found.addAll([from, at]);
        }
      }
    }
    return found;
  }();

  /// The number right before the currency at [index], also in "500 (ETB)". A
  /// long one is an account or a phone number, however close it stands.
  int? _amountBefore(int index) {
    var before = SmsWording.previousToken(tokens, index);
    while (before != null && '(['.contains(tokens[before].text)) {
      before = SmsWording.previousToken(tokens, before);
    }
    if (before == null || !isAmount(before)) return null;
    return _longNumber.hasMatch(tokens[before].text) ? null : before;
  }

  /// The number right after the currency at [index], past the marks in
  /// "Br.500", "ETB: -500" and "(ETB) 500", and whether a bracket or a period
  /// and a space part the two.
  (int?, bool) _amountAfter(int index) {
    var after = SmsWording.nextToken(tokens, index);
    var hasPeriod = false;
    var hasBracket = false;
    while (after != null && '.:-+−–([)]'.contains(tokens[after].text)) {
      hasPeriod = hasPeriod || tokens[after].text == '.';
      hasBracket = hasBracket || ')]'.contains(tokens[after].text);
      after = SmsWording.nextToken(tokens, after);
    }
    if (after == null || !isAmount(after)) return (null, false);
    return (after, hasBracket || hasPeriod && tokens[after - 1].isSpace);
  }

  /// "Download receipt" in "Download receipt: https://...": the words right
  /// before a link, on the same line and in the same sentence.
  Set<int> _wordsBeforeLinks() {
    final words = <int>{};
    for (var link = 0; link < tokens.length; link++) {
      if (!_link.hasMatch(tokens[link].text)) continue;
      for (var i = link - 1; i >= 0; i--) {
        final token = tokens[i];
        if (token.text.contains('\n') ||
            token.hasDigit ||
            '.።!?;፤'.contains(token.text)) {
          break;
        }
        if (isWord(i)) words.add(i);
      }
    }
    return words;
  }
}
