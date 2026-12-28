import 'dart:math';

import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

const profiles = [
  'Phone payments',
  'Cash and rent',
  'Campus',
  'Produce stall',
  'Since June',
  'Moving house',
  'Weekends',
  'Holiday trade'
];
const people = [
  'Abebe',
  'Eyob',
  'Tigist',
  'Kidus',
  'Bethlehem',
  'Yordanos',
  'Girma',
  'Bekele',
  'Hiwot',
  'Mikiyas'
];

// Eight spending patterns crossed with all eight combinations of scenes.
WrappedYear household(int seed) {
  final kind = seed ~/ 8, route = seed % 8, random = Random(seed + 29231);
  final year = seed % 5 == 3 ? 2028 : 2026;
  final start = kind == 4
      ? DateTime(year, 6, 4)
      : kind == 2
          ? DateTime(year, 9, 1)
          : DateTime(year);
  final salary = kind != 3 && kind != 7 && kind != 1;
  final days = <WrappedDay>[], spending = <int>[], pay = <int>[];
  var inTransit = 0.0;
  for (var i = 0;; i++) {
    final d = DateTime(year, start.month, start.day + i);
    if (d.year != year) break;
    final weekend = d.weekday >= 6, rent = d.day == 1;
    final feast = (d.month == 1 && (d.day == 7 || d.day == 19)) ||
        (d.month == 9 && (d.day == 11 || d.day == 27));
    if ((route == 3 && d.month == 12 && d.day > 15) ||
        (kind == 5 && route.isEven && d.month == 5)) {
      days.add(WrappedDay(date: d));
      continue;
    }
    final p = switch (kind) {
      0 => route.isEven ? 1.0 : .972,
      1 => .052,
      2 => weekend ? .28 : .73,
      3 => weekend ? .99 : .83,
      4 => .78,
      5 => .62,
      6 => weekend ? .98 : .12,
      _ => feast ? 1.0 : .39
    };
    final active = random.nextDouble() < p || i == 0 || rent || feast;
    final base = [670, 550, 160, 2850, 410, 920, 570, 1380][kind];
    var spent = active ? (25 + random.nextInt(2 * base)).toDouble() : 0.0;
    if (rent && kind != 2 && kind != 3) spent += 4000 + random.nextInt(4000);
    if (feast) spent += base * (kind == 7 ? 24 : 6);
    if (kind == 5 && d.month == 7 && d.day >= 29) {
      final transfer = 159000.0 + random.nextInt(24000);
      spent += transfer;
      inTransit += transfer;
    }
    if (kind == 0 && i == route) spent = 94000;
    if (kind == 3 && i == 364) spent = 60800;
    if (kind == 6 && route == 1) spent = weekend || i == 0 ? 250 : 0;
    if (spent > 0) spending.add(i);
    final weekly = kind == 2 || kind == 6;
    final payday = weekly ? d.weekday == 5 : d.day == 25;
    var income = 0.0;
    if (route & 1 != 0) {
      if (salary && payday) {
        pay.add(i);
        income = weekly ? (kind == 2 ? 1150 : 5600) : 38500;
      } else if (kind == 1 && d.day == 4) {
        income = 12600;
      } else if (!salary && active && kind != 1) {
        income = (base + random.nextInt(3 * base)).toDouble();
      }
    }
    // The transfer left the old account in July and landed in August.
    if (route.isOdd && inTransit > 0 && d.month == 8 && d.day == 1) income += inTransit;
    days.add(WrappedDay(date: d, spent: spent, cameIn: income));
  }
  final n = min(spending.length, [90, 1, 10, 38, 28, 21, 34, 12][kind]);
  final recipient = people[(seed + kind) % people.length];
  final lent = kind == 3
      ? 20
      : kind == 1
          ? 2
          : 3 + random.nextInt(7);
  final choices = [...spending]..shuffle(random);
  final places = (kind == 3 ? spending.skip(22) : choices).take(lent).toList()..sort();
  return WrappedYear(
      year: year,
      days: days,
      complete: route != 3,
      person: route & 4 == 0
          ? null
          : WrappedPerson(name: recipient, paid: {
              for (final i in (choices.take(n).toList()..sort())) i: days[i].spent! * .53,
            }),
      biggestDayTo: route & 4 == 0 ? null : WrappedRecipient(name: 'Selam', gotAll: route.isOdd),
      loans: [
        if (route & 2 != 0)
          for (final (j, i) in places.indexed)
            WrappedLoan(
                birr: days[i].spent! * .35,
                lentOn: i,
                backOn: j != 0 && (j % 4 == 1 || i + 7 >= days.length)
                    ? null
                    : min(days.length - 1, i + 7)),
      ],
      paydays: pay);
}
