part of 'wrapped_year_builder.dart';

class _AccountUse {
  final days = <int>{};
  final fees = <int, double>{};
}

class _BankCoverage {
  int outgoing = 0;
  int withFee = 0;
}

class _YearAccounts {
  _YearAccounts(this.owner, this.bankNames);

  final String? Function(Transaction)? owner;
  final Map<int, String> bankNames;
  final _uses = <(int, String), _AccountUse>{};
  final _banks = <int, _BankCoverage>{};
  double _totalFees = 0;
  double _moneyFees = 0;

  void add(Transaction tx, int day) {
    if (owner == null) return;
    // Money adds reported fees even on unusual rows such as a charged credit.
    final reported = transactionFeeAmount(tx);
    _moneyFees += reported;
    final bank = tx.bankId;
    if (bank == null || bank == CashConstants.bankId) return;
    final fee = tx.type == 'DEBIT' ? reported : 0.0;
    if (!_positive(tx.amount.abs()) && !_positive(fee)) return;
    if (tx.type == 'DEBIT') {
      final coverage = _banks[bank] ??= _BankCoverage();
      coverage.outgoing++;
      if (_positive(fee)) {
        coverage.withFee++;
        _totalFees += fee;
      }
    }
    final number = owner!(tx);
    if (number == null || number.isEmpty) return;
    final use = _uses[(bank, number)] ??= _AccountUse();
    use.days.add(day);
    if (_positive(fee)) {
      use.fees[day] = (use.fees[day] ?? 0) + fee;
    }
  }

  bool _showFees(Iterable<_AccountUse> accounts) {
    var outgoing = 0, covered = 0;
    for (final bank in _banks.values) {
      outgoing += bank.outgoing;
      if (bank.withFee * 5 >= bank.outgoing) covered += bank.outgoing;
    }
    if (outgoing == 0 || covered * 5 < outgoing * 4) return false;
    final total = accounts
        .expand((a) => a.fees.values)
        .fold<double>(0, (sum, fee) => sum + fee);
    return _totalFees + 1e-8 >= 50 && (_moneyFees - total).abs() <= 1 + 1e-8;
  }

  List<WrappedAccount> finish(int first) {
    if (_uses.length < 2) return const [];
    final keys = _uses.keys.toList()
      ..sort((a, b) {
        final days = _uses[b]!.days.length.compareTo(_uses[a]!.days.length);
        if (days != 0) return days;
        final bank = a.$1.compareTo(b.$1);
        return bank != 0 ? bank : a.$2.compareTo(b.$2);
      });
    if (_uses[keys[1]]!.days.length < 3) return const [];
    final shown = keys.take(8);
    final fees = _showFees(shown.map((key) => _uses[key]!));
    final result = <WrappedAccount>[];
    for (final key in shown) {
      final (bank, number) = key;
      final use = _uses[key]!;
      final sameBank = shown.any((k) => k != key && k.$1 == bank);
      result.add(WrappedAccount(
        bank: bankNames[bank] ?? 'Bank $bank',
        ending:
            sameBank ? RegExp(r'\d{1,4}$').firstMatch(number)?.group(0) : null,
        days: use.days.map((day) => day - first).toList()..sort(),
        fees: fees ? _shift(use.fees, first) : const {},
      ));
    }
    return result;
  }
}
