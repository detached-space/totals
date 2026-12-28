part of 'wrapped_year_builder.dart';

// Money's category chart combines equal labels and files own transfers by fee.
class _YearCategories {
  _YearCategories(List<Category> categories) {
    for (final c in categories) {
      final name = c.name.trim();
      if (c.id != null &&
          !c.uncategorized &&
          c.builtInKey != 'expense_misc' &&
          name.isNotEmpty &&
          name.toLowerCase() != 'misc') {
        _names[c.id!] = name;
      }
    }
  }

  final _names = <int, String>{};
  final _paid = <String, Map<int, double>>{};
  final _totals = <String, double>{};

  void add(Transaction tx, int day, double expense, bool own) {
    if (own) {
      _file('Fees & VAT', day, expense);
    } else if (!tx.hasCategorySplit) {
      _file(_names[tx.categoryId], day, expense);
    } else {
      // Money assigns the remaining cents to the last part. Keep any fraction
      // of a cent there too, so even legacy amounts still add up to the leaf.
      final parts = tx.categoryAmounts(totalAmount: expense);
      var remaining = expense;
      for (final entry in parts.entries) {
        final amount = entry.key == tx.categorySplits!.last.categoryId
            ? remaining
            : math.min(entry.value, remaining);
        _file(_names[entry.key], day, amount);
        remaining -= amount;
      }
    }
  }

  void _file(String? name, int day, double amount) {
    if (name == null || !_positive(amount)) return;
    final days = _paid[name] ??= {};
    days[day] = (days[day] ?? 0) + amount;
    _totals[name] = (_totals[name] ?? 0) + amount;
  }

  List<WrappedCategory> finish(int first, List<WrappedDay> days) {
    if (_totals.length < 3) return const [];
    final spent = days.fold<double>(0, (sum, d) => sum + (d.spent ?? 0));
    final filed = _totals.values.fold<double>(0, (sum, v) => sum + v);
    if (filed + 1e-8 < spent * .6) return const [];
    final ranked = _totals.keys.toList()
      ..sort((a, b) {
        final amount = _totals[b]!.compareTo(_totals[a]!);
        return amount == 0 ? a.compareTo(b) : amount;
      });
    final result = [
      for (final name in ranked.take(6))
        WrappedCategory(name: name, paid: _shift(_paid[name]!, first)),
    ];
    final rest = <int, double>{};
    for (var i = 0; i < days.length; i++) {
      var amount = days[i].spent ?? 0;
      for (final category in result) {
        amount -= category.paid[i] ?? 0;
      }
      if (_positive(amount)) rest[i] = amount;
    }
    if (rest.isNotEmpty) {
      result.add(WrappedCategory(name: 'Other', paid: rest, isRest: true));
    }
    return result;
  }
}
