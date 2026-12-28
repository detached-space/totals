part of 'wrapped_year_builder.dart';

// Payment dates stay aligned with Money even if a text arrived the next day.
class _Openings {
  final _references = <int, String>{};
  final _minutes = <int, int>{};
  late final _byReference = {
    for (final e in _references.entries) e.value: e.key
  };
  Iterable<String> references(int leaves) => _references.length * 4 < leaves * 3
      ? const []
      : _byReference.keys.where((s) => s.isNotEmpty);

  void record(int day, Transaction tx, DateTime date) {
    _references.remove(day);
    _minutes.remove(day);
    if (tx.bankId == CashConstants.bankId ||
        isManuallyAddedTransaction(tx) ||
        !TransactionSmsSourceService.hasSmsSource(tx)) {
      return;
    }
    _references[day] = tx.reference.trim();
    // An exact midnight in an old import can be a date-only placeholder.
    if (date.hour != 0 ||
        date.minute != 0 ||
        date.second != 0 ||
        date.millisecond != 0 ||
        date.microsecond != 0) {
      _minutes[day] = date.hour * 60 + date.minute;
    }
  }

  void read(TransactionSourceSms message) {
    final day = _byReference[message.transactionReference];
    if (day == null) return;
    final arrival = message.receivedAt?.toLocal();
    final time = _writtenMinute(message.body);
    if (time != null) {
      _minutes[day] = time;
    } else if (arrival != null) {
      _minutes[day] = arrival.hour * 60 + arrival.minute;
    }
  }

  Map<int, int> finish(int first, int leaves) {
    if (_minutes.length * 4 < leaves * 3) return const {};
    final peak = wrappedPeak(_minutes.values);
    if (peak.separate ||
        peak.count * 100 < leaves * 18 ||
        peak.count * 12 < _minutes.length * 1.5) {
      return const {};
    }
    return {for (final e in _minutes.entries) e.key - first: e.value};
  }
}

// Local bank receipts use both a 24-hour clock and a 12-hour clock with AM/PM.
final _clock = RegExp(
    r'(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?(?![\d:])'
    r'(?:\s*([ap])\.?m\.?(?![a-z]))?',
    caseSensitive: false);

int? _writtenMinute(String body) {
  final match = _clock.firstMatch(body);
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  final half = match[3]?.toLowerCase();
  if (half != null) {
    if (hour == 0 || hour > 12) return null;
    hour = hour % 12 + (half == 'p' ? 12 : 0);
  }
  return hour * 60 + int.parse(match[2]!);
}
