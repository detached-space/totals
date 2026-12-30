import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';

import 'long_year.dart';

const giantValues = [
  ('Rent', 300000),
  ('Groceries', 61800),
  ('Transport', 29300),
  ('Airtime', 9400),
  ('Other', 27300)
];

/// Five times of the day that are nearly as busy as the busiest, two of them
/// twelve hours apart.
WrappedYear crowdedDay() {
  final sample = longYear();
  final dates = sample.openedAt.keys.toList();
  const hours = [7, 7, 11, 11, 15, 15, 19, 19, 23, 23, 19];
  return WrappedYear(
      year: sample.year,
      days: sample.days,
      openedAt: {for (final (i, d) in dates.indexed) d: hours[i % hours.length] * 60 + i % 60});
}

/// The plates specify the counts at the busiest hour, not the dates.
/// Put the remaining days evenly in the other 22 hours.
WrappedYear plateYear(int hour, int peak, {bool other = false}) {
  final sample = longYear();
  final dates = sample.openedAt.keys.toList();
  final start = (hour + 23) % 24;
  final opened = {
    for (final (i, d) in dates.indexed)
      d: (start * 60 +
              (i < peak ? i * 120 ~/ peak : 120 + (i - peak) * 1320 ~/ (dates.length - peak))) %
          1440
  };
  Map<int, double> visits(int n, double amount) => {for (final d in dates.take(n)) d: amount / n};
  final people = [
    for (final (name, n) in [
      ('Abayneh', 74),
      ('Wubnesh', 58),
      ('Aiman', 45),
      ('Kidist', 41),
      ('Erejeb', 36)
    ])
      WrappedPerson(name: name, paid: visits(n, 200717 / 5))
  ];
  return WrappedYear(
      year: sample.year,
      days: sample.days,
      openedAt: opened,
      people: other ? people : sample.people,
      places: other
          ? [
              for (final (name, n) in [
                ('Bole', 140),
                ('Home', 96),
                ('Kirkos', 38),
                ('Arada', 51),
                ('Adama', 6),
                ('Yeka', 9)
              ])
                WrappedPlace(
                    name: name, area: name, latitude: 0, longitude: 0, paid: visits(n, 1000))
            ]
          : sample.places,
      categories: other
          ? [
              for (final (name, n) in giantValues)
                WrappedCategory(name: name, paid: visits(22, n.toDouble()), isRest: name == 'Other')
            ]
          : sample.categories);
}
