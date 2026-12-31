import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_entry.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/data/all_banks_from_assets.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/_redesign/screens/custom_patterns/add_unread_payment.dart';
import 'package:totals/_redesign/screens/home_page.dart';
import 'package:totals/_redesign/screens/lock_screen.dart';
import 'package:totals/_redesign/screens/account_reparse_result_page.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/_redesign/screens/budget_page.dart';
import 'package:totals/_redesign/screens/settings_page.dart';
import 'package:totals/_redesign/screens/shared_expenses_page.dart';
import 'package:totals/_redesign/widgets/feature_preview_sheet.dart';
import 'package:totals/_redesign/widgets/full_account_number_sheet.dart';
import 'package:totals/_redesign/widgets/redesign_bottom_nav.dart';
import 'package:totals/screens/accounts_page.dart';
import 'package:totals/screens/failed_parses_page.dart';
import 'package:totals/screens/verify_payments_page.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/user_account.dart';
import 'package:totals/providers/budget_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/user_account_repository.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/app_update_service.dart';
import 'package:totals/services/account_reparse_result_service.dart';
import 'package:totals/services/bank_detection_startup_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/services/notification_intent_bus.dart';
import 'package:totals/services/onboarding_service.dart';
import 'package:totals/services/shared_expense_notification_coordinator.dart';
import 'package:totals/services/shared_expense_push_notification_service.dart';
import 'package:totals/services/shared_expense_vault_service.dart';
import 'package:totals/services/background_refresh_signal_service.dart';
import 'package:totals/services/background_sync_signal_service.dart';
import 'package:totals/services/connectivity_service.dart';
import 'package:totals/services/data_sync/sync_service.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/widget_launch_intent_service.dart';
import 'package:totals/utils/account_number.dart';
import 'package:totals/utils/account_share_payload.dart';
import 'package:totals/utils/account_sort.dart';
import 'package:totals/utils/text_utils.dart';
import 'package:totals/_redesign/widgets/transaction_details_sheet.dart';
import 'package:totals/widgets/account_share_qr_code.dart';
import 'package:totals/widgets/add_cash_transaction_sheet.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/widgets/sms_permission_privacy_dialog.dart';

class RedesignShell extends StatefulWidget {
  const RedesignShell({super.key});

  @override
  State<RedesignShell> createState() => RedesignShellState();
}

class RedesignShellState extends State<RedesignShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const int _homeIndex = 0;
  static const int _moneyIndex = 1;
  static const int _budgetIndex = 2;
  static const int _sharedIndex = 3;
  static const int _settingsIndex = 4;
  final GlobalKey<RedesignMoneyPageState> _moneyPageKey =
      GlobalKey<RedesignMoneyPageState>();
  final GlobalKey<RedesignBudgetPageState> _budgetPageKey =
      GlobalKey<RedesignBudgetPageState>();
  final SharedExpenseNavigationController _sharedExpenseNavigationController =
      SharedExpenseNavigationController();
  final SharedExpenseFabController _sharedExpenseFabController =
      SharedExpenseFabController();
  final ValueNotifier<bool> _homeToolsMenuOpenNotifier =
      ValueNotifier<bool>(false);
  final PageController _pageController =
      PageController(initialPage: _homeIndex);
  late final AnimationController _directPageTransitionController;
  int _directPageTransitionDirection = 1;
  DateTime? _lastProfileTabTapAt;
  int _currentIndex = _homeIndex;
  int? _activeProfileId;
  StreamSubscription<WidgetLaunchTarget>? _widgetLaunchIntentSub;
  StreamSubscription<NotificationIntent>? _notificationIntentSub;
  StreamSubscription<AccountReparseDebugResult>? _reparseResultSub;
  StreamSubscription<void>? _backgroundRefreshSub;
  StreamSubscription<void>? _dataSyncSignalSub;
  final ProfileRepository _profileRepo = ProfileRepository();
  final AccountRepository _accountRepo = AccountRepository();
  final UserAccountRepository _userAccountRepo = UserAccountRepository();
  final BankConfigService _bankConfigService = BankConfigService();
  final SmsService _smsService = SmsService();

  // Auth state
  final LocalAuthentication _auth = LocalAuthentication();
  bool _isAuthenticated = false;
  bool _isAuthenticating = false;
  bool _hasInitializedSmsPermissions = false;
  bool _hasCheckedNotificationPermissions = false;
  bool _isFirstRunTutorialPending = false;
  WidgetLaunchTarget? _pendingWidgetLaunchTarget;
  String? _pendingNotificationReference;
  OpenSharedExpensesIntent? _pendingSharedExpensesIntent;
  OpenAccountReparseResultIntent? _pendingReparseResultIntent;
  bool _pendingUnreadPayments = false;
  FailedParseReviewQuestion? _pendingUnreadPayment;

  @override
  void initState() {
    super.initState();
    _directPageTransitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
      value: 1,
    );
    WidgetsBinding.instance.addObserver(this);
    BackgroundRefreshSignalService.instance.ensureListening();
    // Data Sync: listen for outbox nudges from background isolates, react to
    // connectivity returning, and drain anything queued while we were away.
    BackgroundSyncSignalService.instance.ensureListening();
    _dataSyncSignalSub =
        BackgroundSyncSignalService.instance.stream.listen((_) {
      unawaited(SyncService.instance.requestDrain(reason: 'signal'));
    });
    unawaited(ConnectivityService.instance.start());
    unawaited(SyncService.instance.requestDrain(reason: 'startup'));
    unawaited(SharedExpenseNotificationCoordinator.instance.start());
    unawaited(SharedExpensePushNotificationService.instance.start());
    unawaited(SharedExpenseVaultService.instance.ensureInitialized());
    unawaited(_loadActiveProfileId());

    _widgetLaunchIntentSub = WidgetLaunchIntentService.instance.stream.listen(
      (target) {
        WidgetLaunchIntentService.instance.consumePendingTarget();
        unawaited(_handleWidgetLaunchTarget(target));
      },
    );

    _notificationIntentSub = NotificationIntentBus.instance.stream.listen(
      (intent) {
        if (!mounted) return;
        if (intent is CategorizeTransactionIntent) {
          unawaited(_handleNotificationCategorize(intent.reference));
        } else if (intent is OpenSharedExpensesIntent) {
          unawaited(_handleSharedExpensesNotification(intent));
        } else if (intent is OpenAccountReparseResultIntent) {
          unawaited(_handleAccountReparseResultNotification(intent));
        } else if (intent is OpenUnreadPaymentsIntent) {
          unawaited(_handleUnreadPaymentsNotification());
        } else if (intent is AddUnreadPaymentIntent) {
          unawaited(_handleAddUnreadPayment(intent.questionId));
        } else if (intent is OpenBankPaymentsIntent) {
          unawaited(_openBankPayments(intent.bankId));
        }
      },
    );

    _reparseResultSub = AccountReparseResultService.instance.stream.listen(
      (result) {
        if (!mounted) return;
        _showReparseResultSnackBar(result);
      },
    );

    _backgroundRefreshSub =
        BackgroundRefreshSignalService.instance.stream.listen((_) {
      if (!mounted) return;
      final transactionProvider =
          Provider.of<TransactionProvider>(context, listen: false);
      final budgetProvider =
          Provider.of<BudgetProvider>(context, listen: false);
      unawaited(transactionProvider.loadData());
      unawaited(budgetProvider.loadBudgets());
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadHomeDataWhileLocked();
    });

    // Refresh immediately after a foreground save. addPostFrameCallback()
    // can sit idle until the next UI interaction if no frame is scheduled.
    _smsService.onTransactionSaved = (tx) {
      if (!mounted) return;

      final transactionProvider =
          Provider.of<TransactionProvider>(context, listen: false);
      final budgetProvider = Provider.of<BudgetProvider>(
        context,
        listen: false,
      );

      unawaited(transactionProvider.loadData());
      unawaited(budgetProvider.loadBudgets());

      final bankLabel = transactionProvider.getBankShortName(tx.bankId);
      final sign = tx.type == 'CREDIT'
          ? '+'
          : tx.type == 'DEBIT'
              ? '-'
              : '';

      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            '$bankLabel: $sign ETB ${formatNumberWithComma(tx.amount)}',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    };

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final initialTarget =
          WidgetLaunchIntentService.instance.consumePendingTarget();
      if (initialTarget == null) return;
      unawaited(_handleWidgetLaunchTarget(initialTarget));
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await NotificationService.instance.emitLaunchIntentIfAny();
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) await _authenticateIfAvailable();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetLaunchIntentSub?.cancel();
    _notificationIntentSub?.cancel();
    _reparseResultSub?.cancel();
    _backgroundRefreshSub?.cancel();
    _dataSyncSignalSub?.cancel();
    unawaited(SharedExpenseNotificationCoordinator.instance.stop());
    _homeToolsMenuOpenNotifier.dispose();
    _sharedExpenseFabController.dispose();
    _directPageTransitionController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(SmsConfigService().syncRemoteConfig());
      unawaited(SyncService.instance.requestDrain(reason: 'resume'));
      // Not over the first-run tutorial: its prompts come once it's closed.
      if (_isAuthenticated &&
          !_hasInitializedSmsPermissions &&
          !_isFirstRunTutorialPending) {
        unawaited(_initSmsPermissions());
      }
    }

    if (state == AppLifecycleState.resumed && _isAuthenticated) {
      unawaited(
        Provider.of<TransactionProvider>(context, listen: false).loadData(),
      );
    }
  }

  bool _shouldBypassSecurity(PlatformException error) {
    final code = error.code.toLowerCase();
    return code.contains('notavailable') ||
        code.contains('notenrolled') ||
        code.contains('passcodenotset') ||
        code.contains('passcode_not_set') ||
        code.contains('not_enrolled') ||
        code.contains('not_available');
  }

  void _preloadHomeDataWhileLocked() {
    if (!mounted) return;
    final provider = Provider.of<TransactionProvider>(context, listen: false);
    WrappedEntry.preload(provider).ignore();
    if (_isAuthenticated || provider.dataVersion > 0 || provider.isLoading) return;
    unawaited(provider.loadData());
  }

  Future<void> _initSmsPermissions() async {
    if (_hasInitializedSmsPermissions) return;
    _hasInitializedSmsPermissions = true;

    try {
      final granted = await SmsPermissionPrompt.ensureGranted(context);
      if (!granted) {
        _hasInitializedSmsPermissions = false;
        return;
      }
      await _smsService.init();
    } catch (e) {
      _hasInitializedSmsPermissions = false;
      if (kDebugMode) {
        print('debug: SMS permission init failed: $e');
      }
    }
  }

  Future<void> _checkNotificationPermissions() async {
    if (kIsWeb) return;
    if (_hasCheckedNotificationPermissions) return;
    _hasCheckedNotificationPermissions = true;

    final permissionsGranted =
        await NotificationService.instance.arePermissionsGranted();
    if (!permissionsGranted && mounted) {
      await NotificationService.instance.requestPermissionsIfNeeded();
    }
  }

  void _onAuthSuccess() {
    if (!mounted) return;
    // Claimed now rather than once the sheet is up: closing the unlock prompt resumes the
    // app right away, and that resume mustn't put the SMS prompt over the tutorial.
    _isFirstRunTutorialPending = OnboardingService.instance.shouldShow;
    setState(() => _isAuthenticated = true);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_isAuthenticated) return;
      // On a fresh install the tutorial comes first; the permission prompts wait for it to
      // be closed.
      await _showFirstRunTutorial();
      if (!mounted || !_isAuthenticated) return;
      await _initSmsPermissions();
      if (!mounted || !_isAuthenticated) return;
      await _checkNotificationPermissions();
      if (!mounted || !_isAuthenticated) return;
      unawaited(BankDetectionStartupService.runOnAppOpen());

      final pendingWidgetLaunchTarget = _pendingWidgetLaunchTarget;
      if (pendingWidgetLaunchTarget != null) {
        _pendingWidgetLaunchTarget = null;
        await _openWidgetLaunchTarget(pendingWidgetLaunchTarget);
      }

      final pendingReference = _pendingNotificationReference;
      if (pendingReference != null) {
        _pendingNotificationReference = null;
        await _openTransactionFromNotification(pendingReference);
      }

      final pendingSharedExpensesIntent = _pendingSharedExpensesIntent;
      if (pendingSharedExpensesIntent != null) {
        _pendingSharedExpensesIntent = null;
        _openSharedExpensesFromNotification(pendingSharedExpensesIntent);
      }

      if (_pendingUnreadPayments) {
        _pendingUnreadPayments = false;
        unawaited(_openUnreadPayments());
      }

      final pendingUnreadPayment = _pendingUnreadPayment;
      if (pendingUnreadPayment != null && mounted) {
        _pendingUnreadPayment = null;
        unawaited(addUnreadPayment(context, pendingUnreadPayment));
      }

      final pendingReparseResultIntent = _pendingReparseResultIntent;
      if (pendingReparseResultIntent != null) {
        _pendingReparseResultIntent = null;
        await _openAccountReparseResult(pendingReparseResultIntent.resultId);
      }

      if (mounted) {
        unawaited(AppUpdateService.instance.checkOnLaunch(context));
      }
    });
  }

  /// On a fresh install, the video of how to add a bank account, once (see
  /// [OnboardingService]). Completes when the sheet is closed, whichever way.
  Future<void> _showFirstRunTutorial() async {
    try {
      final onboarding = OnboardingService.instance;
      if (!onboarding.shouldShow) return;
      await onboarding.markCompleted();
      if (!mounted) return;
      final FeaturePreviewItem tutorial;
      try {
        tutorial = addBankAccountsPreview;
      } on StateError {
        return; // This build has no tutorial videos configured.
      }
      await showFeaturePreviewSheet(context, items: [tutorial]);
    } finally {
      _isFirstRunTutorialPending = false;
    }
  }

  Future<void> _handleNotificationCategorize(String reference) async {
    if (!_isAuthenticated) {
      _pendingNotificationReference = reference;
      await _authenticateIfAvailable();
      return;
    }

    await _openTransactionFromNotification(reference);
  }

  Future<void> _openTransactionFromNotification(String reference) async {
    if (!mounted) return;

    if (_currentIndex != _homeIndex) {
      _onTabSelected(_homeIndex);
    }

    final provider = Provider.of<TransactionProvider>(context, listen: false);
    await provider.loadData();
    if (!mounted) return;

    Transaction? match;
    for (final transaction in provider.allTransactions) {
      if (transaction.reference == reference) {
        match = transaction;
        break;
      }
    }

    if (match == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10nTextRead('Transaction not found')),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await showTransactionDetailsSheet(
      context: context,
      transaction: match,
      provider: provider,
      initiallyExpandCategory: true,
      showQuickAccessCategories: false,
      allowAutoCategorizationRuleUpdates: true,
    );
  }

  Future<void> _authenticateIfAvailable() async {
    if (_isAuthenticated || _isAuthenticating) return;

    if (kIsWeb) {
      _onAuthSuccess();
      return;
    }

    setState(() => _isAuthenticating = true);

    try {
      final canCheckBiometrics = await _auth.canCheckBiometrics;
      final isDeviceSupported = await _auth.isDeviceSupported();

      if (!canCheckBiometrics && !isDeviceSupported) {
        _onAuthSuccess();
        return;
      }

      final didAuthenticate = await _auth.authenticate(
        localizedReason: 'Authenticate to access Totals',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );

      if (!mounted) return;
      if (didAuthenticate) {
        _onAuthSuccess();
      }
    } on PlatformException catch (e) {
      if (_shouldBypassSecurity(e)) {
        _onAuthSuccess();
      } else {
        if (kDebugMode) print('debug: Auth error: $e');
      }
    } catch (e) {
      if (kDebugMode) print('debug: Auth error: $e');
    } finally {
      if (mounted) setState(() => _isAuthenticating = false);
    }
  }

  void lockApp() {
    _homeToolsMenuOpenNotifier.value = false;
    setState(() {
      _isAuthenticated = false;
      _currentIndex = _homeIndex;
    });
  }

  void openMoneyAccountsPage() =>
      _openMoney((money) => money.openAccountsTab());

  /// The payments of one bank, over everything that is open. Behind them waits
  /// the bank on Money.
  Future<void> _openBankPayments(int bankId) async {
    final payments = bankPaymentsRoute(bankId);
    unawaited(
      Navigator.of(context)
          .pushAndRemoveUntil(payments, (route) => route.isFirst),
    );
    _onTabSelected(_moneyIndex);
    await payments.popped;
    // Unless a notification led somewhere else since. Money itself isn't there
    // before it can be seen.
    if (mounted && _currentIndex == _moneyIndex) {
      _openMoney((money) => money.openBank(bankId));
    }
  }

  /// Goes to Money and has it [show] something once it's there.
  void _openMoney(void Function(RedesignMoneyPageState money) show) {
    _onTabSelected(_moneyIndex);

    void showWhenReady([int attempts = 0]) {
      final moneyState = _moneyPageKey.currentState;
      if (moneyState != null && moneyState.mounted) {
        show(moneyState);
        return;
      }

      if (attempts >= 3) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        showWhenReady(attempts + 1);
      });
    }

    showWhenReady();
  }

  void openSettingsPage() {
    _onTabSelected(_settingsIndex);
  }

  Future<void> _loadActiveProfileId() async {
    final activeProfileId = await _profileRepo.getActiveProfileId();
    if (!mounted) return;
    setState(() {
      _activeProfileId = activeProfileId;
    });
  }

  void _onTabSelected(int index) {
    _homeToolsMenuOpenNotifier.value = false;

    if (index == _settingsIndex) {
      final now = DateTime.now();
      final isDoubleTap = _lastProfileTabTapAt != null &&
          now.difference(_lastProfileTabTapAt!) <=
              const Duration(milliseconds: 700);
      _lastProfileTabTapAt = now;
      if (isDoubleTap) {
        _lastProfileTabTapAt = null;
        lockApp();
        return;
      }
    } else {
      _lastProfileTabTapAt = null;
    }

    final previousIndex = _currentIndex;
    if (previousIndex == index) return;

    setState(() {
      _currentIndex = index;
    });

    final pageDistance = (index - previousIndex).abs();
    // A distant PageView animation exposes every tab in between. Keep the
    // native slide for neighbors and transition distant destinations directly.
    if (pageDistance == 1) {
      _directPageTransitionController.value = 1;
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    } else {
      _directPageTransitionDirection = index > previousIndex ? 1 : -1;
      _pageController.jumpToPage(index);
      _directPageTransitionController.forward(from: 0);
    }

    if (index == _sharedIndex && previousIndex != _sharedIndex) {
      _sharedExpenseNavigationController.refresh();
    }
  }

  Color _homeToolsOverlayColor(BuildContext context) {
    return AppColors.black.withValues(
      alpha: AppColors.isDark(context) ? 0.5 : 0.28,
    );
  }

  SystemUiOverlayStyle _systemOverlayStyleForToolsMenu({
    required BuildContext context,
    required bool showOverlay,
  }) {
    final isDark = AppColors.isDark(context);
    final backgroundColor = AppColors.background(context);
    final systemBarColor = showOverlay
        ? Color.alphaBlend(_homeToolsOverlayColor(context), backgroundColor)
        : backgroundColor;

    return SystemUiOverlayStyle(
      statusBarColor: systemBarColor,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: systemBarColor,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
    );
  }

  String _profileInitials(String name) {
    if (name.isEmpty) return '?';
    final list = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    if (list.isEmpty) return '?';
    if (list.length >= 2) {
      return (list[0][0] + list[1][0]).toUpperCase();
    }
    return list.first[0].toUpperCase();
  }

  String _cashAccountNumber(TransactionProvider provider) {
    final cashAccounts = provider.accountSummaries
        .where((summary) => summary.bankId == CashConstants.bankId)
        .toList();
    return cashAccounts.isNotEmpty
        ? cashAccounts.first.accountNumber
        : CashConstants.defaultAccountNumber;
  }

  void _showQuickCashSheet() {
    final provider = Provider.of<TransactionProvider>(context, listen: false);
    showAddCashTransactionSheet(
      context: context,
      provider: provider,
      accountNumber: _cashAccountNumber(provider),
      initialIsDebit: true,
    );
  }

  Future<void> _handleWidgetLaunchTarget(WidgetLaunchTarget target) async {
    if (!_isAuthenticated) {
      _pendingWidgetLaunchTarget = target;
      await _authenticateIfAvailable();
      return;
    }

    await _openWidgetLaunchTarget(target);
  }

  Future<void> _openWidgetLaunchTarget(WidgetLaunchTarget target) async {
    if (!mounted) return;

    switch (target) {
      case WidgetLaunchTarget.budget:
        _onTabSelected(_budgetIndex);
        return;
      case WidgetLaunchTarget.addExpense:
        await _showShortcutCashTransactionSheet(isDebit: true);
        return;
      case WidgetLaunchTarget.addIncome:
        await _showShortcutCashTransactionSheet(isDebit: false);
        return;
      case WidgetLaunchTarget.quickAccounts:
        unawaited(
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const AccountsPage()),
          ),
        );
        return;
      case WidgetLaunchTarget.verifyPayments:
        unawaited(
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const VerifyPaymentsPage(),
            ),
          ),
        );
        return;
    }
  }

  Future<void> _showShortcutCashTransactionSheet({
    required bool isDebit,
  }) async {
    final provider = Provider.of<TransactionProvider>(context, listen: false);
    if (provider.dataVersion == 0) {
      await provider.loadData();
    }
    if (!mounted) return;

    unawaited(
      showAddCashTransactionSheet(
        context: context,
        provider: provider,
        accountNumber: _cashAccountNumber(provider),
        initialIsDebit: isDebit,
        showTypeSelector: false,
      ),
    );
  }

  Future<void> _handleSharedExpensesNotification(
    OpenSharedExpensesIntent intent,
  ) async {
    if (!_isAuthenticated) {
      _pendingSharedExpensesIntent = intent;
      await _authenticateIfAvailable();
      return;
    }

    _openSharedExpensesFromNotification(intent);
  }

  Future<void> _handleAccountReparseResultNotification(
    OpenAccountReparseResultIntent intent,
  ) async {
    if (!_isAuthenticated) {
      _pendingReparseResultIntent = intent;
      await _authenticateIfAvailable();
      return;
    }

    await _openAccountReparseResult(intent.resultId);
  }

  Future<void> _handleUnreadPaymentsNotification() async {
    if (!_isAuthenticated) {
      _pendingUnreadPayments = true;
      await _authenticateIfAvailable();
      return;
    }
    await _openUnreadPayments();
  }

  /// "Yes": the message goes on the list of unread ones first, so it's kept
  /// when the app doesn't get unlocked.
  Future<void> _handleAddUnreadPayment(String questionId) async {
    final question =
        await FailedParseReviewService.instance.confirmCandidate(questionId);
    final canTeach = await CustomPatternConstants.load();
    if (!mounted) return;
    // Answered before, or the bank has no account any more.
    if (question == null || !canTeach) {
      await _handleUnreadPaymentsNotification();
      return;
    }
    if (!_isAuthenticated) {
      _pendingUnreadPayment = question;
      await _authenticateIfAvailable();
      return;
    }
    await addUnreadPayment(context, question);
  }

  Future<void> _openUnreadPayments() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const FailedParsesPage()),
    );
  }

  void _showReparseResultSnackBar(AccountReparseDebugResult result) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(result.completionMessage),
        duration: const Duration(seconds: 8),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Show',
          onPressed: () {
            unawaited(
              _handleAccountReparseResultNotification(
                OpenAccountReparseResultIntent(result.id),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openAccountReparseResult(String resultId) async {
    if (!mounted) return;

    final result =
        await AccountReparseResultService.instance.getResult(resultId);
    if (!mounted) return;

    if (result == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Reparse details are no longer available.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountReparseResultPage(result: result),
      ),
    );
  }

  void _openSharedExpensesFromNotification(OpenSharedExpensesIntent intent) {
    if (!mounted) return;
    if (_currentIndex != _sharedIndex) {
      _onTabSelected(_sharedIndex);
    }
    final groupId = intent.groupId?.trim();
    if (groupId == null || groupId.isEmpty || !intent.openActivities) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sharedExpenseNavigationController.openActivitiesForGroup(groupId);
    });
  }

  Future<void> _showQuickAccessAccountsSheet() async {
    final quickAccessAccounts = await _userAccountRepo.getUserAccounts();
    if (!mounted) return;

    final userAccounts = await _accountRepo.getAccounts();
    if (!mounted) return;

    final configuredBanks = await _bankConfigService.getBanks();
    if (!mounted) return;

    final banksById = <int, Bank>{
      for (final bank in configuredBanks) bank.id: bank,
    };
    for (final bank in AllBanksFromAssets.getAllBanks()) {
      banksById.putIfAbsent(bank.id, () => bank);
    }
    final sortedQuickAccessAccounts = List<UserAccount>.from(
      quickAccessAccounts,
    )..sort(
        (left, right) => compareAccountDisplayFields(
          leftBankId: left.bankId,
          rightBankId: right.bankId,
          leftHolderName: left.accountHolderName,
          rightHolderName: right.accountHolderName,
          leftAccountNumber: left.accountNumber,
          rightAccountNumber: right.accountNumber,
          bankNameForId: (bankId) => banksById[bankId]?.name ?? 'Bank $bankId',
        ),
      );
    final sortedUserAccounts = userAccounts
        .where((account) => account.bank != CashConstants.bankId)
        .toList(growable: true)
      ..sort(
        (left, right) => compareAccountDisplayFields(
          leftBankId: left.bank,
          rightBankId: right.bank,
          leftHolderName: left.accountHolderName,
          rightHolderName: right.accountHolderName,
          leftAccountNumber: left.accountNumber,
          rightAccountNumber: right.accountNumber,
          bankNameForId: (bankId) => banksById[bankId]?.name ?? 'Bank $bankId',
        ),
      );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return _QuickAccessAccountsSheet(
          quickAccessAccounts: sortedQuickAccessAccounts,
          userAccounts: sortedUserAccounts,
          banksById: banksById,
          onManageAccounts: () {
            Navigator.of(sheetContext).pop();
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AccountsPage()),
            );
          },
          onCopyAccount: (account) {
            Navigator.of(sheetContext).pop();
            unawaited(_copyAccountNumber(account.accountNumber));
          },
          onCopyUserAccount: (account) async {
            // Asked over this sheet, so closing the question leads back here.
            final number = await fullAccountNumber(
              sheetContext,
              bankId: account.bank,
              accountNumber: account.accountNumber,
            );
            if (number == null || !sheetContext.mounted) return;
            Navigator.of(sheetContext).pop();
            await _copyAccountNumber(number);
          },
        );
      },
    );
  }

  Future<void> _copyAccountNumber(String accountNumber) async {
    final isHidden = hasHiddenDigits(accountNumber);
    if (!isHidden) await Clipboard.setData(ClipboardData(text: accountNumber));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isHidden
              ? context.l10nTextRead(
                  "Some digits of this number are hidden, so it can't be "
                  'copied.',
                )
              : '$accountNumber ${context.l10nTextRead('copied to clipboard')}',
        ),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: isHidden ? 4 : 2),
      ),
    );
  }

  Future<void> _onProfileLongPressAt(Rect anchorRect) async {
    final profiles = await _profileRepo.getProfiles();
    final activeProfileId = await _profileRepo.getActiveProfileId();
    if (!mounted || profiles.isEmpty) return;

    final selectedProfileId = await _showProfilePickerMenu(
      anchorRect: anchorRect,
      profiles: profiles,
      activeProfileId: activeProfileId,
    );

    if (selectedProfileId == null || selectedProfileId == activeProfileId) {
      return;
    }

    final selected = profiles.where((p) => p.id == selectedProfileId).toList();
    await AccountOwnershipService.instance.switchActiveProfile(
      selectedProfileId,
    );
    if (!mounted) return;

    final txProvider = Provider.of<TransactionProvider>(context, listen: false);
    final budgetProvider = Provider.of<BudgetProvider>(context, listen: false);
    await txProvider.loadData();
    await budgetProvider.loadBudgets();

    if (!mounted) return;
    setState(() {
      _activeProfileId = selectedProfileId;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          selected.isNotEmpty
              ? 'Switched to ${selected.first.name}'
              : 'Profile switched',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<int?> _showProfilePickerMenu({
    required Rect anchorRect,
    required List<Profile> profiles,
    required int? activeProfileId,
  }) async {
    final overlayBox =
        Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (overlayBox == null) return null;

    const rowHeight = 48.0;
    const menuVerticalGap = 8.0;
    final visibleProfiles = profiles.where((p) => p.id != null).toList();
    final anchorTopLeft = overlayBox.globalToLocal(anchorRect.topLeft);
    final anchorBottomRight = overlayBox.globalToLocal(anchorRect.bottomRight);
    final anchorRectInOverlay = Rect.fromPoints(
      anchorTopLeft,
      anchorBottomRight,
    ).inflate(4);
    final estimatedMenuHeight = (visibleProfiles.length * rowHeight) + 16.0;
    final menuTop =
        (anchorRectInOverlay.top - estimatedMenuHeight - menuVerticalGap)
            .clamp(8.0, overlayBox.size.height - estimatedMenuHeight - 8.0)
            .toDouble();
    final menuAnchorRect = Rect.fromLTWH(
      anchorRectInOverlay.left,
      menuTop,
      anchorRectInOverlay.width,
      0,
    );

    final selected = await showMenu<int>(
      context: context,
      color: AppColors.cardColor(context),
      elevation: 10,
      position: RelativeRect.fromRect(
        menuAnchorRect,
        Offset.zero & overlayBox.size,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      items: visibleProfiles.map((profile) {
        final profileId = profile.id!;
        final isActive = profileId == activeProfileId;
        return PopupMenuItem<int>(
          value: profileId,
          height: rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isActive
                      ? AppColors.accent(context)
                      : AppColors.mutedFill(context),
                ),
                alignment: Alignment.center,
                child: Text(
                  _profileInitials(profile.name),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isActive
                        ? AppColors.onAccent(context)
                        : AppColors.textSecondary(context),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  profile.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                    color: AppColors.textPrimary(context),
                  ),
                ),
              ),
              if (isActive)
                Icon(
                  AppIcons.check_rounded,
                  size: 16,
                  color: AppColors.accent(context),
                ),
            ],
          ),
        );
      }).toList(growable: false),
    );

    return selected;
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAuthenticated) {
      return RedesignLockScreen(onUnlock: _authenticateIfAvailable);
    }

    return ValueListenableBuilder<bool>(
      valueListenable: _homeToolsMenuOpenNotifier,
      builder: (context, isHomeToolsMenuOpen, child) {
        final showHomeToolsOverlay =
            _currentIndex == _homeIndex && isHomeToolsMenuOpen;
        final overlayColor = _homeToolsOverlayColor(context);
        final topSafeHeight = MediaQuery.paddingOf(context).top;

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: _systemOverlayStyleForToolsMenu(
            context: context,
            showOverlay: showHomeToolsOverlay,
          ),
          child: Stack(
            children: [
              SafeArea(
                bottom: false,
                // ignore: deprecated_member_use
                child: WillPopScope(
                  onWillPop: () async {
                    if (_currentIndex == _budgetIndex) {
                      final handled =
                          _budgetPageKey.currentState?.handleSystemBack() ??
                              false;
                      if (handled) return false;
                    }
                    if (_currentIndex == _sharedIndex) {
                      final handled =
                          _sharedExpenseNavigationController.handleSystemBack();
                      if (handled) return false;
                    }
                    if (_currentIndex != _homeIndex) {
                      _onTabSelected(_homeIndex);
                      return false;
                    }
                    return true;
                  },
                  child: Scaffold(
                    extendBody: true,
                    body: AnimatedBuilder(
                      animation: _directPageTransitionController,
                      child: PageView(
                        controller: _pageController,
                        physics: const PageScrollPhysics(),
                        onPageChanged: (index) {
                          _homeToolsMenuOpenNotifier.value = false;
                          if (_currentIndex == index || !mounted) return;
                          setState(() {
                            _currentIndex = index;
                          });
                          if (index == _sharedIndex) {
                            _sharedExpenseNavigationController.refresh();
                          }
                        },
                        children: [
                          RedesignHomePage(
                            toolsMenuOpenNotifier: _homeToolsMenuOpenNotifier,
                          ),
                          RedesignMoneyPage(key: _moneyPageKey),
                          RedesignBudgetPage(key: _budgetPageKey),
                          RedesignSharedExpensesPage(
                            navigationController:
                                _sharedExpenseNavigationController,
                            fabController: _sharedExpenseFabController,
                          ),
                          RedesignSettingsPage(
                            key: ValueKey(
                              'settings-${_activeProfileId ?? 'none'}',
                            ),
                          ),
                        ],
                      ),
                      builder: (context, child) {
                        final progress = Curves.easeOutCubic.transform(
                          _directPageTransitionController.value,
                        );

                        return ClipRect(
                          child: FractionalTranslation(
                            translation: Offset(
                              _directPageTransitionDirection *
                                  (1 - progress) *
                                  0.12,
                              0,
                            ),
                            child: Opacity(
                              opacity: 0.88 + (0.12 * progress),
                              child: child,
                            ),
                          ),
                        );
                      },
                    ),
                    floatingActionButtonLocation:
                        FloatingActionButtonLocation.endFloat,
                    floatingActionButton: _SharedExpensesShellFab(
                      controller: _sharedExpenseFabController,
                      visible: _currentIndex == _sharedIndex,
                    ),
                    bottomNavigationBar: Stack(
                      children: [
                        RedesignBottomNav(
                          currentIndex: _currentIndex,
                          pageController: _pageController,
                          onTap: _onTabSelected,
                          onMoneyLongPress: _showQuickCashSheet,
                          onSharedLongPress: _showQuickAccessAccountsSheet,
                          onProfileLongPressAt: _onProfileLongPressAt,
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            ignoring: !showHomeToolsOverlay,
                            child: AnimatedOpacity(
                              opacity: showHomeToolsOverlay ? 1 : 0,
                              duration: const Duration(milliseconds: 160),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  _homeToolsMenuOpenNotifier.value = false;
                                },
                                child: ColoredBox(color: overlayColor),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: topSafeHeight,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: showHomeToolsOverlay ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: ColoredBox(color: overlayColor),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SharedExpensesShellFab extends StatelessWidget {
  final SharedExpenseFabController controller;
  final bool visible;

  const _SharedExpensesShellFab({
    required this.controller,
    required this.visible,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final config = controller.config;
        if (config == null) return const SizedBox.shrink();
        return SharedExpenseFabButton(config: config);
      },
    );
  }
}

/// The Account Hub, for tests.
@visibleForTesting
Widget accountHubSheet({
  required List<UserAccount> quickAccessAccounts,
  required List<Account> userAccounts,
  required Map<int, Bank> banksById,
  required ValueChanged<Account> onCopyUserAccount,
}) =>
    _QuickAccessAccountsSheet(
      quickAccessAccounts: quickAccessAccounts,
      userAccounts: userAccounts,
      banksById: banksById,
      onManageAccounts: () {},
      onCopyAccount: (_) {},
      onCopyUserAccount: onCopyUserAccount,
    );

class _QuickAccessAccountsSheet extends StatefulWidget {
  final List<UserAccount> quickAccessAccounts;
  final List<Account> userAccounts;
  final Map<int, Bank> banksById;
  final VoidCallback onManageAccounts;
  final ValueChanged<UserAccount> onCopyAccount;
  final ValueChanged<Account> onCopyUserAccount;

  const _QuickAccessAccountsSheet({
    required this.quickAccessAccounts,
    required this.userAccounts,
    required this.banksById,
    required this.onManageAccounts,
    required this.onCopyAccount,
    required this.onCopyUserAccount,
  });

  @override
  State<_QuickAccessAccountsSheet> createState() =>
      _QuickAccessAccountsSheetState();
}

class _QuickAccessAccountsSheetState extends State<_QuickAccessAccountsSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  int _selectedTabIndex = 0;
  late List<Account> _userAccounts = widget.userAccounts;

  /// Short numbers that the user typed once more: they are whole.
  final Set<String> _wholeNumbers = <String>{};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index == _selectedTabIndex) return;
      if (!mounted) return;
      setState(() => _selectedTabIndex = _tabController.index);
      if (_selectedTabIndex != 0) {
        FocusScope.of(context).unfocus();
      }
    });
    _searchController.addListener(() {
      if (!mounted) return;
      setState(() {
        _query = _searchController.text.trim().toLowerCase();
      });
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  List<UserAccount> get _filteredQuickAccessAccounts {
    if (_query.isEmpty) return widget.quickAccessAccounts;
    return widget.quickAccessAccounts.where((account) {
      final bank = widget.banksById[account.bankId];
      return _matchesQuery(
        bankName: bank?.name,
        bankShortName: bank?.shortName,
        accountNumber: account.accountNumber,
        holderName: account.accountHolderName,
      );
    }).toList(growable: false);
  }

  bool _hasWholeNumber(Account account) =>
      account.hasWholeNumber || _wholeNumbers.contains(account.accountNumber);

  /// Not in the QR code: Totals doesn't have their whole number.
  List<Account> get _accountsWithoutNumber => [
        for (final account in _userAccounts)
          if (!_hasWholeNumber(account)) account,
      ];

  /// Asks for the whole number of [account], which then is in the QR code.
  Future<void> _addToQrCode(Account account) async {
    final number = await fullAccountNumber(
      context,
      bankId: account.bank,
      accountNumber: account.accountNumber,
    );
    if (number == null) return;
    final accounts = await AccountRepository().getAccounts();
    if (!mounted) return;
    setState(() {
      _wholeNumbers.add(number);
      _userAccounts = [
        for (final own in _userAccounts)
          if (identical(own, account))
            accounts
                    .where((candidate) =>
                        candidate.bank == own.bank &&
                        candidate.accountNumber == number)
                    .firstOrNull ??
                own
          else
            own,
      ];
    });
  }

  bool _matchesQuery({
    required String accountNumber,
    required String holderName,
    String? bankName,
    String? bankShortName,
  }) {
    return accountNumber.toLowerCase().contains(_query) ||
        holderName.toLowerCase().contains(_query) ||
        (bankName ?? '').toLowerCase().contains(_query) ||
        (bankShortName ?? '').toLowerCase().contains(_query);
  }

  AccountSharePayload? get _sharePayload {
    final accounts = _userAccounts.where(_hasWholeNumber).toList();
    final name = accounts
        .map((account) => account.accountHolderName.trim())
        .firstWhere((name) => name.isNotEmpty, orElse: () => '');
    if (name.isEmpty) return null;

    final entries = accounts
        .map(
          (account) => AccountShareEntry(
            bankId: account.bank,
            accountNumber: account.accountNumber,
            name: account.accountHolderName.trim(),
          ),
        )
        .toList(growable: false);
    if (entries.isEmpty) return null;

    return AccountSharePayload(name: name, accounts: entries);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final theme = Theme.of(context);
    final keyboardInset = media.viewInsets.bottom;
    final bottomSafeArea = media.viewPadding.bottom;
    final keyboardLiftBuffer = keyboardInset > 0 ? 28.0 : 0.0;
    final actionBottomGap =
        keyboardInset > 0 ? 4.0 : (media.size.height * 0.014).clamp(8.0, 14.0);
    final actionTopGap = keyboardInset > 0 ? 12.0 : 20.0;
    final sheetHeight = media.size.height * 0.82;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => FocusScope.of(context).unfocus(),
      child: SafeArea(
        top: false,
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          padding: EdgeInsets.only(
            bottom: keyboardInset + keyboardLiftBuffer,
          ),
          child: Container(
            height: sheetHeight,
            decoration: BoxDecoration(
              color: AppColors.cardColor(context),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: AppColors.borderColor(context)),
              boxShadow: [
                BoxShadow(
                  color: AppColors.black.withValues(alpha: 0.12),
                  blurRadius: 24,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 48,
                      height: 5,
                      decoration: BoxDecoration(
                        color: AppColors.mutedFill(context),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          gradient: LinearGradient(
                            colors: [
                              AppColors.blue.withValues(alpha: 0.18),
                              AppColors.accent(context).withValues(alpha: 0.12),
                            ],
                          ),
                        ),
                        child: const Icon(
                          AppIcons.account_balance_outlined,
                          color: AppColors.blue,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.l10nText('Account Hub'),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary(context),
                              ),
                            ),
                            // if (isQuickTab) ...[
                            //   const SizedBox(height: 2),
                            //   Text(
                            //     'Search and copy saved quick-access accounts.',
                            //     style: theme.textTheme.bodySmall?.copyWith(
                            //       color: AppColors.textSecondary(context),
                            //     ),
                            //   ),
                            // ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color:
                          AppColors.mutedFill(context).withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.all(3),
                    child: TabBar(
                      controller: _tabController,
                      indicator: BoxDecoration(
                        color: AppColors.accentFill(context),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.accentFill(context)
                                .withValues(alpha: 0.2),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      indicatorSize: TabBarIndicatorSize.tab,
                      dividerColor: Colors.transparent,
                      labelColor: AppColors.onAccent(context),
                      unselectedLabelColor: AppColors.textSecondary(context),
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                      unselectedLabelStyle: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                      padding: EdgeInsets.zero,
                      labelPadding: EdgeInsets.zero,
                      splashBorderRadius: BorderRadius.circular(8),
                      onTap: (index) {
                        if (index != 0) {
                          FocusScope.of(context).unfocus();
                        }
                      },
                      tabs: [
                        Tab(height: 34, text: context.l10nText('Quick')),
                        Tab(height: 34, text: context.l10nText('Mine')),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: _QuickAccessAccountsTab(
                            accounts: _filteredQuickAccessAccounts,
                            totalAccountCount:
                                widget.quickAccessAccounts.length,
                            banksById: widget.banksById,
                            searchController: _searchController,
                            query: _query,
                            onCopyAccount: widget.onCopyAccount,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: _UserAccountsTab(
                            accounts: _userAccounts,
                            withoutNumber: _accountsWithoutNumber,
                            banksById: widget.banksById,
                            payload: _sharePayload,
                            onCopyAccount: widget.onCopyUserAccount,
                            onAddToQrCode: _addToQrCode,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_selectedTabIndex == 0) ...[
                    SizedBox(height: actionTopGap),
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: bottomSafeArea + actionBottomGap,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const ValueKey<String>(
                            'quick-access-manage-accounts',
                          ),
                          onPressed: widget.onManageAccounts,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.accent(context),
                            foregroundColor: AppColors.onAccent(context),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: Text(
                            context.l10nText(
                              widget.quickAccessAccounts.isEmpty
                                  ? 'Add Accounts'
                                  : 'Manage Accounts',
                            ),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ] else
                    const SizedBox(height: 18),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickAccessAccountsTab extends StatelessWidget {
  final List<UserAccount> accounts;
  final int totalAccountCount;
  final Map<int, Bank> banksById;
  final TextEditingController searchController;
  final String query;
  final ValueChanged<UserAccount> onCopyAccount;

  const _QuickAccessAccountsTab({
    required this.accounts,
    required this.totalAccountCount,
    required this.banksById,
    required this.searchController,
    required this.query,
    required this.onCopyAccount,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasAccounts = accounts.isNotEmpty;

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.zero,
      children: [
        const SizedBox(height: 14),
        _QuickAccessAccountsSearchField(
          controller: searchController,
          query: query,
        ),
        const SizedBox(height: 12),
        Text(
          hasAccounts
              ? context.l10nText(
                  'Saved quick-access accounts. Tap any row to copy and close.',
                )
              : context.l10nText('No saved quick-access accounts yet.'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textSecondary(context),
          ),
        ),
        const SizedBox(height: 12),
        if (hasAccounts)
          for (int index = 0; index < accounts.length; index++) ...[
            _QuickAccessAccountTile(
              account: accounts[index],
              bank: banksById[accounts[index].bankId],
              onTap: () => onCopyAccount(accounts[index]),
            ),
            if (index != accounts.length - 1) const SizedBox(height: 10),
          ]
        else
          const _EmptyAccountsState(
            title: 'Nothing saved for quick access',
            subtitle:
                'Add bank accounts from the Tools screen and they will show up here.',
          ),
        if (hasAccounts) ...[
          const SizedBox(height: 12),
          Text(
            '${context.l10nText('Showing')} ${accounts.length} ${context.l10nText('of')} $totalAccountCount ${context.l10nText(totalAccountCount == 1 ? 'saved account' : 'saved accounts')}.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textTertiary(context),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _QuickAccessAccountsSearchField extends StatelessWidget {
  final TextEditingController controller;
  final String query;

  const _QuickAccessAccountsSearchField({
    required this.controller,
    required this.query,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: context.l10nText('Search accounts, banks, or names'),
        prefixIcon: Icon(
          Icons.search_rounded,
          color: AppColors.textTertiary(context),
        ),
        suffixIcon: query.isEmpty
            ? null
            : IconButton(
                onPressed: controller.clear,
                icon: const Icon(Icons.close_rounded),
              ),
        filled: true,
        fillColor: AppColors.surfaceColor(context),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

class _UserAccountsTab extends StatelessWidget {
  final List<Account> accounts;
  final List<Account> withoutNumber;
  final Map<int, Bank> banksById;
  final AccountSharePayload? payload;
  final ValueChanged<Account> onCopyAccount;
  final ValueChanged<Account> onAddToQrCode;

  const _UserAccountsTab({
    required this.accounts,
    required this.withoutNumber,
    required this.banksById,
    required this.payload,
    required this.onCopyAccount,
    required this.onAddToQrCode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasAccounts = accounts.isNotEmpty;
    final sharedCount = accounts.length - withoutNumber.length;

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        const SizedBox(height: 14),
        Text(
          hasAccounts
              ? context.l10nText(
                  'Registered accounts used across your profile.',
                )
              : context.l10nText('No registered accounts yet.'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textSecondary(context),
          ),
        ),
        const SizedBox(height: 12),
        _AccountsQrCard(
          payload: payload,
          withoutNumber: withoutNumber,
          onAddToQrCode: onAddToQrCode,
        ),
        const SizedBox(height: 12),
        if (hasAccounts)
          for (int index = 0; index < accounts.length; index++) ...[
            _UserAccountTile(
              account: accounts[index],
              bank: banksById[accounts[index].bank],
              onCopy: () => onCopyAccount(accounts[index]),
            ),
            if (index != accounts.length - 1) const SizedBox(height: 10),
          ]
        else
          const _EmptyAccountsState(
            title: 'No registered accounts',
            subtitle:
                'Once your accounts are added to Totals, they will appear here and in the QR section above.',
          ),
        if (sharedCount > 0) ...[
          const SizedBox(height: 12),
          Text(
            '$sharedCount ${context.l10nText(sharedCount == 1 ? 'registered account' : 'registered accounts')} ${context.l10nText('available for sharing')}.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textTertiary(context),
            ),
          ),
        ],
      ],
    );
  }
}

class _AccountsQrCard extends StatelessWidget {
  final AccountSharePayload? payload;
  final List<Account> withoutNumber;
  final ValueChanged<Account> onAddToQrCode;

  const _AccountsQrCard({
    required this.payload,
    required this.withoutNumber,
    required this.onAddToQrCode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasData = payload != null;
    final count = payload?.accounts.length ?? 0;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surfaceColor(context),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Column(
        children: [
          Text(
            payload?.name ?? context.l10nText('Share Your Accounts'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary(context),
            ),
          ),
          if (hasData || withoutNumber.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              hasData
                  ? '$count ${context.l10nText(count == 1 ? 'account' : 'accounts')} ${context.l10nText('included')}'
                  : context.l10nText('No QR data available yet'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary(context),
              ),
            ),
          ],
          const SizedBox(height: 18),
          if (hasData)
            AccountShareQrCode(
              data: AccountSharePayload.encode(payload!),
              fallback: Text(
                context.l10nText('Too much data to render QR'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary(context),
                ),
              ),
            )
          else
            Container(
              width: 220,
              height: 220,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.cardColor(context),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.borderColor(context)),
              ),
              padding: const EdgeInsets.all(20),
              child: Text(
                context.l10nText(
                  withoutNumber.isEmpty
                      ? 'Add accounts first, then long-press Tools again to see your QR here.'
                      : 'Your QR code needs your full account number.',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary(context),
                ),
              ),
            ),
          if (withoutNumber.isNotEmpty) const SizedBox(height: 10),
          for (final account in withoutNumber)
            TextButton(
              onPressed: () => onAddToQrCode(account),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.accent(context),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                textStyle: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 13,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(
                context.l10nFilled(
                  'Type the full number of {number} to add it.',
                  {'number': account.accountNumber},
                ),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}

class _QuickAccessAccountTile extends StatelessWidget {
  final UserAccount account;
  final Bank? bank;
  final VoidCallback onTap;

  const _QuickAccessAccountTile({
    required this.account,
    required this.bank,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: AppColors.surfaceColor(context),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.borderColor(context)),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: AppColors.mutedFill(context),
                  borderRadius: BorderRadius.circular(14),
                ),
                clipBehavior: Clip.antiAlias,
                child: bank == null
                    ? Icon(
                        AppIcons.account_balance_outlined,
                        color: AppColors.textSecondary(context),
                      )
                    : Image.asset(
                        bank!.image,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Icon(
                          AppIcons.account_balance_outlined,
                          color: AppColors.textSecondary(context),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10nText(
                        bank?.shortName ?? bank?.name ?? 'Unknown Bank',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      account.accountHolderName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary(context),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      account.accountNumber,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                        color: AppColors.textPrimary(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.cardColor(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderColor(context)),
                ),
                child: Icon(
                  Icons.content_copy_rounded,
                  size: 18,
                  color: AppColors.textSecondary(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UserAccountTile extends StatelessWidget {
  final Account account;
  final Bank? bank;
  final VoidCallback onCopy;

  const _UserAccountTile({
    required this.account,
    required this.bank,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceColor(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: AppColors.mutedFill(context),
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: bank == null
                ? Icon(
                    AppIcons.account_balance_outlined,
                    color: AppColors.textSecondary(context),
                  )
                : Image.asset(
                    bank!.image,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Icon(
                      AppIcons.account_balance_outlined,
                      color: AppColors.textSecondary(context),
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10nText(
                    bank?.shortName ?? bank?.name ?? 'Unknown Bank',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary(context),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  account.accountHolderName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary(context),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  account.accountNumber,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.3,
                    color: AppColors.textPrimary(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.cardColor(context),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.borderColor(context)),
            ),
            child: IconButton(
              onPressed: onCopy,
              splashRadius: 18,
              icon: Icon(
                Icons.content_copy_rounded,
                size: 18,
                color: AppColors.textSecondary(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyAccountsState extends StatelessWidget {
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _EmptyAccountsState({
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surfaceColor(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            AppIcons.account_balance_outlined,
            size: 28,
            color: AppColors.textTertiary(context),
          ),
          const SizedBox(height: 10),
          Text(
            context.l10nText(title),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary(context),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10nText(subtitle),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary(context),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: onAction,
              child: Text(context.l10nText(actionLabel!)),
            ),
          ],
        ],
      ),
    );
  }
}
