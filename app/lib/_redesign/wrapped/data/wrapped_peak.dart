/// Adjacent windows sharing the same rush are one peak, even at midnight.
({int from, int count, bool separate}) wrappedPeak(Iterable<int> minutes) {
  final hours = List.filled(24, 0);
  for (final minute in minutes) {
    hours[minute ~/ 60]++;
  }
  var count = 0;
  final starts = <int>[];
  for (var h = 0; h < 24; h++) {
    final n = hours[h] + hours[(h + 1) % 24];
    if (n < count) continue;
    if (n > count) starts.clear();
    count = n;
    starts.add(h);
  }
  // Two equal neighbours can be explained by a single busy hour.
  final adjacent = starts.length == 2 &&
      ((starts.last - starts.first) == 1 || starts.last - starts.first == 23);
  final from =
      adjacent && starts.last == 23 && starts.first == 0 ? 23 : starts.first;
  return (from: from, count: count, separate: starts.length > 1 && !adjacent);
}
