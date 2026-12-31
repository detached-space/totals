part of 'wrapped_year_builder.dart';

// Only transactions within the story's dates can open or repay a loan.
class _YearLoans {
  _YearLoans(List<LoanDebtEntry> entries, List<LoanDebtRepayment> repayments,
      List<Category> categories) {
    for (final entry in entries) {
      _entries[entry.transactionReference.trim()] = entry;
    }
    for (final payment in repayments) {
      final ref = payment.loanDebtTransactionReference.trim();
      if (ref.isEmpty) continue;
      (_payments[ref] ??= []).add(payment);
      _paymentRefs.add(payment.repaymentTransactionReference.trim());
    }
    for (final category in categories) {
      if (category.id != null && isLoanDebtCategory(category)) {
        _categories.add(category.id!);
      }
    }
  }

  final _entries = <String, LoanDebtEntry>{};
  final _categories = <int>{};
  final _payments = <String, List<LoanDebtRepayment>>{};
  final _paymentRefs = <String>{};
  final _paidOn = <String, ({int day, LoanDebtDirection direction})>{};
  final _loans = <({
    Transaction tx,
    int day,
    LoanDebtEntry? entry,
    LoanDebtDirection direction,
  })>[];

  void add(Transaction tx, int day, {bool own = false}) {
    final ref = tx.reference.trim();
    if (ref.isNotEmpty && _paymentRefs.contains(ref)) {
      _paidOn[ref] =
          (day: day, direction: repaymentDirectionForTransaction(tx));
    }
    final entry = _entries[ref];
    if (entry?.source != LoanDebtEntrySource.repaymentSurplus &&
        entry?.principalAmount == null &&
        !tx.selectedCategoryIds.any(_categories.contains)) {
      return;
    }
    final direction = entry?.direction ?? loanDebtDirectionForTransaction(tx);
    if (direction == LoanDebtDirection.lent &&
        (own ||
            tx.type != 'DEBIT' ||
            entry == null ||
            entry.personName.trim().isEmpty)) {
      return;
    }
    _loans.add((tx: tx, day: day, entry: entry, direction: direction));
  }

  ({List<WrappedLoan> lent, double owed}) finish(
      int first, int through, int Function(DateTime) index) {
    final lent = <WrappedLoan>[];
    var owed = 0.0;
    for (final loan in _loans) {
      final entry = loan.entry;
      final payments = <LoanDebtRepayment>[];
      int? lastPayment;
      for (final link in _payments[loan.tx.reference.trim()] ??
          const <LoanDebtRepayment>[]) {
        final paid = _paidOn[link.repaymentTransactionReference.trim()];
        if (paid == null || paid.direction != loan.direction) continue;
        payments.add(link);
        lastPayment = math.max(lastPayment ?? paid.day, paid.day);
      }
      final balance = LoanDebtBalance(loan.tx, entry, payments);
      if (!_positive(balance.originalAmount)) continue;
      final resolved = entry?.resolvedAt?.toLocal();
      final closed = resolved == null ? null : index(resolved);
      if (loan.direction == LoanDebtDirection.borrowed) {
        // A later settlement or forgiveness cannot clear last year's balance.
        if (balance.status == LoanDebtStatus.active ||
            (closed != null && closed > through)) {
          owed += balance.remainingAmount;
        }
        continue;
      }
      final back = balance.remainingAmount == 0 ? lastPayment : closed;
      lent.add(WrappedLoan(
        birr: balance.originalAmount,
        lentOn: loan.day - first,
        backOn: balance.status == LoanDebtStatus.settled &&
                back != null &&
                back >= loan.day &&
                back <= through
            ? back - first
            : null,
      ));
    }
    lent.sort((a, b) => a.lentOn.compareTo(b.lentOn));
    return (lent: lent, owed: owed);
  }
}
