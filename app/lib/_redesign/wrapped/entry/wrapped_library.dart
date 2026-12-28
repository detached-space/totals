import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/repositories/profile_repository.dart';

import '../data/wrapped_home.dart';
import '../data/wrapped_season.dart';
import '../data/wrapped_story_source.dart';
import '../data/wrapped_switch.dart';
import '../data/wrapped_year.dart';
import '../film/wrapped_film.dart';
import '../sound/wrapped_audio.dart';
import 'wrapped_covers.dart';
import 'wrapped_thumbnail.dart';

/// Only materialize the thumbnail data when its stamp has changed.
typedef WrappedCoverSource = ({
  int stamp,
  Future<WrappedYear?> Function() load
});

/// Both tabs share availability and one check for each profile and year.
class WrappedLibrary {
  WrappedLibrary({
    required this.source,
    required this.prepare,
    required this.profile,
    required this.season,
    bool refreshOnOpen = true,
    this.soundtrack = prepareAudio,
    this.settings,
    this.home,
    this.payments,
    this.version,
    WrappedCovers? covers,
  })  : assert(refreshOnOpen, 'Opening always reads a fresh year.'),
        covers = covers ?? WrappedCovers();

  final WrappedStorySource source;
  final PrepareWrappedFilm prepare;
  final Future<int?> Function() profile;
  final WrappedSeason season;
  final PrepareAudio soundtrack;
  final WrappedCovers covers;
  final WrappedHome? Function()? home;
  final Future<WrappedCoverSource> Function(int profile, int year)? payments;
  final int? Function()? version;
  final Future<WrappedSwitch> Function(WrappedSeason)? settings;
  final enabled = ValueNotifier(true);
  bool opening = false;
  Future<void>? _access;
  SharedPreferences? _prefs;

  // Start the disk read alongside Home's load. No network or film work here.
  Future<void> preload() async {
    if (!season.showOnHome) return;
    final prefs = _prefs = await SharedPreferences.getInstance();
    final id = ProfileRepository.activeProfileIn(prefs);
    if (id == null ||
        season.history(id).dismissedIn(prefs) ||
        !WrappedSwitch.cached(prefs).on) {
      return;
    }
    await covers.slot(id, season.year).restore();
  }

  WrappedHome? _summary(int id, int year) {
    final summary = home?.call();
    return summary != null && summary.matches(id, year, season.today)
        ? summary
        : null;
  }

  bool? eligible(int id, int year) => _summary(id, year)?.available;

  bool matchesProfile(WrappedCoverSlot slot) {
    final prefs = _prefs;
    return home == null ||
        prefs == null ||
        ProfileRepository.activeProfileIn(prefs) == slot.profile;
  }

  /// The initial layout can already show an eligible card while the image
  /// decodes. Always read the live profile and dismissal from the local cache.
  WrappedCoverSlot? initialSlot(int year, {required bool onHome}) {
    final prefs = _prefs;
    if (prefs == null ||
        !enabled.value ||
        !season.canOpen(year) ||
        !WrappedSwitch.cached(prefs).on) {
      return null;
    }
    final id = ProfileRepository.activeProfileIn(prefs);
    if (id == null ||
        (onHome &&
            (!season.showOnHome ||
                year != season.year ||
                season.history(id).dismissedIn(prefs)))) {
      return null;
    }
    final slot = covers.slot(id, year);
    return (eligible(id, year) ?? (slot.value != null)) ? slot : null;
  }

  // Honour yesterday's off switch before showing a saved picture, without
  // putting today's network request on the path to Home.
  Future<void> access() => _access ??= _accessOnce();

  Future<void> _accessOnce() async {
    if (settings == null) return;
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    enabled.value = WrappedSwitch.cached(prefs).on;
    settings!(season).then((config) => enabled.value = config.on).ignore();
  }

  int? get currentVersion => version == null ? 1 : version!();

  // A running preview gains a day even when no payment has arrived.
  int _day(int year) => season.preview && year == season.today.year
      ? season.today.month * 100 + season.today.day
      : 0;

  bool needsCheck(WrappedCoverSlot slot) {
    final version = currentVersion;
    if (!enabled.value || !slot.valid || version == null) return false;
    final day = _day(slot.year);
    if (slot.checked == (version, day)) return false;
    if (slot.refreshedDay != day) return true;
    // Throttle artwork changes, but never a loss or recovery of eligibility.
    final available = eligible(slot.profile, slot.year);
    return available != null && available != (slot.value != null);
  }

  Future<void> check(WrappedCoverSlot slot, bool Function() active) async {
    if (!needsCheck(slot)) return;
    final previous = slot.checking;
    if (previous != null) {
      await previous;
      if (!active() || !needsCheck(slot)) return;
      return check(slot, active);
    }
    final pending = _check(slot, active);
    slot.checking = pending;
    try {
      await pending;
    } finally {
      slot.checking = null;
    }
  }

  Future<void> _check(WrappedCoverSlot slot, bool Function() active) async {
    final before = currentVersion!;
    final day = _day(slot.year);
    final loaded = home?.call();
    if (loaded != null && loaded.profile != slot.profile) return;
    bool current() =>
        active() && slot.valid && enabled.value && currentVersion == before;
    final summary = loaded != null &&
            loaded.deferredDates.isEmpty &&
            loaded.matches(slot.profile, slot.year, season.today)
        ? loaded
        : null;
    final fallback =
        summary == null ? await payments?.call(slot.profile, slot.year) : null;
    final prefs = _prefs;
    final hideIncome = prefs != null &&
        WrappedSwitch.cached(prefs).hiddenScenes.contains('income');
    final token = (summary?.stamp ?? fallback?.stamp ?? before) ^
        (day << 48) ^
        (hideIncome ? 1 << 47 : 0);
    if (!current() || await profile() != slot.profile || !current()) return;
    if (slot.stamp != token) {
      final year = summary != null
          ? summary.cover
          : await (fallback?.load() ?? source.load(slot.year));
      if (!current()) return;
      final image = year == null
          ? null
          : await wrappedThumbnail(year, showIncome: !hideIncome);
      if (await profile() != slot.profile || !current()) {
        image?.dispose();
        return;
      }
      if (slot.value != null) slot.refreshedDay = day;
      await slot.replace(image, token);
    }
    slot.checked = (before, day);
  }

  // A map label or a shared bill can change without a new payment.
  Future<WrappedYear?> open(WrappedCoverSlot slot) async {
    if (!enabled.value || !slot.valid || await profile() != slot.profile) {
      throw StateError('Profile changed');
    }
    final year =
        await source.load(slot.year).timeout(const Duration(seconds: 30));
    if (await profile() != slot.profile || !slot.valid || !enabled.value) {
      throw StateError('Profile changed');
    }
    if (year == null) await slot.replace(null, slot.stamp ?? 0);
    return year;
  }
}
