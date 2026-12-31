import 'package:totals/constants/cash_constants.dart';
import 'package:totals/models/shared_expense_group.dart';
import 'package:totals/models/summary_models.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/utils/account_identity.dart';

/// One of the user's accounts, as friends in a group see it to pay the user.
SharedPaymentAddress paymentAddressOf(
  AccountSummary account, {
  String? accountNumber,
}) =>
    SharedPaymentAddress(
      bankId: account.bankId,
      accountNumber: accountNumber ?? account.accountNumber,
      accountHolderName: account.accountHolderName,
    );

/// Whether friends can pay to [account] as it is. Not when Totals only has
/// its number the way an SMS shows it: the user is asked for it first.
bool canBePaidOn(AccountSummary account) =>
    account.bankId == CashConstants.bankId || account.hasWholeNumber;

/// Where friends pay the user in a new group: the account chosen [last] time,
/// or else the first one that isn't cash. Cash when there's nothing better.
SharedPaymentAddress defaultPaymentAddress(
  Iterable<AccountSummary> accounts, {
  SharedPaymentAddress? last,
}) {
  final payable = accounts.where(canBePaidOn).toList();
  final banks = payable
      .where((account) => account.bankId != CashConstants.bankId)
      .toList();
  // Cash was the first choice before there was an account, so it only counts
  // as long as there is none.
  for (final account in banks) {
    if (last != null &&
        account.bankId == last.bankId &&
        isSameAccount(
          BankConfigService.bankOrPlaceholder(account.bankId),
          account.accountNumber,
          last.accountNumber,
        )) {
      return paymentAddressOf(account);
    }
  }
  final first = banks.firstOrNull ?? payable.firstOrNull;
  return first != null
      ? paymentAddressOf(first)
      : const SharedPaymentAddress(
          bankId: CashConstants.bankId,
          accountNumber: CashConstants.defaultAccountNumber,
          accountHolderName: CashConstants.defaultAccountHolderName,
        );
}
