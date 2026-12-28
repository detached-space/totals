import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

/// Where a screen gets a person's year from. The app's version reads the
/// payments that are already loaded; tests hand in invented years.
abstract class WrappedStorySource {
  /// The year of the active profile, worked out anew. Null when Totals knows
  /// too little of it for a film.
  Future<WrappedYear?> load(int year);

  /// The one payment to ask about before the film may call its day the biggest
  /// one. Null when there is nothing to ask: it was answered before, or no
  /// single payment stands behind the biggest day.
  Future<WrappedQuestion?> question(WrappedYear year);

  /// `wasSpending: false` files the payment as a move between the person's own
  /// accounts, the same way the payment's own page does. The year has to be
  /// loaded again afterwards.
  Future<void> answer(WrappedQuestion question, {required bool wasSpending});
}

/// "38,500 birr on 14 March, to Dawit. Was this spending?"
class WrappedQuestion {
  const WrappedQuestion({
    required this.reference,
    required this.date,
    required this.birr,
    this.to,
  });

  /// The payment's reference in the database.
  final String reference;
  final DateTime date;
  final double birr;

  /// As the Money tab shows it; null when the bank did not say.
  final String? to;
}
