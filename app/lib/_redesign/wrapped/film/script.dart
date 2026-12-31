part of 'film.dart';

const _beat = 60 / 95.4;
double _bt(num b) => r3(b * _beat);
final _hit = _bt(7),
    _drop = _bt(20),
    _full = _bt(27),
    _quiet = _bt(27.75),
    _un = _bt(32),
    _shoot = _bt(36),
    _blue = _bt(48),
    _lit = _bt(50),
    _whip = r3(_drop + .46);
const _rolls = 18.96, _big = 26.15, _fill = 27.34, _gather = 33.0;
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December'
];
String _date(DateTime d) => '${d.day} ${_months[d.month - 1]}';
String _fmt(num v) =>
    v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
String _number(int n) => n > 12
    ? '$n'
    : const [
        'Zero',
        'One',
        'Two',
        'Three',
        'Four',
        'Five',
        'Six',
        'Seven',
        'Eight',
        'Nine',
        'Ten',
        'Eleven',
        'Twelve'
      ][n];
String _times(int n) => switch (n) { 1 => 'Once,', 2 => 'Twice,', _ => '${_number(n)} times,' };
String _plural(int n, String one, String many) => n == 1 ? one : many;

enum _Key { leaves, name, pay, loan, quiet }

class _Script {
  _Script(this.year) {
    final p = year.person;
    if (p != null &&
        p.paid.isNotEmpty &&
        RegExp(r"^[A-Za-z]+(?:[ '-][A-Za-z]+)*(?: [A-Z]\.)?$").hasMatch(p.name) &&
        _fitsLine(p.name)) {
      person = p;
      paid = p.paid.keys.toList()..sort();
    }
    if (year.loans.length >= 2 && year.loansBack > 0) loans = year.loans;
    salary = year.paydays.map((i) => year.days[i].date.month).toSet().length >= 3;
    for (final (i, m) in year.months.indexed) {
      if (m.spent > year.months[tall].spent) tall = i;
      if (m.spent > 0) activeMonths++;
      if (!salary) {
        int? best;
        for (var j = m.from; j <= m.to; j++) {
          if (year.days[j].cameIn > (best == null ? 0 : year.days[best].cameIn)) best = j;
        }
        if (best != null) flowers.add(best);
      }
    }
    if (salary) flowers.addAll(year.paydays);
    if (savings && salary) {
      final sorted = flowers.map((i) => year.salaryByDay[i] ?? year.days[i].cameIn).toList()
        ..sort();
      final median = (sorted[(sorted.length - 1) ~/ 2] + sorted[sorted.length ~/ 2]) / 2;
      if (median > 0) worth = (year.stayed / median).round();
    }
    keys = [
      _Key.leaves,
      if (person != null) _Key.name,
      if (income) _Key.pay,
      if (lending) _Key.loan,
      if (year.quietDays > 0) _Key.quiet
    ];
  }
  final WrappedYear year;
  WrappedPerson? person;
  List<int> paid = [];
  List<WrappedLoan> loans = [];
  final flowers = <int>[];
  late final List<_Key> keys;
  bool salary = false;
  bool get savings => year.hasStayed;
  int worth = 0, tall = 0, activeMonths = 0;
  bool get income => flowers.isNotEmpty;
  bool get lending => loans.isNotEmpty;
  bool get named => person != null;
  int get bars => 12 + (named ? 3 : 0) + (lending ? 4 : 0) + (income ? (lending ? 2 : 3) : 0);
  double get duration => 58.3 - (21 - bars) * 4 * _beat;
  double get raspberry => _bt(named ? 60 : 48);
  double get green => _bt((named ? 60 : 48) + (lending ? 14 : 0));
  double get end => _bt(bars * 4);
  double get back => 41.8 - (named ? 0 : 12 * _beat);
  double get firstBack => _bt((named ? 60 : 48) + 8);
  double get rest => _bt((named ? 60 : 48) + 10);
  // A name needs time to fly back to the standing months before the vine closes.
  double get wrap {
    if (!lending) return raspberry + (named ? 1.18 : .4);
    return income ? 46.62 + green - _bt(74) : end + .04;
  }

  double get pay => _bt((named ? 60 : 48) + (lending ? 14 : 0) + 2);
  double get lift => 50.08 + green - _bt(74);
  double get out => 50.4 + green - _bt(74);
  double get keep => _bt((named ? 60 : 48) + (lending ? 14 : 0) + 7);
  double get last => _bt(bars * 4 + 6);
  double pressAt(_Key k) => r3(_bt(bars * 4 + 1.5) + keys.indexOf(k) * _beat / 2);
  double payAt(int k) =>
      r3(pay + k * _beat * math.min(.25, 2.75 / math.max(1, flowers.length - 1)));
  double lentAt(int k) => r3(_bt((named ? 60 : 48) + 1) +
      (loans.length > 10
              ? 3.75 * k / (loans.length - 1)
              : k < 7
                  ? k / 2
                  : 1.5 + k / 4) *
          _beat);
  double beadAt(int k) {
    if (!loans[k].isBack) return double.infinity;
    final j = loans.take(k).where((l) => l.isBack).length;
    return j == 0
        ? firstBack
        : r3(rest + (j == 1 ? 0 : j) * math.min(.25, 2 / math.max(1, year.loansBack - 1)) * _beat);
  }

  String get name => person!.name;
  String get month => _months[year.months[tall].month - 1];
  String get recipient => year.biggestDayTo == null
      ? ''
      : '${year.biggestDayTo!.gotAll ? "" : "mostly "}to ${year.biggestDayTo!.name}';
  String get title => 'Your ${year.year},';
  String get ending => year.complete ? 'as it happened.' : 'so far.';
  String get incomeLine => salary
      ? '${_number(flowers.length)} ${_plural(flowers.length, 'payday', 'paydays')}'
      : 'Money came in,';
  String get bloom => salary ? 'bloomed.' : 'and a flower opened.';
  String get comparison => worth == 0
      ? ''
      : "about ${_number(worth).toLowerCase()} ${worth == 1 ? "payday’s" : "paydays’"} worth";
  late final bool tiedPeak =
      year.days.where((d) => d.spent == year.days[year.biggestDay!].spent).length > 1;
  late final bool tiedMonth =
      year.months.where((m) => m.spent == year.months[tall].spent).length > 1;
  String get monthLine => tiedMonth ? 'tied for tallest.' : 'grew tallest.';
  String get peakLine => tiedPeak ? 'This was one of' : 'This was your';
  String get dayLine => tiedPeak ? 'your biggest days.' : 'biggest day.';
  String get daysLine => year.leaves == 1 ? 'day grew a leaf.' : 'days grew a leaf.';
  bool get allLeaves => year.leaves == year.days.length;
  String runNote(bool amounts) {
    final since = year.isWholeYear ? '' : 'since ${_date(year.days.first.date)}';
    if (!amounts) return since;
    return '${_fmt(year.spent)} birr ${since.isEmpty ? "in all" : since}';
  }

  List<WrappedChapter> chapters(bool amounts) {
    final a = year;
    final d = a.days[a.biggestDay!];
    final list = <WrappedChapter>[];
    String note(num n, [String tail = 'in all']) => amounts ? '${_fmt(n)} birr $tail'.trim() : '';
    void add(WrappedScene scene, double start, double stop, double still, List<String> text) {
      list.add(WrappedChapter(
          scene: scene,
          start: start,
          end: stop,
          stillAt: still,
          sentence: text.where((x) => x.isNotEmpty).join(' ')));
    }

    add(WrappedScene.opening, 0, _hit, 1.64,
        [title, 'before it happened.', 'one dot for each day']);
    add(WrappedScene.firstWeek, _hit, _drop, 11.5,
        ['You spent money, and a leaf grew. No birr, no leaf. More birr, bigger leaf.']);
    add(WrappedScene.run, _drop, _un, 18.8, [
      allLeaves ? 'Every day grew a leaf.' : '${a.leaves} $daysLine',
      a.quietDays == 0 ? 'Not one stayed quiet.' : '${a.quietDays} stayed quiet.',
      runNote(amounts)
    ]);
    add(WrappedScene.months, _un, _big, 24.9, [
      if (activeMonths >= 3) ...['$month $monthLine', note(a.months[tall].spent, 'spent')] else
        'Spending by month.'
    ]);
    add(WrappedScene.biggestDay, _big, _blue, 28.6,
        ['$peakLine $dayLine', _date(d.date), note(d.spent!, ''), recipient]);
    if (named) {
      final recipientName = name.endsWith('.') ? name : '$name.';
      add(WrappedScene.person, _blue, raspberry, 35.6, [
        '${paid.length} ${paid.length == 1 ? "leaf was" : "leaves were"} for $recipientName',
        note(person!.total)
      ]);
    }
    if (lending) {
      add(WrappedScene.loans, raspberry, income ? green : end, rest + 1.8, [
        _times(loans.length),
        'you lent money.',
        note(loans.fold<double>(0, (v, l) => v + l.birr)),
        _times(a.loansBack),
        'it came back.',
        if (a.loansBack == loans.length) 'you pick good people'
      ]);
    }
    if (income) {
      add(WrappedScene.income, green, end, savings ? keep + 1 : lift - .28, [
        incomeLine,
        bloom,
        note(a.cameIn, 'came in'),
        if (savings) ...[
          amounts ? note(a.stayed, '') : 'Some of it',
          'stayed with you.',
          if (amounts) comparison
        ]
      ]);
    }
    add(WrappedScene.lastPage, end, duration, duration - .1, [title, ending]);
    return List.unmodifiable(list);
  }
}
