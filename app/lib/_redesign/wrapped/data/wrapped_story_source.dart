import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

/// Where a screen gets a person's year from. The app's version reads the
/// payments that are already loaded; tests hand in invented years.
abstract class WrappedStorySource {
  /// The year of the active profile, worked out anew. Null when Totals knows
  /// too little of it for a film.
  Future<WrappedYear?> load(int year);
}
