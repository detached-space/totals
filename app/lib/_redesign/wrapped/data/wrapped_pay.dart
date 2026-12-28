part of 'wrapped_year_builder.dart';

/// Match Money's salary filter. Older unsplit tags apply to the whole credit.
double wrappedSalaryShare(
    Transaction tx, double income, Iterable<int> salaryIds) {
  if (!tx.hasCategorySplit) {
    return tx.selectedCategoryIds.any(salaryIds.contains) ? income : 0;
  }
  final amounts = tx.categoryAmounts(totalAmount: income);
  return salaryIds.fold<double>(0, (sum, id) => sum + (amounts[id] ?? 0));
}

// Stop at the first unknown day. Spending after a gap cannot date a milestone
// which might already have passed while the phone had no messages.
List<int> _payGone(
    List<_Day> days, int first, Map<int, double> salary, int through) {
  final paydays = salary.keys.toList();
  if (paydays.length < 3) return const [];
  final reached = List.generate(4, (_) => <int>[]);
  for (var i = 0; i < paydays.length; i++) {
    final start = first + paydays[i];
    final end = i + 1 == paydays.length ? through + 1 : first + paydays[i + 1];
    final eighth = salary[paydays[i]]! / 8;
    final cycle = <int>[];
    var spent = 0.0;
    for (var d = start; d < end && cycle.length < 4 && !days[d].unknown; d++) {
      if (d == start) {
        final paidAt = days[d].paidAt!;
        for (final (time, amount)
            in days[d].debits ?? const <(DateTime, double)>[]) {
          if (time.isAfter(paidAt)) spent += amount;
        }
      } else {
        spent += days[d].spent;
      }
      while (cycle.length < 4 && spent + 1e-8 >= eighth * (cycle.length + 1)) {
        cycle.add(d - start + 1);
      }
    }
    // Every petal describes the same set of completed pay cycles.
    if (cycle.length == 4) {
      for (var k = 0; k < 4; k++) {
        reached[k].add(cycle[k]);
      }
    }
  }
  if (reached.last.length * 3 < paydays.length * 2) return const [];
  final medians = reached.map((values) {
    values.sort();
    final middle = values.length ~/ 2;
    return ((values[(values.length - 1) ~/ 2] + values[middle]) / 2).round();
  }).toList();
  return medians.last >= 3 ? medians : const [];
}
