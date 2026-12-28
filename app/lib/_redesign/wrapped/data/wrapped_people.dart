part of 'wrapped_year_builder.dart';

// Bank messages use the same field for people, agents, purchases and bills.
final _notPeople = '''
UNKNOWN UNNAMED NONE NULL CUSTOMER SUBSCRIBER USER RECEIVER BENEFICIARY PERSON
SOMEONE ELSE SELF YOU MY YOUR ME NAME ACCOUNT TRANSFER PAYMENT PURCHASE CASH
DEPOSIT WITHDRAWAL TOPUP RECHARGE AIRTIME PACKAGE BUNDLE BALANCE ETB BIRR USD
TO FROM FOR THE AND OF VIA AT AGENT AGENTS MERCHANT MERCHANTS BRANCH ATM POS QR
WALLET MOBILE MONEY BANK BANKING COMMERCIAL COOPERATIVE ETHIOPIA ETHIOPIAN
TELEBIRR TELE ETHIO TELECOM SAFARICOM MPESA PESA CBEBIRR AWASHBIRR
PLC SC LLC LTD INC CO SHARE COMPANY ENTERPRISE ENTERPRISES INDUSTRY INDUSTRIES
TRADING TRADE GROUP IMPORT EXPORT BUSINESS ASSOCIATION UNION SOCIETY CENTER
CENTRE OFFICE MANAGEMENT STORE SHOP SHOPS MARKET SUPERMARKET SUPERMARKETS
MINIMARKET MINIMART MART GROCERY GROCERIES RETAIL WHOLESALE MALL FASHION BOUTIQUE
STATIONERY BUTCHERY PASTRY
ELECTRONICS COMPUTER TECHNOLOGY TECHNOLOGIES TECH DIGITAL ONLINE SOLUTIONS
SERVICE SERVICES FEE FEES COMMISSION VAT TAX TAXES REVENUE INSURANCE FINANCE
FUND DISASTER RISK RELIEF DONATION CHARITY FOUNDATION CHURCH MOSQUE TICKET
SCHOOL SCHOOLS COLLEGE UNIVERSITY ACADEMY EDUCATION INTERNATIONAL TUITION
PRIMARY SECONDARY KINDERGARTEN TRAINING ELECTRIC ELECTRICAL ELECTRICITY ENERGY
POWER UTILITY UTILITIES EEU EEPCO WATER SEWERAGE AUTHORITY BILL BILLS DSTV
INTERNET FUEL OIL GAS PETROLEUM STATION TRANSPORT DELIVERY RIDE TAXI AIRLINES
HOSPITAL CLINIC MEDICAL PHARMACY HEALTH DENTAL OPTICAL BEAUTY SPA SALON BARBER
CAFE COFFEE HOTEL RESTAURANT RESTAURANTS BAR GRILL FOOD FOODS FAST JUICE
BAKERY PIZZA BURGER KITCHEN HOUSE LUNCH DINNER BREAKFAST RENT LANDLORD
CONSTRUCTION REAL ESTATE BUILDING MATERIALS FURNITURE MOTORS CAR AUTO GARAGE
SPORT SPORTS BET BETTING LOTTERY CINEMA CINEMAS ENTERTAINMENT
ባንክ ቴሌብር ቴሌኮም ኢትዮ ኢትዮጵያ ወኪል ነጋዴ ክፍያ አገልግሎት ውሃ የውሃ መብራት
ኤሌክትሪክ ትምህርት ቤት ትምህርትቤት ትራንስፖርት ንግድ ድርጅት ሱቅ ሆቴል ካፌ ምግብ ፋርማሲ
'''
    .trim()
    .split(RegExp(r'\s+'))
    .toSet();

final _spaces = RegExp(r'\s+');
final _title = RegExp(
  r'^(?:(?:ATO|W/RO|W/O|W/RT|WOIZERO|WEYZERO|MISS|MS|MR|MRS|DR|ENG|PROF|'
  r'አቶ|ወ/ሮ|ወ/ሪት|ዶ/ር)(?:\. *| +))+',
);
final _name = RegExp(
    r'^(?:[A-Z]{3,24}(?: [A-Z]{2,24}){0,2}|[ሀ-ፚ]{2,18}(?: [ሀ-ፚ]{2,18}){0,2})$');
final _bankSuffix =
    RegExp(r'(?:BANK|BIRR|TELECOM|WALLET|MARKET|STORE|SHOP|CAFE|PLC)$');
// CBE merchant debits and Telebirr POS/QR vouchers can contain personal names.
final _merchantReceipt =
    RegExp(r'/BranchReceipt/|[?&]voucher=', caseSensitive: false);
final _hasVowel = RegExp('[AEIOUሀ-ፚ]');

String _normalized(String raw) =>
    raw.trim().toUpperCase().replaceAll(_spaces, ' ');

/// Collect spellings first so that a later namesake can disqualify a short form.
class _Recipients {
  _Recipients(Iterable<String> holders, Iterable<String> banks) {
    for (final bank in banks) {
      final name = _normalized(bank);
      _banks.add(name);
      _banks.addAll(name.split(' '));
    }
    for (final holder in holders) {
      final words = _normalized(holder)
          .replaceFirst(_title, '')
          .split(RegExp(r'[^A-Zሀ-ፚ]+'))
          .where((s) => s.isNotEmpty)
          .toList();
      if (words.isEmpty) continue;
      _holders.add(words.toSet());
      _joined.add(words.join());
      for (final a in words.take(4)) {
        _joined.add(a);
        for (final b in words.take(4)) {
          _joined.add('$a$b');
          for (final c in words.take(4)) {
            _joined.add('$a$b$c');
          }
        }
      }
    }
  }

  final _banks = <String>{
    'CBE',
    'BOA',
    'AWASH',
    'DASHEN',
    'ABYSSINIA',
    'HIBRET',
    'NIB',
    'ZEMEN',
    'AHADU',
    'AMHARA',
    'ENAT',
    'WEGAGEN',
    'APOLLO',
    'ADDIS',
    'BERHAN',
  };
  final _holders = <Set<String>>[];
  final _joined = <String>{};
  final _spellings = <String, String?>{};
  final _paid = <String, Map<int, double>>{};
  final _references = <String, List<String>>{};
  final _aliases = <String, List<String>>{};
  final _ranking = SplayTreeSet<_Candidate>(_compare);
  _Candidate? peakRecipient;
  bool prepared = false;
  final _titled = <String>{};

  String? _read(String raw) {
    final text = _normalized(raw);
    final key = text.replaceFirst(_title, '');
    // A bank word can be a given name when followed by a family name.
    if (!_name.hasMatch(key) || _banks.contains(key)) return null;
    final words = key.split(' ');
    if (words.any((w) =>
        !_hasVowel.hasMatch(w) ||
        _notPeople.contains(w) ||
        _bankSuffix.hasMatch(w))) {
      return null;
    }
    if (_joined.contains(words.join())) return null;
    for (final holder in _holders) {
      if (holder.every(words.contains) || words.every(holder.contains)) {
        return null;
      }
    }
    if (text != key) _titled.add(key);
    return key;
  }

  void add(String? raw, int day, double amount, String reference) {
    if (raw == null || amount <= 0) return;
    final key = _spellings.putIfAbsent(raw, () => _read(raw));
    if (key == null) return;
    final days = _paid.putIfAbsent(key, () => {});
    days[day] = (days[day] ?? 0) + amount;
    final ref = reference.trim();
    (_references[key] ??= []).add(ref);
  }

  Iterable<String> referencesFor(String fullName) sync* {
    for (final key in _aliases[fullName]!) {
      yield* _references[key]!;
    }
  }

  // Yield between spellings so large address books never need one long frame.
  Iterable<void> prepare(int offset, int peak, double biggest) sync* {
    if (prepared) return;
    // An absent prefix has no longer spelling. A null prefix has several.
    final longer = <String, String?>{};
    for (final key in _paid.keys) {
      yield null;
      var end = key.indexOf(' ');
      while (end != -1) {
        final prefix = key.substring(0, end);
        final old = longer[prefix];
        if (!longer.containsKey(prefix) ||
            (old != null && key.startsWith('$old '))) {
          longer[prefix] = key;
        } else if (old != null && !old.startsWith('$key ')) {
          longer[prefix] = null;
        }
        end = key.indexOf(' ', end + 1);
      }
    }
    final grouped = <String, Map<int, double>>{};
    for (final item in _paid.entries) {
      yield null;
      final key = item.key;
      final full = longer.containsKey(key) ? longer[key] : key;
      if (full == null || (!full.contains(' ') && !_titled.contains(full))) {
        continue;
      }
      (_aliases[full] ??= []).add(key);
      final days = grouped.putIfAbsent(full, () => {});
      for (final payment in item.value.entries) {
        final day = payment.key - offset;
        days[day] = (days[day] ?? 0) + payment.value;
      }
    }
    for (final entry in grouped.entries) {
      yield null;
      final paid = entry.value;
      final atPeak = (paid[peak] ?? 0) + 1e-8 >= biggest * .8;
      if (paid.length < 3 && !atPeak) continue;
      final first = entry.key.split(' ').first;
      final candidate = _Candidate(
        entry.key,
        WrappedPerson(
          name: first[0] + first.substring(1).toLowerCase(),
          paid: paid,
        ),
      );
      if (atPeak) peakRecipient = candidate;
      if (paid.length >= 3) _ranking.add(candidate);
    }
    prepared = true;
  }

  _Selection select(Set<String> excluded, {Set<String>? checked}) {
    bool allowed(_Candidate c) => checked == null || checked.contains(c.key);
    final leaders =
        _ranking.where((p) => !excluded.contains(p.key)).take(6).toList();
    final top = leaders.firstOrNull;
    final winner = top != null &&
            allowed(top) &&
            top.person.paid.length >= 8 &&
            (leaders.length == 1 || !top.tiedWith(leaders[1]))
        ? top
        : null;
    final count = _rankedCount(leaders, 5, (a, b) => a.tiedWith(b));
    final shown = leaders.take(count).where(allowed).toList();
    final people = shown.length >= 3 ? shown : <_Candidate>[];
    final peak = peakRecipient;
    final visiblePeak =
        peak != null && !excluded.contains(peak.key) && allowed(peak)
            ? peak
            : null;
    final visible = {
      ...people,
      if (winner != null) winner,
      if (visiblePeak != null) visiblePeak
    };
    final labels = <_Candidate, _Candidate>{};
    for (final c in visible) {
      final first = c.person.name;
      final parts = c.key.split(' ');
      if (parts.length > 1 &&
          visible.any((v) => v != c && v.person.name == first)) {
        labels[c] = _Candidate(c.key,
            WrappedPerson(name: '$first ${parts[1][0]}.', paid: c.person.paid));
      }
    }
    return (
      person: labels[winner] ?? winner,
      people: [for (final c in people) labels[c] ?? c],
      peak: labels[visiblePeak] ?? visiblePeak,
    );
  }

  static int _compare(_Candidate a, _Candidate b) {
    final days = b.person.paid.length.compareTo(a.person.paid.length);
    if (days != 0) return days;
    final total = b.total.compareTo(a.total);
    return total != 0 ? total : a.key.compareTo(b.key);
  }
}

typedef _Selection = ({
  _Candidate? person,
  List<_Candidate> people,
  _Candidate? peak,
});

class _Candidate {
  _Candidate(this.key, this.person);
  final String key;
  final WrappedPerson person;
  late final double total = _money(person.total);

  bool tiedWith(_Candidate other) =>
      person.paid.length == other.person.paid.length &&
      (total - other.total).abs() <= 1e-8;
}
