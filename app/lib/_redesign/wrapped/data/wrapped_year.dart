/// One person's year, worked out on the phone each time the film opens.
///
/// Nothing in here is stored: a corrected transaction corrects the film.
/// Payment totals are in birr, rounded to cents per payment. Totals, counts and
/// months come from the lists of days, people and loans. An empty list means
/// there is too little evidence to show its scene.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'wrapped_peak.dart';

/// The year as the film tells it.
class WrappedYear {
  WrappedYear({
    required this.year,
    required this.days,
    this.biggestDayTo,
    this.person,
    this.loans = const [],
    this.paydays = const [],
    this.salaryByDay = const {},
    this.stillOwed = 0,
    this.complete = true,
    this.categories = const [],
    this.places = const [],
    this.openedAt = const {},
    this.people = const [],
    this.bills = const [],
    this.accounts = const [],
    this.payGone = const [],
    this.hideSmallestDay = false,
    this.hideStayed = false,
  })  : assert(days.isNotEmpty),
        assert(days.last.date.month == 12 && days.last.date.day == 31);

  /// The Gregorian year, for example 2026.
  final int year;

  /// One entry per calendar day, without gaps, from the first day Totals knows
  /// anything about until 31 December.
  final List<WrappedDay> days;

  /// Who got the money on the biggest day; null when nobody can be named.
  final WrappedRecipient? biggestDayTo;

  /// The person paid on the most days; null leaves the scene out.
  final WrappedPerson? person;

  /// Money lent to a named person this year, oldest first.
  final List<WrappedLoan> loans;

  /// Places in [days] on which a tagged salary came in, in order.
  final List<int> paydays;

  /// The salary share of each payday, including nearby instalments.
  final Map<int, double> salaryByDay;

  /// Borrowed this year and not paid back by its end. It is part of [cameIn],
  /// as in the Money tab, but it cannot be said to have stayed.
  final double stillOwed;

  /// False while the year is still running (previews before 1 January).
  final bool complete;

  /// What the money was for: named categories, the largest first, and the rest
  /// at the end. Together they are [spent].
  final List<WrappedCategory> categories;

  /// Where payments were made, in the order of the first visit.
  final List<WrappedPlace> places;

  /// First recorded map visit when the map misses over a month of the year.
  late final DateTime? mappedSince = () {
    int? first;
    for (final place in places) {
      for (final day in place.paid.keys) {
        if (first == null || day < first) first = day;
      }
    }
    if (first == null) return null;
    final date = days[first].date;
    return date.isAfter(DateTime(year, 1, 31)) ? date : null;
  }();

  /// When a leaf opened: place in [days] to the minute of the day at which its
  /// largest payment was made. A day without a known time is missing.
  final Map<int, int> openedAt;

  /// The busiest two clock hours, start inclusive and end exclusive, local time.
  /// A window can wrap around midnight. Empty scenes have no peak.
  late final _peak = wrappedPeak(openedAt.values);
  int get peakFromHour => _peak.from;
  int get peakToHour => peakLeaves == 0 ? 0 : (_peak.from + 2) % 24;
  int get peakLeaves => _peak.count;

  /// The people paid on the most days, at most five, [person] first.
  final List<WrappedPerson> people;

  /// Bills shared with others in which this person had a part, oldest first.
  final List<WrappedBill> bills;

  /// The person's own accounts, the one used on the most days first.
  final List<WrappedAccount> accounts;

  /// How a usual payday was spent. Entry k is the day, counted from 1 on
  /// payday, on which k + 1 eighths of the pay were gone. Four entries, up to
  /// the half, or none.
  final List<int> payGone;

  late final int leaves = days.where((d) => (d.spent ?? 0) > 0).length;
  late final int quietDays = days.where((d) => d.spent == 0).length;
  late final double spent = days.fold(0, (sum, d) => sum + (d.spent ?? 0));
  late final double cameIn = days.fold(0, (sum, d) => sum + d.cameIn);
  double get stayed => cameIn - spent - stillOwed;

  /// A missing loan ledger cannot establish that incoming money was kept.
  final bool hideStayed;
  bool get hasStayed =>
      !hideStayed && stayed > 0 && stayed + 1e-8 >= cameIn * .01;

  /// Whether the days start on 1 January.
  bool get isWholeYear =>
      days.first.date.month == 1 && days.first.date.day == 1;

  /// Place in [days] of the day with the most spending, the earlier on a tie.
  /// Null only when nothing was spent at all.
  late final int? biggestDay = () {
    int? best;
    for (var i = 0; i < days.length; i++) {
      final spent = days[i].spent ?? 0;
      if (spent > 0 && (best == null || spent > days[best].spent!)) best = i;
    }
    return best;
  }();

  /// Unlike the optional lists, this scene cannot be hidden by clearing data.
  final bool hideSmallestDay;

  /// The least spending day of at least one birr, earlier on a tie.
  late final int? smallestDay = () {
    if (hideSmallestDay) return null;
    int? best;
    for (var i = 0; i < days.length; i++) {
      final spent = days[i].spent ?? 0;
      if (spent >= 1 && (best == null || spent < days[best].spent!)) best = i;
    }
    return best;
  }();

  /// What the banks kept in the whole year; 0 when they do not tell enough.
  late final double fees = accounts.fold(0, (sum, a) => sum + a.fee);

  /// How many different people shared a bill with this person.
  late final int billFriends = {for (final b in bills) ...b.others}.length;

  /// The months the days reach into, in order.
  late final List<WrappedMonth> months = () {
    final out = <WrappedMonth>[];
    for (var i = 0; i < days.length; i++) {
      final day = days[i];
      if (out.isEmpty || out.last.month != day.date.month) {
        out.add(WrappedMonth(month: day.date.month, from: i, to: i, spent: 0));
      }
      out.last = WrappedMonth(
        month: out.last.month,
        from: out.last.from,
        to: i,
        spent: out.last.spent + (day.spent ?? 0),
      );
    }
    return out;
  }();

  int get loansBack => loans.where((l) => l.isBack).length;

  /// The same year when no bank said a name. Places lose the names this person
  /// gave them and go back to their area.
  @visibleForTesting
  WrappedYear withoutNames() => WrappedYear(
        year: year,
        days: days,
        loans: loans,
        paydays: paydays,
        salaryByDay: salaryByDay,
        stillOwed: stillOwed,
        complete: complete,
        categories: categories,
        places: WrappedPlace.byArea(places),
        openedAt: openedAt,
        bills: bills,
        accounts: accounts,
        payGone: payGone,
        hideSmallestDay: hideSmallestDay,
        hideStayed: hideStayed,
      );
}

/// One day: a leaf, a quiet dot, or a day nobody can say anything about.
class WrappedDay {
  const WrappedDay({required this.date, this.spent, this.cameIn = 0});

  /// Midnight, local time.
  final DateTime date;

  /// 0 is a quiet day. Null means that Totals cannot know: the phone has no
  /// messages from that time, or the day has not happened yet.
  final double? spent;

  final double cameIn;

  bool get isKnown => spent != null;
}

/// The place and the sum of one month in [WrappedYear.days].
class WrappedMonth {
  const WrappedMonth({
    required this.month,
    required this.from,
    required this.to,
    required this.spent,
  });

  /// 1 to 12.
  final int month;

  /// First and last place in [WrappedYear.days], both included.
  final int from;
  final int to;
  final double spent;
}

class WrappedRecipient {
  const WrappedRecipient({required this.name, this.gotAll = true});

  /// First name, written like a name: "Dawit".
  final String name;

  /// False: the film says "mostly to Dawit".
  final bool gotAll;
}

class WrappedPerson {
  const WrappedPerson({required this.name, required this.paid});

  /// First name, written like a name: "Hana".
  final String name;

  /// Place in [WrappedYear.days] to what this person got that day.
  final Map<int, double> paid;

  double get total => paid.values.fold(0, (sum, v) => sum + v);
}

class WrappedLoan {
  const WrappedLoan({required this.birr, required this.lentOn, this.backOn});

  final double birr;

  /// Place in [WrappedYear.days].
  final int lentOn;

  /// Place in [WrappedYear.days]; null when it is not fully back yet, or came
  /// back after the year.
  final int? backOn;

  bool get isBack => backOn != null;
}

/// One branch of the year: what was spent on one thing.
class WrappedCategory {
  const WrappedCategory({
    required this.name,
    required this.paid,
    this.isRest = false,
  });

  /// As the app shows it: "Groceries".
  final String name;

  /// Place in [WrappedYear.days] to what went there that day.
  final Map<int, double> paid;

  /// Everything small, "Misc" and unfiled in one. It never makes a headline.
  final bool isRest;

  double get total => paid.values.fold(0, (sum, v) => sum + v);
}

/// All payments made at one named spot, or in one part of town.
class WrappedPlace {
  const WrappedPlace({
    required this.name,
    required this.area,
    required this.latitude,
    required this.longitude,
    required this.paid,
  });

  /// The name this person gave it on the map, otherwise [area].
  final String name;

  /// The part of town or the city: "Bole", "Hawassa".
  final String area;

  /// The middle of the payments.
  final double latitude;
  final double longitude;

  /// Place in [WrappedYear.days] to what was paid there that day.
  final Map<int, double> paid;

  /// Joins the places of one area and keeps the order of the first visit.
  static List<WrappedPlace> byArea(List<WrappedPlace> places) {
    final areas = <String, List<WrappedPlace>>{};
    for (final p in places) {
      (areas[p.area] ??= []).add(p);
    }
    if (areas.length < 3) return const [];
    return [
      for (final MapEntry(key: area, value: spots) in areas.entries)
        () {
          final paid = <int, double>{};
          var weight = 0, latitude = 0.0, longitude = 0.0;
          for (final p in spots) {
            p.paid.forEach((day, birr) =>
                paid.update(day, (sum) => sum + birr, ifAbsent: () => birr));
            weight += p.paid.length;
            latitude += p.latitude * p.paid.length;
            longitude += p.longitude * p.paid.length;
          }
          return WrappedPlace(
            name: area,
            area: area,
            latitude: latitude / weight,
            longitude: longitude / weight,
            paid: paid,
          );
        }(),
    ];
  }
}

/// One bill that was split. Very large groups use a simplified clover.
class WrappedBill {
  const WrappedBill({
    required this.day,
    required this.birr,
    required this.mine,
    required this.others,
  });

  /// Days from the first bank record in the story. Earlier bills are negative.
  final int day;

  /// The whole bill, and this person's part of it.
  final double birr;
  final double mine;

  /// One opaque key for each of the others. For counting only, never shown.
  final Set<String> others;

  int get people => others.length + 1;
}

class WrappedAccount {
  const WrappedAccount({
    required this.bank,
    this.ending,
    required this.days,
    this.fees = const {},
  });

  /// As the app writes it: "CBE", "telebirr".
  final String bank;

  /// The last digits, only when another account is at the same bank. It is
  /// hidden together with the amounts.
  final String? ending;

  /// Places in [WrappedYear.days] on which money moved on it, in order.
  final List<int> days;

  /// Place in [WrappedYear.days] to the service charge and VAT of that day.
  /// Empty for every account when the messages of this person's banks do not
  /// tell it for nearly all payments.
  final Map<int, double> fees;

  double get fee => fees.values.fold(0, (sum, v) => sum + v);
}
