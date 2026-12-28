import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/profile_repository.dart';

import '../data/wrapped_season.dart';
import '../data/wrapped_switch.dart';
import '../data/wrapped_year_source.dart';
import '../film/film.dart';
import '../sound/wrapped_audio.dart';
import 'wrapped_covers.dart';
import 'wrapped_door.dart';
import 'wrapped_payments.dart';
import 'wrapped_preview.dart';

final _libraries = Expando<WrappedLibrary>();

/// Connects both tabs to the active profile and the local calendar.
class WrappedEntry extends StatefulWidget {
  const WrappedEntry({super.key, this.home = false, this.now = DateTime.now});
  final bool home;
  final DateTime Function() now;

  static Future<void> preload(TransactionProvider provider) =>
      _library(provider, DateTime.now).preload();

  static WrappedLibrary _library(
      TransactionProvider provider, DateTime Function() now) {
    final date = DateUtils.dateOnly(now());
    final current = _libraries[provider];
    if (current != null && current.season.today == date) return current;
    final preview = wrappedPreview();
    final next = WrappedLibrary(
      source: WrappedYearSource(provider, preview: preview, now: now),
      prepare: prepareWrappedFilm,
      profile: ProfileRepository().getActiveProfileId,
      season: WrappedSeason(today: date, preview: preview),
      settings: WrappedSwitch.load,
      covers: WrappedCovers.shared,
      version: () => provider.hasCompleteTotals ? provider.dataVersion : null,
      home: () => provider.wrappedHome,
      payments: (id, year) async {
        final calendar = await wrappedPayments(provider, id, year, date);
        return (stamp: calendar.stamp, load: () async => calendar.cover);
      },
    );
    _libraries[provider] = next;
    return next;
  }

  @override
  State<WrappedEntry> createState() => _WrappedEntryState();
}

class _WrappedEntryState extends State<WrappedEntry>
    with WidgetsBindingObserver {
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    registerWrappedLicenses();
    WidgetsBinding.instance.addObserver(this);
    _scheduleMidnight();
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = widget.now();
    _midnight =
        Timer(DateTime(now.year, now.month, now.day + 1).difference(now), () {
      _scheduleMidnight();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _scheduleMidnight();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.read<TransactionProvider>();
    final version = context.select<TransactionProvider, (int, bool)>(
        (p) => (p.dataVersion, p.isLoading));
    final library = context.read<WrappedLibrary?>() ??
        WrappedEntry._library(provider, widget.now);
    final season = library.season;
    return Column(children: [
      for (var year = season.year; year >= 2026; year--)
        if (!widget.home || (season.showOnHome && year == season.year))
          WrappedDoor(
              key: ValueKey(year),
              library: library,
              version: version,
              home: widget.home,
              year: year),
    ]);
  }
}
