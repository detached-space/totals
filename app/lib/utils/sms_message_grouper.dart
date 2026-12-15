/// Sorts one sender's messages into kinds (money out, money in, codes, ...)
/// so each kind only has to be taught once.
///
/// Messages are compared by shape: numbers become `#`, month and weekday names
/// become `@`, and punctuation is ignored. Shapes that are mostly the same go
/// in one group unless they differ in a word that decides what the message is
/// ("debited" against "credited"), because those need separate patterns.
library;

import 'package:totals/utils/sms_template_builder.dart';

class SmsMessageGrouper {
  SmsMessageGrouper._();

  static const int _maxShapeLength = 120;

  /// Words that decide what kind of message it is. Two messages that differ
  /// in these never share a group, however similar the rest is.
  static const Set<String> _signalWords = <String>{
    'debited',
    'debit',
    'credited',
    'credit',
    'received',
    'sent',
    'transferred',
    'withdrawn',
    'withdrawal',
    'deposited',
    'paid',
    'purchase',
    'reversed',
    'reversal',
    'refund',
    'refunded',
    'failed',
    'declined',
    'otp',
    'airtime',
    'loan',
    'repaid',
  };

  /// Groups [bodies] (most recent first). Returns indices into [bodies],
  /// largest group first, and each group's first index is its most recent
  /// message.
  static List<List<int>> group(
    List<String> bodies, {
    double threshold = 0.7,
  }) {
    final clusters = <_Cluster>[];
    final byExactShape = <String, _Cluster>{};
    final shapes = <List<String>>[];

    for (var index = 0; index < bodies.length; index++) {
      final shape = shapeOf(bodies[index]);
      shapes.add(shape);
      final signature = signatureOf(shape);
      final key = '$signature|${shape.join(' ')}';

      final known = byExactShape[key];
      if (known != null) {
        known.members.add(index);
        continue;
      }

      _Cluster? target;
      for (final cluster in clusters) {
        if (cluster.signature != signature) continue;
        if (similarity(cluster.shape, shape) >= threshold) {
          target = cluster;
          break;
        }
      }
      if (target == null) {
        target = _Cluster(signature, shape);
        clusters.add(target);
      }
      target.members.add(index);
      byExactShape[key] = target;
    }

    // Words like "debited" already keep kinds apart; without them (Amharic,
    // Afaan Oromo, ...) the wording has to. Splitting by wording when the
    // signal words agree would split by who the money went to instead, when
    // it always goes to the same two people.
    final groups = [
      for (final cluster in clusters)
        if (cluster.signature.isEmpty)
          ..._splitByWording(cluster.members, shapes)
        else
          cluster.members,
    ];
    groups.sort((a, b) {
      final bySize = b.length.compareTo(a.length);
      if (bySize != 0) return bySize;
      return a.first.compareTo(b.first);
    });
    return groups;
  }

  /// Splits a group when some messages share a word and all the others share
  /// a different one, e.g. Amharic messages for money sent (ተልኳል) and
  /// received (ገቢ) that are otherwise worded alike. Names never do this: no
  /// other word is shared by every message without that name.
  static List<List<int>> _splitByWording(
    List<int> members,
    List<List<String>> shapes,
  ) {
    if (members.length < 4) return [members];
    final sets = [
      for (final index in members)
        shapes[index].where((word) => word != '#' && word != '@').toSet(),
    ];
    final counts = <String, int>{};
    for (final set in sets) {
      for (final word in set) {
        counts[word] = (counts[word] ?? 0) + 1;
      }
    }
    for (final entry in counts.entries) {
      if (entry.value < 2 || entry.value > members.length - 2) continue;
      final without = [
        for (var k = 0; k < sets.length; k++)
          if (!sets[k].contains(entry.key)) k,
      ];
      final hasPartner = sets[without.first].any(
        (other) =>
            counts[other] == without.length &&
            without.every((k) => sets[k].contains(other)),
      );
      if (!hasPartner) continue;
      final withWord = [
        for (var k = 0; k < members.length; k++)
          if (sets[k].contains(entry.key)) members[k],
      ];
      final rest = [
        for (var k = 0; k < members.length; k++)
          if (!sets[k].contains(entry.key)) members[k],
      ];
      return [
        ..._splitByWording(withWord, shapes),
        ..._splitByWording(rest, shapes),
      ];
    }
    return [members];
  }

  static List<String> shapeOf(String body) {
    final shape = <String>[];
    for (final token in SmsTokenizer.tokenize(body.trim())) {
      if (token.isSpace || !SmsTokenizer.hasAlnum(token.text)) continue;
      shape.add(SmsTokenizer.normalize(token.text));
      if (shape.length >= _maxShapeLength) break;
    }
    return shape;
  }

  static String signatureOf(List<String> shape) {
    final words = shape.where(_signalWords.contains).toSet().toList()..sort();
    return words.join(',');
  }

  /// Share of words two shapes have in common, in order (0 to 1).
  static double similarity(List<String> a, List<String> b) {
    if (a.isEmpty && b.isEmpty) return 1;
    if (a.isEmpty || b.isEmpty) return 0;
    final common = SmsTemplateAligner.lcsMatchedIndices(a, b).length;
    return 2 * common / (a.length + b.length);
  }

  /// A one-line outline of [body] with numbers hidden, e.g.
  /// `Your account # has been debited with ETB # to …`.
  static String outline(String body, {int maxLength = 90}) {
    final collapsed = body
        .trim()
        .replaceAll(RegExp(r'\d[\d,.*xX/:-]*'), '#')
        .replaceAll(RegExp(r'#(?:\s*#)+'), '#')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (collapsed.length <= maxLength) return collapsed;
    return '${collapsed.substring(0, maxLength - 1).trimRight()}…';
  }
}

/// Entry point for `compute`, which needs a top-level function.
List<List<int>> groupSmsBodies(List<String> bodies) {
  return SmsMessageGrouper.group(bodies);
}

class _Cluster {
  _Cluster(this.signature, this.shape);

  final String signature;
  final List<String> shape;
  final List<int> members = <int>[];
}
