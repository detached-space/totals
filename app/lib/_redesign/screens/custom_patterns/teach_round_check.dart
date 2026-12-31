import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// What the answers would read, worked out before they are saved.
class TeachRoundCheck {
  const TeachRoundCheck._({
    this.result,
    this.failedPart,
    this.read = const <InboxSms>[],
    this.elsewhere = 0,
    this.repeatedReference,
    this.isCounting = false,
    required this.total,
  });

  /// Null when the answers can't be followed.
  final SmsTemplateBuildResult? result;

  /// Which answer it was, when that is known.
  final SmsTemplateField? failedPart;

  /// The messages of the type that would be read, newest first. The example
  /// is one of them.
  final List<InboxSms> read;

  /// How many messages the type has.
  final int total;

  /// How many messages of the bank's other types would be read too. They'd be
  /// saved the same way round, so this is where a mistake shows.
  final int elsewhere;

  /// The transaction number that was tapped and how many different messages
  /// have it, when it isn't different every time.
  final (String, int)? repeatedReference;

  /// Still going through a large type off the main thread.
  final bool isCounting;

  bool get hasFailed => result == null;
  bool get canSave =>
      result != null &&
      !isCounting &&
      repeatedReference == null &&
      read.isNotEmpty;

  /// As many messages can be looked through right away.
  static const int _readAtOnce = 200;

  /// Checks [fields] on the [messages] of the type, the first of which is the
  /// one that was taught, and on the [unreadElsewhere] ones of other types.
  /// With many of them the result is still counting: then [counted] has it.
  static TeachRoundCheck of({
    required List<SmsToken> tokens,
    required Map<SmsTemplateField, SmsTokenRange> fields,
    required bool isCredit,
    required List<InboxSms> messages,
    required List<InboxSms> unreadElsewhere,
  }) {
    final SmsTemplateBuildResult result;
    try {
      result = SmsTemplateBuilder.build(
        tokens: tokens,
        fields: fields,
        isCredit: isCredit,
        others: messages.skip(1).map((sms) => sms.body),
      );
    } on SmsTemplateException catch (error) {
      return TeachRoundCheck._(
        failedPart: error.field,
        total: messages.length,
      );
    }
    if (messages.length + unreadElsewhere.length > _readAtOnce) {
      return TeachRoundCheck._(
        result: result,
        total: messages.length,
        isCounting: true,
      );
    }
    final regex = SmsTemplateBuilder.compile(result.regex);
    bool isRead(InboxSms sms) =>
        CustomPatternService.preview(regex, sms) != null;
    return _finish(
      result,
      messages.where(isRead),
      messages.length,
      unreadElsewhere.where(isRead).length,
    );
  }

  /// The same, once everything has been looked through.
  Future<TeachRoundCheck> counted(
    List<InboxSms> messages,
    List<InboxSms> unreadElsewhere,
  ) async {
    final result = this.result!;
    final all = [...messages, ...unreadElsewhere];
    List<bool> flags;
    try {
      flags = await CustomPatternService.instance.readable(
        [result.regex],
        [for (final sms in all) sms.body],
      );
    } catch (_) {
      // No second thread to be had. Saving waits for this, so do it here.
      final regex = SmsTemplateBuilder.compile(result.regex);
      flags = [
        for (final sms in all) CustomPatternService.preview(regex, sms) != null,
      ];
    }
    return _finish(
      result,
      [
        for (var i = 0; i < messages.length; i++)
          if (flags[i]) messages[i],
      ],
      messages.length,
      flags.skip(messages.length).where((isRead) => isRead).length,
    );
  }

  static TeachRoundCheck _finish(
    SmsTemplateBuildResult result,
    Iterable<InboxSms> read,
    int total,
    int elsewhere,
  ) {
    final newestFirst = read.toList()
      ..sort((a, b) => switch ((a.date, b.date)) {
            (final a?, final b?) => b.compareTo(a),
            (null, null) => 0,
            (null, _) => 1,
            (_, null) => -1,
          });
    return TeachRoundCheck._(
      result: result,
      read: newestFirst,
      total: total,
      elsewhere: elsewhere,
      repeatedReference: result.values.containsKey(SmsTemplateField.reference)
          ? _repeatedReference(result, newestFirst)
          : null,
    );
  }

  /// Totals tells payments apart by the transaction number. When the tapped
  /// one repeats, all but one of those payments would be dropped as copies.
  ///
  /// The number that repeats most and in how many messages, when at least one
  /// in ten messages shares its number with another. A few hundred messages
  /// are plenty to see that.
  static (String, int)? _repeatedReference(
    SmsTemplateBuildResult result,
    List<InboxSms> read,
  ) {
    final regex = SmsTemplateBuilder.compile(result.regex);
    // The same message twice (some banks send it twice) says nothing.
    final bodies = <String>{};
    final times = <String, int>{};
    var compared = 0;
    for (final sms in read.take(_readAtOnce * 2)) {
      if (!bodies.add(sms.body.trim())) continue;
      final reference = CustomPatternService.preview(regex, sms)?.reference;
      if (reference == null) continue;
      compared++;
      times[reference] = (times[reference] ?? 0) + 1;
    }
    final shared = compared - times.length;
    if (shared <= 0 || shared * 10 < compared) return null;
    final most = times.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return (most.key, most.value);
  }
}
