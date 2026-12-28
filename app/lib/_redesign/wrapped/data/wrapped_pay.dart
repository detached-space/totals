part of 'wrapped_year_builder.dart';

// Stop at the first unknown day. Spending after a gap cannot date a milestone
// which might already have passed while the phone had no messages.
List<int> _payGone(List<_Day> days, int first, List<int> paydays, int through) {
  if (paydays.length < 3) return const [];
  final reached = List.generate(4, (_) => <int>[]);
  for (var i = 0; i < paydays.length; i++) {
    final start = first + paydays[i];
    final end = i + 1 == paydays.length ? through + 1 : first + paydays[i + 1];
    final eighth = days[start].salary / 8;
    var spent = 0.0;
    var part = 0;
    for (var d = start; d < end && part < 4 && !days[d].unknown; d++) {
      spent += days[d].spent;
      while (part < 4 && spent + 1e-8 >= eighth * (part + 1)) {
        reached[part++].add(d - start + 1);
      }
    }
  }
  if (reached.last.length * 3 < paydays.length * 2) return const [];
  return reached.map((values) {
    values.sort();
    final middle = values.length ~/ 2;
    return ((values[(values.length - 1) ~/ 2] + values[middle]) / 2).round();
  }).toList();
}
