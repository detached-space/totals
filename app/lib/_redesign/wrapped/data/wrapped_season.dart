import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

/// Which year the two doors into Wrapped show, in local time.
class WrappedSeason {
  WrappedSeason({required DateTime today, this.preview = false})
      : today = today.toLocal();

  /// The first film there is.
  static const first = 2026;

  /// The film this version of the app brings along: it is there from the
  /// update on, whatever the date. Raise it with the next yearly update;
  /// without one, a year still opens as soon as it is over.
  static const edition = 2026;

  final DateTime today;
  final bool preview;

  int get year => preview && today.month > 2
      ? today.year
      : math.max(edition, today.year - 1);

  bool canOpen(int filmYear) => filmYear >= first && filmYear <= year;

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
