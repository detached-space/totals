import 'dart:async';

class NotificationIntentBus {
  NotificationIntentBus._();

  static final NotificationIntentBus instance = NotificationIntentBus._();

  final StreamController<NotificationIntent> _controller =
      StreamController<NotificationIntent>.broadcast();

  Stream<NotificationIntent> get stream => _controller.stream;

  void emit(NotificationIntent intent) {
    if (_controller.isClosed) return;
    _controller.add(intent);
  }

  void dispose() {
    _controller.close();
  }
}

abstract class NotificationIntent {
  const NotificationIntent();
}

class CategorizeTransactionIntent extends NotificationIntent {
  final String reference;

  const CategorizeTransactionIntent(this.reference);
}

class QuickCategorizeTransactionIntent extends NotificationIntent {
  final String reference;
  final int categoryId;

  const QuickCategorizeTransactionIntent(this.reference, this.categoryId);
}

class OpenSharedExpensesIntent extends NotificationIntent {
  final String? groupId;
  final bool openActivities;

  const OpenSharedExpensesIntent({
    this.groupId,
    this.openActivities = false,
  });
}

/// Opens the list of payment messages Totals couldn't read.
class OpenUnreadPaymentsIntent extends NotificationIntent {
  const OpenUnreadPaymentsIntent();
}

/// "Yes" to "Was this a transaction?", or a tap on that question: opens the
/// questions that teach Totals to read this message.
class AddUnreadPaymentIntent extends NotificationIntent {
  final String questionId;

  const AddUnreadPaymentIntent(this.questionId);
}

/// Opens a bank's accounts and payments on Money, over whatever is open:
/// "See your payments" after teaching a bank.
class OpenBankPaymentsIntent extends NotificationIntent {
  final int bankId;

  const OpenBankPaymentsIntent(this.bankId);
}

class OpenAccountReparseResultIntent extends NotificationIntent {
  final String resultId;

  const OpenAccountReparseResultIntent(this.resultId);
}
