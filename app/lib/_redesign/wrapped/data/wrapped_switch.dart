import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_season.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

/// The only remote input is public configuration, shared across all profiles.
class WrappedSwitch {
  const WrappedSwitch({this.on = true, this.hiddenScenes = const {}});

  final bool on;
  final Set<String> hiddenScenes;

  static final _uri =
      Uri.https('sms-parsing-visualizer.vercel.app', '/wrapped.json');
  static const _cache = 'wrapped.config';
  static const _checked = 'wrapped.checked';
  static Future<WrappedSwitch>? _pending;

  static WrappedSwitch cached(SharedPreferences prefs) =>
      _parse(prefs.getString(_cache)) ?? const WrappedSwitch();

  static WrappedSwitch? _parse(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map || json['on'] is! bool) return null;
      final hidden = json['hiddenScenes'] ?? const [];
      if (hidden is! List || hidden.any((s) => s is! String)) return null;
      return WrappedSwitch(
          on: json['on'], hiddenScenes: hidden.cast<String>().toSet());
    } on FormatException {
      return null;
    }
  }

  /// Concurrent Home and You loads share one request and the same decision.
  static Future<WrappedSwitch> load(WrappedSeason season,
      {http.Client? client}) {
    return _pending ??=
        _read(season, client).whenComplete(() => _pending = null);
  }

  static Future<String?> _fetch(http.Client client) async {
    final response = await client.send(http.Request('GET', _uri));
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      return null;
    }
    // Bound the bytes actually read, even for compressed or chunked replies.
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 4096) return null;
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  static Future<WrappedSwitch> _read(
      WrappedSeason season, http.Client? client) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = WrappedSwitch.cached(prefs);
    final date = season.today.toIso8601String().split('T').first;
    if (!season.showOnHome || prefs.getString(_checked) == date) return cached;

    // A missing file or an offline day must not trigger a retry at every open.
    await prefs.setString(_checked, date);
    final transport = client ?? http.Client();
    try {
      final body = await _fetch(transport).timeout(const Duration(seconds: 2));
      final answer = _parse(body);
      if (answer == null || body == null) return cached;
      await prefs.setString(_cache, body);
      return answer;
    } on Exception {
      return cached;
    } finally {
      if (client == null) transport.close();
    }
  }

  WrappedYear? apply(WrappedYear year) {
    if (!on) return null;
    if (hiddenScenes.isEmpty) return year;
    final hideIncome = hiddenScenes.contains('income');
    return WrappedYear(
      year: year.year,
      complete: year.complete,
      stillOwed: year.stillOwed,
      hideStayed: year.hideStayed || hiddenScenes.contains('stayed'),
      days: hideIncome
          ? [
              for (final d in year.days)
                WrappedDay(date: d.date, spent: d.spent)
            ]
          : year.days,
      person: hiddenScenes.contains('person') ? null : year.person,
      biggestDayTo:
          hiddenScenes.contains('biggestDay') ? null : year.biggestDayTo,
      loans: hiddenScenes.contains('loans') ? const [] : year.loans,
      paydays: hideIncome ? const [] : year.paydays,
      salaryByDay: hideIncome ? const {} : year.salaryByDay,
      hideSmallestDay:
          year.hideSmallestDay || hiddenScenes.contains('smallestDay'),
      categories:
          hiddenScenes.contains('categories') ? const [] : year.categories,
      places: hiddenScenes.contains('places') ? const [] : year.places,
      openedAt: hiddenScenes.contains('hour') ? const {} : year.openedAt,
      people: hiddenScenes.contains('people') ? const [] : year.people,
      bills: hiddenScenes.contains('shared') ? const [] : year.bills,
      accounts: hiddenScenes.contains('accounts')
          ? const []
          : hiddenScenes.contains('fees')
              ? [
                  for (final a in year.accounts)
                    WrappedAccount(bank: a.bank, ending: a.ending, days: a.days)
                ]
              : year.accounts,
      payGone:
          hideIncome || hiddenScenes.contains('pay') ? const [] : year.payGone,
    );
  }
}
