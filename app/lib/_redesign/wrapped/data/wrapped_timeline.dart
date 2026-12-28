part of 'wrapped_year_builder.dart';

/// Home and the film use exactly the same calendar and rules for long gaps.
/// On Home only daily totals are collected, without any payment details.
class WrappedCalendar {
  WrappedCalendar({required this.year, required this.today})
      : _start = DateTime.utc(year) {
    _now = _index(today.toLocal());
    _next = _now + 1;
    _days = List.generate(_index(DateTime.utc(year + 1)), (_) => _Day());
  }

  // A few old-style dates can be resolved later without re-reading every
  // normal payment. Re-evaluate gaps after inserting those dates.
  WrappedCalendar.fromDaily(WrappedCalendar other)
      : year = other.year,
        today = other.today,
        _start = other._start {
    _now = other._now;
    _previous = other._previous;
    _next = other._next;
    _days = [
      for (final old in other._days)
        _Day()
          ..seen = old.seen
          ..spent = old.spent
          ..income = old.income
          ..salary = old.salary,
    ];
  }

  final int year;
  final DateTime today;
  final DateTime _start;
  late final List<_Day> _days;
  late final int _now;
  late int _next;
  int? _previous;

  // Count local dates even when adjacent midnights are not 24 hours apart.
  int _index(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).difference(_start).inDays;

  _Day? _observe(int day) {
    if (day > _now) return null;
    if (day < 0) {
      _previous = math.max(_previous ?? day, day);
      return null;
    }
    if (day >= _days.length) {
      _next = math.min(_next, day);
      return null;
    }
    return _days[day]..seen = true;
  }

  // Transactions normally arrive newest first, with several on one day.
  int? _lastDate, _lastIndex;
  void record(DateTime date,
      {double spent = 0, double income = 0, bool salary = false}) {
    final key = date.year * 10000 + date.month * 100 + date.day;
    if (key != _lastDate) {
      _lastDate = key;
      _lastIndex = _index(date);
    }
    final day = _observe(_lastIndex!);
    if (day == null) return;
    if (_positive(spent)) day.spent += spent;
    if (income.isFinite && income > 0) {
      day.income += income;
      if (salary) day.salary += income;
    }
  }

  // The first Home frame only needs two counts. Defer constructing hundreds
  // of DateTime and WrappedDay objects until there is a picture to draw.
  late final _coverage = _coverageOf(_days, _previous, _next, _now);
  bool get eligible => _coverage != null;

  // Check at most 366 buckets. A cache hit doesn't need dates, WrappedDay
  // objects, a list of paydays or any transaction identifiers.
  late final int stamp = _stamp();
  int _stamp() {
    final coverage = _coverage;
    if (coverage == null) return 0;
    final number = ByteData(8);
    var hash = _days.length - coverage.first;
    void add(double amount) {
      number.setFloat64(0, amount);
      final bits = number.getInt64(0);
      hash = (hash ^ bits ^ (bits >>> 32)) * 1099511628211;
    }

    for (var i = coverage.first; i < _days.length; i++) {
      final day = _days[i];
      add(i > _now || day.unknown ? -1 : day.spent);
      // Income is nonnegative. Its sign encodes the payday marker.
      add(day.salary > 0 ? -day.income : day.income);
    }
    return hash;
  }

  late final _Timeline? _timeline =
      _coverage == null ? null : _makeTimeline(_days, year, _now, _coverage);

  /// Read after all transactions have been recorded. Null means no film yet.
  late final WrappedYear? cover = () {
    final timeline = _timeline;
    if (timeline == null) return null;
    return WrappedYear(
      year: year,
      days: timeline.days,
      paydays: timeline.paydays,
      complete: _now >= _days.length,
    );
  }();
}

class _Day {
  bool seen = false;
  bool unknown = false;
  double spent = 0;
  double largest = 0;
  Transaction? payment;
  int? minute;
  double income = 0;
  double salary = 0;
}

int? _messageMinute(Transaction tx, DateTime date) {
  if (tx.bankId == CashConstants.bankId ||
      isManuallyAddedTransaction(tx) ||
      !TransactionSmsSourceService.hasSmsSource(tx)) {
    return null;
  }
  // Older date-only imports put exactly midnight in the time field.
  if (date.hour == 0 &&
      date.minute == 0 &&
      date.second == 0 &&
      date.millisecond == 0 &&
      date.microsecond == 0) {
    return null;
  }
  return date.hour * 60 + date.minute;
}

class _Timeline {
  _Timeline({
    required this.first,
    required this.days,
    required this.peak,
    required this.biggest,
    required this.hideSmallestDay,
    required this.biggestPayment,
    required this.paydays,
    required this.openedAt,
  });
  final int first;
  final List<WrappedDay> days;
  final int peak;
  final double biggest;
  final bool hideSmallestDay;
  final Transaction? biggestPayment;
  final List<int> paydays;
  final Map<int, int> openedAt;
}

typedef _Coverage = ({int first, int leaves});

_Coverage? _coverageOf(List<_Day> days, int? previous, int next, int now) {
  final first = previous == null ? days.indexWhere((d) => d.seen) : 0;
  if (first < 0) return null;
  // Classify the whole silent stretch, including any part across New Year.
  var last = previous ?? first;
  for (var i = first; i <= days.length; i++) {
    if (i < days.length && !days[i].seen) continue;
    final end = i == days.length ? next : i;
    if (end - last - 1 > 30) {
      for (var j = math.max(first, last + 1); j < i; j++) {
        days[j].unknown = true;
      }
    }
    last = i;
  }
  var known = 0, leaves = 0;
  for (var i = first; i <= now && i < days.length; i++) {
    if (days[i].unknown) continue;
    known++;
    if (days[i].spent > 0) leaves++;
  }
  return known >= 60 && leaves >= 20 ? (first: first, leaves: leaves) : null;
}

_Timeline _makeTimeline(
    List<_Day> days, int year, int now, _Coverage coverage) {
  final (:first, :leaves) = coverage;
  final timeline = <WrappedDay>[];
  final paydays = <int>[];
  final months = <int>{};
  final openedAt = <int, int>{};
  var biggest = 0.0;
  var smallest = double.infinity;
  var peak = 0;
  for (var i = first; i < days.length; i++) {
    final day = days[i];
    final date = DateTime(year, 1, i + 1);
    final isKnown = i <= now && !day.unknown;
    timeline.add(WrappedDay(
        date: date, spent: isKnown ? day.spent : null, cameIn: day.income));
    if (day.spent > 0) {
      smallest = math.min(smallest, day.spent);
    }
    if (day.minute != null) openedAt[i - first] = day.minute!;
    if (day.spent > biggest) {
      biggest = day.spent;
      peak = i - first;
    }
    if (day.salary > 0) {
      paydays.add(i - first);
      months.add(date.month);
    }
  }
  final best = days[peak + first];
  return _Timeline(
    first: first,
    days: timeline,
    peak: peak,
    biggest: biggest,
    hideSmallestDay: smallest * 25 > biggest + 1e-8,
    biggestPayment: best.largest * 2 + 1e-8 >= biggest ? best.payment : null,
    paydays: months.length >= 3 ? paydays : const [],
    openedAt: openedAt.length * 4 >= leaves * 3 ? openedAt : const {},
  );
}
