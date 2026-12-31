import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

/// The approved film's invented year, read from the Flutter test directory.
WrappedYear sampleYear() {
  final file = File('test/wrapped/fixtures/sample_year.json');
  final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final person = json['person'];
  final to = json['biggestDayTo'];
  return WrappedYear(
    year: json['year'],
    days: [
      for (final row in json['days'])
        WrappedDay(
          date: DateTime.parse(row['date']),
          spent: row['spent'].toDouble(),
          cameIn: row['cameIn'].toDouble(),
        ),
    ],
    biggestDayTo: WrappedRecipient(name: to['name'], gotAll: to['gotAll']),
    person: WrappedPerson(
      name: person['name'],
      paid: {
        for (final pair in (person['paid'] as Map).entries)
          int.parse(pair.key): pair.value.toDouble(),
      },
    ),
    loans: [
      for (final row in json['loans'])
        WrappedLoan(
          birr: row['birr'].toDouble(),
          lentOn: row['lentOn'],
          backOn: row['backOn'],
        ),
    ],
    paydays: List<int>.from(json['paydays']),
  );
}

Map<String, WrappedYear> oddYears() => {
      'full': fullYear(),
      'minimal': minimalYear(),
      'very large': largeYear(),
      'quiet January 1': _make(quietStart: true),
      '365 leaves': _make(everyDay: true),
      '20 leaves': _make(sparse: true, peak: 19, personDays: 8, loans: 2),
      'since June 4': _make(start: DateTime(2026, 6, 4)),
      'since October 20': _make(start: DateTime(2026, 10, 20)),
      'biggest in first week': _make(peak: 2),
      'biggest in tallest month': _make(peak: 250, amount: 45000),
      'empty month': _make(emptyMonth: 6),
      '600000': _make(amount: 600000),
      'ten times more': _make(scale: 10),
      'ten times less': _make(scale: .1),
      'open loan': _make(open: true),
      '2 loans': _make(loans: 2),
      '20 loans': _make(loans: 20),
      'weekly pay': _make(weekly: true),
      'more out than in': _make(income: 250),
      '8 days': _make(personDays: 8),
      '90 days': _make(personDays: 90),
      'one day for the person': _make(personDays: 1),
      'six weeks missing': _make(gap: true),
      'leap year': _make(start: DateTime(2028)),
      'long name': _make(name: 'Wondemagegnehu'),
      'so far': _make(preview: true),
      'untagged income': _make(tagged: false),
      for (final p in [false, true])
        for (final l in [false, true])
          for (final i in [false, true])
            [
              if (p) 'person',
              if (l) 'loans',
              if (i) 'income',
              if (!p && !l && !i) 'none'
            ].join(' + '): _make(
                personDays: p ? 38 : 0,
                loans: l ? 9 : 0,
                income: i ? 45000 : 0),
    };

WrappedYear randomYear(int seed) {
  final r = Random(seed);
  return _make(
    seed: seed,
    start: DateTime(2025 + r.nextInt(4), 1, 1 + r.nextInt(260)),
    personDays: r.nextBool() ? 8 + r.nextInt(83) : 0,
    loans: r.nextInt(21),
    income: r.nextBool() ? r.nextDouble() * 60000 : 0,
    weekly: r.nextBool(),
    tagged: r.nextBool(),
    open: r.nextBool(),
    scale: pow(10, r.nextInt(5) - 2).toDouble(),
    amount: 5000 + r.nextDouble() * 80000,
  );
}

WrappedYear _make({
  DateTime? start,
  int seed = 37,
  int? peak,
  int? emptyMonth,
  bool quietStart = false,
  bool everyDay = false,
  bool sparse = false,
  double amount = 12000,
  double scale = 1,
  int personDays = 38,
  String name = 'Hana',
  int loans = 9,
  bool open = false,
  bool weekly = false,
  double income = 45000,
  bool tagged = true,
  bool preview = false,
  bool gap = false,
}) {
  final first = start ?? DateTime(2026);
  final r = Random(seed);
  final year = first.year;
  final days = <WrappedDay>[];
  final pay = <int>[];
  final leaves = <int>[];
  for (var i = 0;; i++) {
    final date = DateTime(year, first.month, first.day + i);
    if (date.year != year) break;
    if ((preview && date.month > 8) || (gap && i >= 100 && i < 142)) {
      days.add(WrappedDay(date: date));
      continue;
    }
    final big = i == (peak ?? 18);
    final quiet =
        sparse ? i % 19 != 0 : !everyDay && i > 0 && r.nextInt(6) == 0;
    final spent = date.month == emptyMonth || (i == 0 && quietStart)
        ? 0.0
        : big
            ? amount
            : quiet
                ? 0.0
                : 120.0 + r.nextInt(1900);
    final payday = weekly ? i % 7 == 3 : date.day == 25;
    if (spent > 0 && !big) leaves.add(i);
    if (payday && income > 0) pay.add(i);
    days.add(WrappedDay(
      date: date,
      spent: spent * scale,
      cameIn: payday ? income * scale / (weekly ? 4 : 1) : 0,
    ));
  }
  personDays = min(personDays, leaves.length);
  int place(int i, int count) => leaves[i * leaves.length ~/ count];
  return WrappedYear(
    year: year,
    days: days,
    complete: !preview,
    biggestDayTo:
        personDays == 0 ? null : WrappedRecipient(name: 'Dawit', gotAll: !open),
    person: personDays == 0
        ? null
        : WrappedPerson(name: name, paid: {
            for (var i = 0; i < personDays; i++)
              place(i, personDays): days[place(i, personDays)].spent! * .4,
          }),
    loans: [
      for (var i = 0; i < loans; i++)
        WrappedLoan(
          lentOn: place(i, loans),
          birr: days[place(i, loans)].spent! * .5,
          backOn: open && i == loans - 1
              ? null
              : days.lastIndexWhere(
                  (d) => d.isKnown, min(days.length - 1, place(i, loans) + 7)),
        ),
    ],
    paydays: tagged && pay.map((i) => days[i].date.month).toSet().length >= 3
        ? pay
        : const [],
  );
}

/// A film with every optional scene, including both account scenes.
WrappedYear fullYear() => _longYear();

/// Exactly twenty leaves, fifteen message times, three people and three bills.
WrappedYear minimalYear() => _longYear(minimal: true);

/// Deliberately crowded, including more areas than the usual map and long labels.
WrappedYear largeYear() => _longYear(large: true);

WrappedYear _longYear({bool minimal = false, bool large = false}) {
  final start = minimal ? DateTime(2026, 10, 20) : DateTime(2026);
  final days = <WrappedDay>[];
  final leaves = <int>[];
  final paydays = <int>[];
  for (var i = 0;; i++) {
    final date = DateTime(2026, start.month, start.day + i);
    if (date.year != 2026) break;
    final leaf = !minimal || (i % 3 == 0 && i < 60);
    if (leaf) leaves.add(i);
    final payday = minimal ? i % 30 == 0 : date.day == 1;
    if (payday) paydays.add(i);
    days.add(WrappedDay(
      date: date,
      spent: !leaf
          ? 0
          : i == 0
              ? (minimal ? 2500 : 25000)
              : (minimal ? 100 : 1000),
      cameIn: payday ? (minimal ? 800 : 36000) : 0,
    ));
  }

  final labels = [
    if (large) 'Groceries and everyday household essentials' else 'Groceries',
    'Rent',
    'Transport',
    'Books',
    'Clothes',
    'ጤና',
    'Other',
  ];
  final weights = minimal
      ? [50, 30, 20]
      : large
          ? [994, 1, 1, 1, 1, 1, 1]
          : [35, 25, 14, 10, 7, 5, 4];
  final categories = [
    for (final (i, weight) in weights.indexed)
      WrappedCategory(
        name: labels[i],
        isRest: i == 6,
        paid: {
          for (final day in leaves)
            day: days[day].spent! * weight / (large ? 1000 : 100),
        },
      ),
  ];

  const areas = ['Bole', 'Yeka', 'Hawassa', 'Dire Dawa', 'Bishoftu'];
  final count = minimal
      ? 3
      : large
          ? 40
          : 14;
  final places = [
    for (var i = 0; i < count; i++)
      WrappedPlace(
        name: large && i == 0
            ? 'The little bakery at the far end of the road to the station'
            : i == 1
                ? 'የሐና ቤት'
                : 'Corner ${i + 1}',
        area: areas[i % areas.length],
        latitude: 8.98 + (i ~/ 8) * .033,
        longitude: 38.76 + (i % 8) * .025,
        paid: {
          for (var j = i; j < leaves.length; j += count)
            leaves[j]: days[leaves[j]].spent!,
        },
      ),
  ];

  final names = large
      ? ['Wondemagegnehu', 'ሰላማዊት', 'Alemtsehay', 'አበበ', 'Dawit']
      : ['Hana', 'Selam', 'Bini', 'Dawit', 'Meron'];
  final visits = minimal
      ? [3, 3, 3]
      : large
          ? [90, 90, 90, 90, 90]
          : [38, 27, 19, 11, 5];
  final people = [
    for (final (i, n) in visits.indexed)
      WrappedPerson(name: names[i], paid: {
        for (var j = 0; j < n; j++)
          leaves[1 + j * (leaves.length - 1) ~/ n]: 15.0 - i,
      }),
  ];

  final nBills = minimal
      ? 3
      : large
          ? 60
          : 23;
  final nAccounts = minimal
      ? 2
      : large
          ? 8
          : 4;
  final banks = [
    'CBE',
    'CBE',
    'telebirr',
    'Dashen',
    'Awash',
    'BOA',
    'Enat',
    'Amole'
  ];
  return WrappedYear(
    year: 2026,
    days: days,
    categories: categories,
    places: places,
    openedAt: {
      for (final (i, day) in leaves.take(minimal ? 15 : 365).indexed)
        day: (i * 19 + 1030) % 1440,
    },
    person: minimal ? null : people.first,
    people: people,
    bills: [
      for (var i = 0; i < nBills; i++)
        WrappedBill(
          day: leaves[i * leaves.length ~/ nBills],
          birr: 100.0 * (2 + i % (large ? 8 : 4)),
          mine: 100,
          others: {
            for (var j = 0; j <= i % (large ? 8 : 4); j++)
              'friend${(i + j) % (large ? 16 : 6)}',
          },
        ),
    ],
    accounts: [
      for (var i = 0; i < nAccounts; i++)
        WrappedAccount(
          bank: banks[i],
          ending: i < 2 ? ['0943', '8901'][i] : null,
          days: [
            for (var j = 0;
                j < (minimal && i == 1 ? 3 : leaves.length - 3 * i);
                j++)
              leaves[j],
          ],
          fees: {leaves[i]: minimal ? 25 : 310},
        ),
    ],
    loans: minimal
        ? const []
        : const [
            WrappedLoan(birr: 300, lentOn: 13, backOn: 39),
            WrappedLoan(birr: 450, lentOn: 192, backOn: 237),
          ],
    paydays: paydays,
    payGone: minimal ? const [1, 3, 4, 6] : const [5, 9, 14, 18],
  );
}
