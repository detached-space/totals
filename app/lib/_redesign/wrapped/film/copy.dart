part of 'film.dart';

class _Copy {
  const _Copy(this.first, this.second, [this.note = '', this.detail = '']);
  final String first, second, note, detail;
  String get sentence => [first, second, note, detail].where((e) => e.isNotEmpty).join(' ');
}

String _count(int n) => _number(n).toLowerCase();
String _days(int n) => '${_count(n)} ${_plural(n, "day", "days")}';
String _account(WrappedAccount a, bool amounts) =>
    amounts && a.ending != null ? '${a.bank} ${a.ending}' : a.bank;
String _joinNames(List<String> names) => names.length < 2
    ? names.join()
    : '${names.take(names.length - 1).join(", ")} and ${names.last}';

String _hourNumber(int hour) => '${(hour + 11) % 12 + 1}';
String _aroundHour(int hour) => switch (hour) {
      0 => 'around midnight.',
      12 => 'around noon.',
      < 12 => 'around ${_hourNumber(hour)} in the morning.',
      < 18 => 'around ${_hourNumber(hour)} in the afternoon.',
      < 21 => 'around ${_hourNumber(hour)} in the evening.',
      _ => 'around ${_hourNumber(hour)} at night.',
    };

String _clockHour(int hour) => switch (hour) {
      0 => 'midnight',
      12 => 'noon',
      < 12 => '$hour am',
      _ => '${hour - 12} pm',
    };

extension _Sentences on _Reel {
  _Copy copy(WrappedScene scene, bool amounts) =>
      _captions.putIfAbsent((scene, amounts), () => _makeCopy(scene, amounts));

  _Copy _makeCopy(WrappedScene scene, bool amounts) {
    String money(double n, [String suffix = '']) => amounts ? '${_fmt(n)} birr$suffix' : '';
    final y = year;
    switch (scene) {
      case WrappedScene.smallestDay:
        final d = y.days[y.smallestDay!];
        return _Copy('And this was', 'your smallest.', _date(d.date), money(d.spent!));
      case WrappedScene.categories:
        if (leaders.length > 2) {
          return _Copy('${_number(leaders.length)} categories', 'tied for biggest.',
              money(biggest.total, ' each'));
        }
        final what =
            leaders.length > 1 ? _joinNames([for (final b in leaders) b.name]) : biggest.name;
        return _Copy(
            what, 'grew biggest.', money(biggest.total, leaders.length > 1 ? ' each' : ''));
      case WrappedScene.places:
        final n = y.places.length, visits = frequented.paid.length;
        final ties = y.places.where((p) => p.paid.length == visits).toList();
        final most = ties.length == 1
            ? '${frequented.name} saw you most, on ${_days(visits)}'
            : ties.length == 2
                ? '${ties.first.name} and ${ties.last.name} tied at ${_days(visits)}'
                : '${_number(ties.length)} places tied at ${_days(visits)}';
        final since = y.mappedSince;
        return _Copy('You left leaves', 'in ${_count(n)} places.',
            since == null ? most : '$most since ${_date(since)}');
      case WrappedScene.hour:
        return _Copy('You usually pay', _aroundHour(hour),
            '${y.peakLeaves} of ${y.openedAt.length} days, between ${_hourNumber(y.peakFromHour)} and ${_hourNumber(y.peakToHour)}');
      case WrappedScene.people:
        return _Copy(
            'These ${_count(y.people.length)}',
            'got the most leaves.',
            money(y.people.fold<double>(0, (a, p) => a + p.total), ' in all'),
            _joinNames([for (final p in y.people) p.name]));
      case WrappedScene.shared:
        final n = y.billFriends;
        return _Copy(
            'You shared ${_count(y.bills.length)} bills',
            'with ${n == 1 ? "one other person" : "$n others"}.',
            amounts ? 'your part: ${money(y.bills.fold<double>(0, (a, b) => a + b.mine))}' : '');
      case WrappedScene.accounts:
        final a = y.accounts.first;
        return _Copy('${_number(y.accounts.length)} accounts', 'fed your year.',
            '${_account(a, amounts)} on ${_days(a.days.length)}');
      case WrappedScene.fees:
        return _Copy('And they kept', amounts ? '${money(y.fees)}.' : 'their share.', 'in fees');
      case WrappedScene.income:
        return _Copy(script.incomeLine, script.bloom, money(y.cameIn, ' came in'));
      case WrappedScene.pay:
        return _Copy('Half your pay', 'lasted ${_days(y.payGone.last)}.', 'in a usual month');
      case WrappedScene.stayed:
        return _Copy(amounts ? money(y.stayed) : 'Some of it', 'stayed with you.',
            amounts ? script.comparison : '');
      default:
        throw StateError('The original scene has its own caption');
    }
  }
}
