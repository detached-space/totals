import 'dart:math' as math;

import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/sms_message_classifier.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// The kinds of messages the user said aren't payments, to check messages
/// against.
///
/// A message is one of them when it comes from the same bank or sender, has
/// the same signal words ("debited", "received", ...) and is worded at
/// least 80% alike, numbers and names aside. Reminders, codes and notices
/// are worded the same every time, while payments look far less like them
/// (under 60% in real inboxes), so a payment isn't hidden by mistake.
class IgnoredSmsKinds {
  IgnoredSmsKinds(Iterable<IgnoredSmsKind> kinds)
      : _entries = [for (final kind in kinds) _Entry(kind)];

  static final IgnoredSmsKinds none = IgnoredSmsKinds(const []);

  /// How alike a message has to be worded, from 0 to 1.
  static const double threshold = 0.8;

  final List<_Entry> _entries;
  final Map<String, IgnoredSmsKind?> _memo = <String, IgnoredSmsKind?>{};
  final Map<(String, String), _Answers> _answers =
      <(String, String), _Answers>{};

  bool get isEmpty => _entries.isEmpty;

  List<IgnoredSmsKind> get kinds => [for (final entry in _entries) entry.kind];

  /// Where a message from [address] belongs: its bank when there is one,
  /// else the sender, the way the teach flow keys its sources.
  static String scopeFor(String address, Bank? bank) => bank == null
      ? 'sender:${normalizeBankSenderToken(address)}'
      : bankScope(bank.id);

  /// The scope of every sender of the bank [bankId].
  static String bankScope(int bankId) => 'bank:$bankId';

  /// The bank a scope is for, or null for a sender Totals has no bank for.
  static int? bankIdOf(String scope) =>
      scope.startsWith('bank:') ? int.tryParse(scope.substring(5)) : null;

  /// The kind [body] is one of, for a message from [address] in [scope].
  IgnoredSmsKind? match({
    required String scope,
    required String address,
    required String body,
  }) {
    if (_entries.isEmpty) return null;
    final sender = normalizeBankSenderToken(address);
    final candidates = [
      for (final entry in _entries)
        if (entry.kind.scope == scope || entry.kind.sender == sender) entry,
    ];
    if (candidates.isEmpty) return null;

    final shape = SmsMessageGrouper.shapeOf(body);
    final key = '$scope|$sender|${shape.join(' ')}';
    if (_memo.containsKey(key)) return _memo[key];

    final signature = SmsMessageGrouper.signatureOf(shape);
    IgnoredSmsKind? found;
    for (final entry in candidates) {
      if (entry.signature != signature) continue;
      final total = entry.shape.length + shape.length;
      if (total == 0) {
        found = entry.kind;
        break;
      }
      // Lengths alone can rule it out, before comparing word by word.
      if (2 * math.min(entry.shape.length, shape.length) / total < threshold) {
        continue;
      }
      if (SmsMessageGrouper.similarity(entry.shape, shape) >= threshold) {
        found = entry.kind;
        break;
      }
    }
    _memo[key] = found;
    return found;
  }

  /// Whether the user put messages like this one away, though the answers
  /// [taught] read it, see [keptOutAs]. No answers make a payment of a code
  /// either, however loosely they are worded.
  bool keepsOut({
    required CustomSmsPattern? taught,
    required String address,
    required String body,
  }) =>
      taught != null && SmsMessageClassifier.isVerification(body) ||
      keptOutAs(taught: taught, address: address, body: body) != null;

  /// The kind that a message the answers [taught] read is one of all the same,
  /// or null when it's a payment. Loosely worded answers read more than they
  /// were about: a bank can say in the same words that a payment failed, and
  /// only tell so in the next sentence.
  ///
  /// What the answers read is worded alike in all of it, whoever got the money.
  /// So it's the words around that which tell, and those that the lesson's own
  /// message doesn't have: all of them have to be there. A real payment that is
  /// held back is gone without a word, and one too many can be seen and deleted:
  /// what isn't clear is a payment. A kind that the answers don't read is one
  /// they can tell from their payments, and Totals' own patterns always can.
  IgnoredSmsKind? keptOutAs({
    required CustomSmsPattern? taught,
    required String address,
    required String body,
  }) {
    if (_entries.isEmpty || taught == null) return null;
    final answers = _answers.putIfAbsent(
      (taught.regex, taught.exampleBody),
      () => _Answers(taught),
    );
    final kinds = [
      for (final entry in _entriesFor(taught, address))
        if (answers.saidInKind(entry.kind) case final said?) (entry, said),
    ];
    if (kinds.isEmpty) return null;
    final said = answers.saidIn(body);
    if (said == null) return null;
    for (final (entry, its) in kinds) {
      final kind = entry.kind;
      // Worded like the lesson's own message, it says that this one is no
      // payment either. Then the lesson tells nothing about those that are.
      final isLesson = its.isSameAs(answers.lesson);
      final lesson = isLesson ? _Said.nothing : answers.lesson;
      final itsFailure = _failureIn(its.words, lesson.words);
      if (itsFailure != null && _failuresIn(lesson.words).isEmpty) {
        // The reason can be another one each time. Behind all that the lesson
        // says, it can be about something else.
        final failure = _failureIn(said.words, lesson.words);
        if (failure != null && failure <= itsFailure) return kind;
        continue;
      }
      // Put away first, and then taught, but for another place or name: it is a
      // payment after all.
      if (kind.createdAt.isBefore(taught.createdAt) &&
          (SmsMessageGrouper.similarity(its.around, answers.lesson.around) >=
                  0.5 ||
              SmsMessageGrouper.similarity(entry.shape, answers.whole) >=
                  threshold)) {
        continue;
      }
      if (isLesson) {
        if (said.isSameAs(its)) return kind;
        continue;
      }
      final alike = SmsMessageGrouper.similarity(said.around, its.around);
      if (alike >= threshold &&
          alike > SmsMessageGrouper.similarity(said.around, lesson.around) &&
          its.words.every(
            (word) => lesson.words.contains(word) || said.words.contains(word),
          )) {
        return kind;
      }
    }
    return null;
  }

  static const Set<String> _failed = <String>{
    'failed', 'declined', 'rejected', 'unsuccessful', //
  };
  static const Set<String> _done = <String>{
    'successful', 'completed', 'processed', 'approved', //
  };
  static const Set<String> _payments = <String>{
    'payments', 'transactions', 'transfers', //
  };

  /// Of a payment that isn't made yet, or was taken back. They stand under real
  /// ones too, "Payments can not be reversed", so they hold nothing back.
  static const Set<String> _unsettled = <String>{
    'pending', 'processing', 'hold', 'cancelled', 'canceled', 'reversed', //
    'reversal', 'refund', 'refunded', 'returned',
  };

  /// Which of [words] say that the payment wasn't made.
  ///
  /// "If your payment failed, call us" stands under real payments too, and so
  /// do "Failed payments come back to you" and "If this was not you".
  static List<int> _failuresIn(List<String> words) {
    final found = <int>[];
    for (final (index, word) in words.indexed) {
      final before = words.sublist(math.max(0, index - 6), index).reversed;
      final saysSo = _failed.contains(word) ||
          _done.contains(word) && before.take(3).contains('not');
      // "Failed payments", but not "Your payment failed. Payments ...".
      final isAboutMany = _failed.contains(word) &&
          words.skip(index + 1).take(1).any(_payments.contains) &&
          !_payments.contains('${before.firstOrNull}s');
      final isAboutAny = isAboutMany ||
          before.contains('if') ||
          before.take(2).any(const {'for', 'that'}.contains);
      if (saysSo && !isAboutAny) found.add(index);
    }
    return found;
  }

  /// Where [words] says that a payment wasn't made, as the number of words of
  /// the lesson, [own], that come before that. Null when it doesn't say so.
  static int? _failureIn(List<String> words, List<String> own) {
    final first = _failuresIn(words).firstOrNull;
    return first == null
        ? null
        : SmsTemplateAligner.matchedPairs(own, words)
            .where((pair) => pair.$2 < first)
            .length;
  }

  /// Whether the answers [taught] read a message that was put away, so that
  /// [keptOutAs] can come up with something.
  bool isReadBy(CustomSmsPattern taught) {
    if (_entries.isEmpty) return false;
    final answers = _Answers(taught);
    return _entriesFor(taught, taught.senderId)
        .any((entry) => answers.saidInKind(entry.kind) != null);
  }

  Iterable<_Entry> _entriesFor(CustomSmsPattern taught, String address) {
    final scope = bankScope(taught.bankId);
    final sender = normalizeBankSenderToken(address);
    return _entries.where(
      (entry) => entry.kind.scope == scope || entry.kind.sender == sender,
    );
  }

  /// Whether the answers [taught] were given about messages like [body], and
  /// don't just read it too: but for the name, it says nothing that most
  /// messages of the lesson's type don't say. [others] are the bank's messages,
  /// those of about the same time first: a bank gets another last line now and
  /// then.
  ///
  /// Answers that go by mistake take all their payments with them, and nothing
  /// shows it. One message too many can be seen: when it isn't clear, they stay.
  static bool isAbout(
    CustomSmsPattern taught,
    String body, {
    Iterable<String> others = const <String>[],
  }) {
    final answers = _Answers(taught);
    final its = answers.saidIn(body);
    if (its == null || !answers.isOfType(its)) return false;
    final type = answers.typeAmong(others, but: body);
    if (type.isEmpty) return true;

    final usual = _usualIn(type);
    // What a third of them stay under is nothing special.
    int usually(int Function(_Said said) of) =>
        (type.map(of).toList()..sort())[(type.length - 1) ~/ 3];
    int more(_Said said) =>
        said.words.where((word) => !usual.contains(word)).length;
    int failures(_Said said) => _failuresIn(said.words).length;
    // A place can have a word more than another one.
    final usuallyMore = usually(more);
    return its.words.toSet().containsAll(usual) &&
        more(its) <= (usuallyMore == 0 ? 0 : usuallyMore + 1) &&
        its.parts <= usually((said) => said.parts) &&
        failures(its) <= usually(failures) &&
        !its.words.any(
          (word) => _unsettled.contains(word) && !usual.contains(word),
        );
  }

  /// Which kinds are payments after all, now that the user gave the answers
  /// [taught] about a message with the same words.
  List<IgnoredSmsKind> takenBackBy(CustomSmsPattern taught) {
    if (_entries.isEmpty) return const <IgnoredSmsKind>[];
    final answers = _Answers(taught);
    return [
      for (final entry in _entriesFor(taught, taught.senderId))
        if (answers.saidInKind(entry.kind)?.isSameAs(answers.lesson) ?? false)
          entry.kind,
    ];
  }

  /// The words that most messages of a [type] have.
  static Set<String> _usualIn(List<_Said> type) {
    final counts = <String, int>{};
    for (final said in type) {
      for (final word in said.words.toSet()) {
        counts.update(word, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return {
      for (final MapEntry(key: word, value: count) in counts.entries)
        if (count * 2 > type.length) word,
    };
  }

  /// [match] for a message whose bank isn't worked out yet.
  IgnoredSmsKind? matchMessage({
    required String address,
    required String body,
    required Iterable<Bank> banks,
  }) {
    final bank = findBestBankForSenderAddress(address, banks);
    return match(scope: scopeFor(address, bank), address: address, body: body);
  }
}

/// A taught pattern, and what messages say besides what it reads in them.
class _Answers {
  _Answers(CustomSmsPattern taught)
      : _regex = SmsTemplateBuilder.compile(taught.regex),
        _example = taught.exampleBody.trim(),
        whole = SmsMessageGrouper.shapeOf(taught.exampleBody) {
    lesson = saidIn(taught.exampleBody) ?? _Said.nothing;
  }

  /// How alike two messages of one type are, as on the bank's page.
  static const double _sameType = 0.7;

  /// More than these say nothing new about a type.
  static const int _enoughOfType = 12;

  final RegExp _regex;

  /// The message it was taught from.
  final String _example;
  final List<String> whole;
  late final _Said lesson;
  final Map<IgnoredSmsKind, _Said?> _ofKinds =
      Map<IgnoredSmsKind, _Said?>.identity();

  bool isOfType(_Said said) =>
      SmsMessageGrouper.similarity(said.words, lesson.words) >= _sameType;

  /// The first of [messages] that are of the lesson's type, and the lesson's
  /// own, without [but].
  List<_Said> typeAmong(Iterable<String> messages, {String? but}) {
    final without = but?.trim();
    final type = [if (without != _example) lesson];
    for (final text in messages.map((message) => message.trim())) {
      if (type.length >= _enoughOfType) break;
      if (text == without || text == _example) continue;
      if (saidIn(text) case final said? when isOfType(said)) type.add(said);
    }
    return type;
  }

  _Said? saidInKind(IgnoredSmsKind kind) =>
      _ofKinds.putIfAbsent(kind, () => saidIn(kind.exampleBody));

  /// Null when the pattern doesn't read [body].
  _Said? saidIn(String body) {
    final text = body.trim();
    final match = _regex.firstMatch(text);
    if (match == null) return null;
    var inside = text.substring(match.start, match.end);
    for (final group in const ['sender', 'receiver']) {
      final name = match.groupNames.contains(group)
          ? match.namedGroup(group)?.trim() ?? ''
          : '';
      // A number in its place, as numbers say nothing either.
      if (name.isNotEmpty) inside = inside.replaceFirst(name, '0');
    }
    return _Said(
      text.substring(0, match.start),
      inside,
      text.substring(match.end),
    );
  }
}

/// What a message says, but for the name that a pattern reads in it.
class _Said {
  _Said(this._before, this._inside, this._after);

  static final _Said nothing = _Said('', '', '');

  /// The end of a sentence or of a part of it, in Ethiopic writing too.
  static final RegExp _partEnd = RegExp(r'[.,;:!?።፡፣፤፥፦]+(?=\s|$)|[()]|\n');

  final String _before;
  final String _inside;
  final String _after;

  /// The words before and after the part that the pattern is about.
  late final List<String> around = [
    ...SmsMessageGrouper.shapeOf(_before),
    ...SmsMessageGrouper.shapeOf(_after),
  ];

  /// All its words.
  late final List<String> words =
      SmsMessageGrouper.shapeOf('$_before$_inside$_after');
  late final int parts = '$_before$_inside$_after'
      .split(_partEnd)
      .where((part) => SmsMessageGrouper.shapeOf(part).isNotEmpty)
      .length;

  bool isSameAs(_Said other) => words.join(' ') == other.words.join(' ');
}

class _Entry {
  _Entry(this.kind) : shape = SmsMessageGrouper.shapeOf(kind.exampleBody);

  final IgnoredSmsKind kind;
  final List<String> shape;
  late final String signature = SmsMessageGrouper.signatureOf(shape);
}
