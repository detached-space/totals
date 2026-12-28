import 'dart:convert';
import 'dart:io';

import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

import '../support/odd_years.dart';

/// The extra facts in the long-film drawings. The category plates give values
/// but no dates, so those use a seeded permutation of the spending days.
WrappedYear longYear() {
  final base = sampleYear();
  final facts = jsonDecode(File('test/wrapped/fixtures/long_facts.json').readAsStringSync());
  Map<int, double> amounts(Map map) =>
      {for (final e in map.entries) int.parse(e.key): e.value.toDouble()};
  return WrappedYear(
      year: base.year,
      days: base.days,
      biggestDayTo: base.biggestDayTo,
      person: base.person,
      loans: base.loans,
      paydays: base.paydays,
      categories: [
        for (final c in facts['categories'])
          WrappedCategory(
              name: c['name'],
              paid: {for (final pair in c['paid']) pair[0] as int: pair[1].toDouble()},
              isRest: c['name'] == 'Other')
      ],
      places: [
        for (final p in facts['places'])
          WrappedPlace(
              name: p['name'],
              area: p['name'],
              latitude: p['latitude'],
              longitude: p['longitude'],
              paid: amounts(p['paid']))
      ],
      openedAt: {for (final e in (facts['openedAt'] as Map).entries) int.parse(e.key): e.value},
      people: [
        for (final p in facts['people']) WrappedPerson(name: p['name'], paid: amounts(p['paid']))
      ],
      bills: [
        for (final b in facts['bills'])
          WrappedBill(
              day: b['day'],
              birr: b['birr'].toDouble(),
              mine: b['mine'].toDouble(),
              others: Set<String>.from(b['others']))
      ],
      accounts: [
        for (final a in facts['accounts'])
          WrappedAccount(bank: a['bank'], days: List<int>.from(a['days']), fees: amounts(a['fees']))
      ],
      payGone: List<int>.from(facts['payGone']));
}

/// Deliberately awkward distributions, shared by the audit and contact sheet.
WrappedYear _roughBase(int n) {
  if (n == 0) return minimalYear();
  if (n == 1) return largeYear();
  if (n == 2) return fullYear();
  final days = <WrappedDay>[];
  final start = n == 5 ? DateTime(2028, 6, 4) : DateTime(2028);
  for (var i = 0;; i++) {
    final date = DateTime(2028, start.month, start.day + i);
    if (date.year != 2028) break;
    days.add(WrappedDay(
        date: date,
        spent: i == 0
            ? 13500
            : i == 89
                ? 6
                : 110.0 + (i * 29) % 2300));
  }
  final k = [3, 7, 7, 5, 3, 6, 4, 7][n], count = [3, 40, 14, 8, 3, 22, 40, 6][n];
  final weights = [
    for (var j = 0; j < k; j++)
      n == 3
          ? 1.0
          : n == 4 && j < 2
              ? 9.0
              : (k - j).toDouble()
  ];
  final total = weights.reduce((a, b) => a + b);
  const categories = [
    'ገበያ',
    'Rent',
    'Everyday household essentials and cleaning supplies',
    'ልብስ',
    'Books',
    'Rentals',
    'Airtime'
  ];
  return WrappedYear(year: 2028, days: days, categories: [
    for (var j = 0; j < k; j++)
      WrappedCategory(name: categories[j], paid: {
        for (var i = 0; i < days.length; i++)
          if (i % k == j) i: 10000 * weights[j] / total / ((days.length - j + k - 1) ~/ k)
      })
  ], places: [
    for (var j = 0; j < count; j++)
      WrappedPlace(
          name: j == 0
              ? 'የኔ ሱቅ'
              : j == 1
                  ? 'The little bookshop on the street behind the old school'
                  : 'Town ${j + 1}',
          area: 'Area $j',
          latitude: n == 3
              ? 0
              : n == 4
                  ? j * 50.0 - 42
                  : n == 5
                      ? 38 + j * .00002
                      : (j * 53 % 165) - 82.0,
          longitude: n == 3
              ? 0
              : n == 4
                  ? 179.93 - j * 169.0
                  : n == 5
                      ? 43.56
                      : (j * 97 % 350) - 175.0,
          paid: {
            for (var i = j; i < (n == 7 && j == 0 ? 300 : days.length); i += count)
              i: days[i].spent!,
            if (j == 0 && n == 7)
              for (var i = 0; i < 300; i++) i: days[i].spent!
            else if (j == 0)
              for (var i = 5; i < days.length; i += 11) i: days[i].spent!
          })
  ], openedAt: {
    for (var i = 0; i < days.length; i++)
      i: switch (n) {
        3 => 720,
        4 => 0,
        5 => 1080,
        6 => i * 23 % 1440,
        _ => 540 + i % 29,
      }
  });
}

WrappedYear roughYear(int n) {
  final y = _roughBase(n);
  if (n < 3) return y;
  final paydays = [for (final m in y.months) m.from];
  final days = [
    for (final (i, d) in y.days.indexed)
      WrappedDay(
          date: d.date,
          spent: d.spent,
          cameIn: paydays.contains(i) ? (n.isEven ? 27000 : 50000) : 0)
  ];
  final count = const [3, 5, 4, 3, 4, 5, 4, 5][n];
  final people = [
    for (var j = 0; j < count; j++)
      WrappedPerson(
          name: switch (n) {
            4 => const ['A', 'እዮብ', 'Wondemagegnehu', 'Al'][j],
            7 => const ['Wubnesh', 'ሀና', 'Abayneh', 'Kidist', 'Erejeb'][j],
            _ => const ['ሀና', 'Firstname with many letters', 'መሮን', 'Sam', 'Eyob'][j],
          },
          paid: {
            for (var i = 0;
                i <
                    (n == 3
                        ? 3
                        : n == 7
                            ? 366 - 65 * j
                            : 90 - j * 17);
                i++)
              (i * 19 + j) % days.length: 40.0 + (i + j) * 3
          })
  ];
  final bills = const [3, 60, 21, 8, 27, 36, 48, 60][n];
  final accounts = const [2, 8, 4, 2, 3, 5, 6, 8][n];
  final banks = <WrappedAccount>[];
  for (var j = 0; j < accounts; j++) {
    final length = n == 7
        ? days.length
        : j == 0
            ? days.length
            : j == accounts - 1 && accounts > 2
                ? 1
                : 90 ~/ j;
    final charge = n == 3
        ? (j == 0 ? 1 : 0)
        : n == 7
            ? length
            : (length + 2) ~/ 3;
    banks.add(WrappedAccount(
        bank: const [
          'CBE',
          'CBE',
          'አቢሲኒያ',
          'Bank of Abyssinia',
          'telebirr',
          'Dashen',
          'Awash',
          'Amole'
        ][j],
        ending: j < 2 ? '000${j + 1}' : null,
        days: [for (var i = 0; i < length; i++) i],
        fees: {for (var i = 0; i < charge; i++) i: n == 3 ? 50.0 : 1.0 + i % 23}));
  }
  return WrappedYear(
      year: y.year,
      days: days,
      people: people,
      categories: y.categories,
      places: y.places,
      openedAt: y.openedAt,
      paydays: paydays,
      payGone: n == 3 ? const [1, 1, 1, 1] : const [5, 12, 20, 29],
      accounts: banks,
      bills: [
        for (var i = 0; i < bills; i++)
          WrappedBill(
              day: i,
              birr: n == 4 ? 800 : 35.0 + (i * 81 % 1700),
              mine: 2,
              others: {for (var j = 0; j <= i % 8; j++) 'friend$j'})
      ]);
}

/// Move the same two payments to exercise a camera trip in either direction.
WrappedYear travelYear(int target) {
  final y = longYear(), small = y.smallestDay!;
  final days = [
    for (final (i, d) in y.days.indexed)
      WrappedDay(
          date: d.date,
          cameIn: d.cameIn,
          spent: y
              .days[i == small
                  ? target
                  : i == target
                      ? small
                      : i]
              .spent),
  ];
  return WrappedYear(year: y.year, days: days, categories: y.categories);
}
