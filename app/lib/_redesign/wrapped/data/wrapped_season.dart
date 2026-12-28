import 'package:shared_preferences/shared_preferences.dart';

/// Calendar rules for the two doors into Wrapped, in local time.
class WrappedSeason {
  WrappedSeason({required DateTime today, this.preview = false})
      : today = today.toLocal();

  final DateTime today;
  final bool preview;

  /// The first edition of the new film is 2026.
  int get year => preview && today.month > 2 ? today.year : today.year - 1;

  bool canOpen(int filmYear) => filmYear >= 2026 && filmYear <= year;

  bool get showOnHome => canOpen(year) && (preview || today.month <= 2);

  WrappedHistory history(int profileId) =>
      WrappedHistory(profileId: profileId, year: year);
}

/// Local viewing preferences for just one profile and edition.
class WrappedHistory {
  const WrappedHistory({required this.profileId, required this.year});

  final int profileId;
  final int year;

  String get _key => 'wrapped.$profileId.$year';

  bool dismissedIn(SharedPreferences prefs) =>
      prefs.getBool('$_key.dismissed') ?? false;

  Future<bool> get dismissed async =>
      dismissedIn(await SharedPreferences.getInstance());

  Future<bool> get watched async =>
      (await SharedPreferences.getInstance()).getBool('$_key.watched') ?? false;

  Future<void> dismiss() async {
    await (await SharedPreferences.getInstance())
        .setBool('$_key.dismissed', true);
  }

  Future<void> markWatched() async {
    await (await SharedPreferences.getInstance())
        .setBool('$_key.watched', true);
  }
}
