import 'package:flutter/foundation.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ProfileDoubleTapAction {
  lock,
  doNothing,
}

enum ToolsFabItem {
  quickAccounts,
  verifyPayments,
  loans,
  spendingMap,
  failedParsings,
  teachBank,
  dataSync,
  webDashboard,
}

class AdvancedSettingsService {
  AdvancedSettingsService._();

  static final AdvancedSettingsService instance = AdvancedSettingsService._();

  static const String _profileDoubleTapActionKey =
      'redesign_profile_double_tap_action';
  static const String _toolsFabItemsKey = 'redesign_tools_fab_items';
  static const String _toolsFabKnownItemsKey = 'redesign_tools_fab_known_items';
  static const String _telegramBackupEnabledKey =
      'advanced_telegram_backup_enabled';
  static const String _telegramBackupConsentVersionKey =
      'advanced_telegram_backup_consent_version';
  static const String _spendingMapEnabledKey = 'advanced_spending_map_enabled';
  static const int currentTelegramBackupConsentVersion = 2;
  static const Set<ToolsFabItem> defaultToolsFabItems = {
    ToolsFabItem.quickAccounts,
    ToolsFabItem.verifyPayments,
    ToolsFabItem.loans,
    ToolsFabItem.failedParsings,
    ToolsFabItem.teachBank,
    ToolsFabItem.webDashboard,
  };

  /// The tools from before any were added to the menu. A selection saved back
  /// then gets each newer default tool once; after that, the user's choice
  /// stands.
  static const Set<ToolsFabItem> _originalToolsFabItems = {
    ToolsFabItem.quickAccounts,
    ToolsFabItem.verifyPayments,
    ToolsFabItem.loans,
    ToolsFabItem.spendingMap,
    ToolsFabItem.failedParsings,
    ToolsFabItem.dataSync,
    ToolsFabItem.webDashboard,
  };

  final ValueNotifier<ProfileDoubleTapAction> profileDoubleTapAction =
      ValueNotifier<ProfileDoubleTapAction>(ProfileDoubleTapAction.lock);
  final ValueNotifier<Set<ToolsFabItem>> toolsFabItems =
      ValueNotifier<Set<ToolsFabItem>>(defaultToolsFabItems);
  final ValueNotifier<bool> telegramBackupEnabled = ValueNotifier<bool>(false);
  final ValueNotifier<int> telegramBackupConsentVersion = ValueNotifier<int>(0);
  final ValueNotifier<bool> spendingMapEnabled = ValueNotifier<bool>(false);

  bool _loaded = false;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await reload();
  }

  Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    await CustomPatternConstants.load();
    final raw = prefs.getString(_profileDoubleTapActionKey);
    profileDoubleTapAction.value = _fromStorage(raw);
    spendingMapEnabled.value = prefs.getBool(_spendingMapEnabledKey) ?? false;
    final storedTools = prefs.getStringList(_toolsFabItemsKey);
    var tools = _toolsFabItemsFromStorage(
      storedTools,
      spendingMapEnabled: spendingMapEnabled.value,
    );
    final knownTools = prefs.getStringList(_toolsFabKnownItemsKey);
    final newTools = defaultToolsFabItems.difference(
      knownTools == null
          ? _originalToolsFabItems
          : knownTools
              .map(_toolsFabItemFromStorage)
              .whereType<ToolsFabItem>()
              .toSet(),
    );
    if (newTools.isNotEmpty && storedTools != null && storedTools.isNotEmpty) {
      tools = _normalizeToolsFabItems(
        {...tools, ...newTools},
        spendingMapEnabled: spendingMapEnabled.value,
      );
      await prefs.setStringList(
        _toolsFabItemsKey,
        tools.map(_toolsFabItemToStorage).toList(growable: false),
      );
    }
    if (knownTools == null || newTools.isNotEmpty) {
      await _rememberKnownToolsFabItems(prefs);
    }
    toolsFabItems.value = tools;
    telegramBackupConsentVersion.value =
        prefs.getInt(_telegramBackupConsentVersionKey) ?? 0;
    final storedTelegramBackupEnabled =
        prefs.getBool(_telegramBackupEnabledKey) ?? false;
    final consentIsCurrent = telegramBackupConsentVersion.value >=
        currentTelegramBackupConsentVersion;
    telegramBackupEnabled.value =
        storedTelegramBackupEnabled && consentIsCurrent;
    if (storedTelegramBackupEnabled && !consentIsCurrent) {
      await prefs.setBool(_telegramBackupEnabledKey, false);
    }
    _loaded = true;
  }

  Future<void> setProfileDoubleTapAction(ProfileDoubleTapAction action) async {
    await ensureLoaded();
    if (profileDoubleTapAction.value == action) return;
    profileDoubleTapAction.value = action;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profileDoubleTapActionKey, _toStorage(action));
  }

  Future<void> setToolsFabItems(Set<ToolsFabItem> items) async {
    await ensureLoaded();
    final normalized = _normalizeToolsFabItems(
      items,
      spendingMapEnabled: spendingMapEnabled.value,
    );
    if (setEquals(toolsFabItems.value, normalized)) return;
    toolsFabItems.value = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _toolsFabItemsKey,
      normalized.map(_toolsFabItemToStorage).toList(growable: false),
    );
    await _rememberKnownToolsFabItems(prefs);
  }

  Future<void> _rememberKnownToolsFabItems(SharedPreferences prefs) {
    return prefs.setStringList(
      _toolsFabKnownItemsKey,
      ToolsFabItem.values.map(_toolsFabItemToStorage).toList(growable: false),
    );
  }

  Future<void> setSpendingMapEnabled(bool enabled) async {
    await ensureLoaded();
    if (spendingMapEnabled.value == enabled) return;

    spendingMapEnabled.value = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_spendingMapEnabledKey, enabled);

    final updatedTools = Set<ToolsFabItem>.of(toolsFabItems.value);
    if (enabled) {
      updatedTools.add(ToolsFabItem.spendingMap);
    } else {
      updatedTools.remove(ToolsFabItem.spendingMap);
    }
    final normalized = _normalizeToolsFabItems(
      updatedTools,
      spendingMapEnabled: enabled,
    );
    toolsFabItems.value = normalized;
    await prefs.setStringList(
      _toolsFabItemsKey,
      normalized.map(_toolsFabItemToStorage).toList(growable: false),
    );
  }

  List<ToolsFabItem> get availableToolsFabItems => ToolsFabItem.values
      .where((item) =>
          item != ToolsFabItem.teachBank || CustomPatternConstants.enabled)
      .where(
        (item) => item != ToolsFabItem.spendingMap || spendingMapEnabled.value,
      )
      .toList(growable: false);

  Future<void> setTelegramBackupEnabled(bool enabled) async {
    await ensureLoaded();
    if (telegramBackupEnabled.value == enabled) return;
    if (enabled && !hasTelegramBackupConsent) {
      throw StateError(
        'Telegram Backup cannot be enabled before consent is recorded.',
      );
    }
    telegramBackupEnabled.value = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_telegramBackupEnabledKey, enabled);
  }

  bool get hasTelegramBackupConsent =>
      telegramBackupConsentVersion.value >= currentTelegramBackupConsentVersion;

  Future<void> recordTelegramBackupConsent() async {
    await ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      _telegramBackupConsentVersionKey,
      currentTelegramBackupConsentVersion,
    );
    telegramBackupConsentVersion.value = currentTelegramBackupConsentVersion;
  }

  static ProfileDoubleTapAction _fromStorage(String? raw) {
    switch (raw) {
      case 'do_nothing':
        return ProfileDoubleTapAction.doNothing;
      case 'lock':
      default:
        return ProfileDoubleTapAction.lock;
    }
  }

  static String _toStorage(ProfileDoubleTapAction action) {
    switch (action) {
      case ProfileDoubleTapAction.lock:
        return 'lock';
      case ProfileDoubleTapAction.doNothing:
        return 'do_nothing';
    }
  }

  static Set<ToolsFabItem> _toolsFabItemsFromStorage(
    List<String>? raw, {
    required bool spendingMapEnabled,
  }) {
    if (raw == null || raw.isEmpty) {
      return _normalizeToolsFabItems(
        defaultToolsFabItems,
        spendingMapEnabled: spendingMapEnabled,
      );
    }
    return _normalizeToolsFabItems(
      raw.map(_toolsFabItemFromStorage).whereType<ToolsFabItem>().toSet(),
      spendingMapEnabled: spendingMapEnabled,
    );
  }

  static Set<ToolsFabItem> _normalizeToolsFabItems(
    Set<ToolsFabItem> items, {
    required bool spendingMapEnabled,
  }) {
    final requested = Set<ToolsFabItem>.of(
      items.isEmpty ? defaultToolsFabItems : items,
    );
    if (spendingMapEnabled) {
      requested.add(ToolsFabItem.spendingMap);
    } else {
      requested.remove(ToolsFabItem.spendingMap);
    }
    final ordered = <ToolsFabItem>{};
    for (final item in ToolsFabItem.values) {
      if (requested.contains(item)) ordered.add(item);
    }
    return Set.unmodifiable(ordered.isEmpty ? defaultToolsFabItems : ordered);
  }

  static ToolsFabItem? _toolsFabItemFromStorage(String raw) {
    switch (raw) {
      case 'quick_accounts':
        return ToolsFabItem.quickAccounts;
      case 'verify_payments':
        return ToolsFabItem.verifyPayments;
      case 'loans':
        return ToolsFabItem.loans;
      case 'spending_map':
        return ToolsFabItem.spendingMap;
      case 'failed_parsings':
        return ToolsFabItem.failedParsings;
      case 'teach_bank':
        return ToolsFabItem.teachBank;
      case 'data_sync':
        return ToolsFabItem.dataSync;
      case 'web_dashboard':
        return ToolsFabItem.webDashboard;
    }
    return null;
  }

  static String _toolsFabItemToStorage(ToolsFabItem item) {
    switch (item) {
      case ToolsFabItem.quickAccounts:
        return 'quick_accounts';
      case ToolsFabItem.verifyPayments:
        return 'verify_payments';
      case ToolsFabItem.loans:
        return 'loans';
      case ToolsFabItem.spendingMap:
        return 'spending_map';
      case ToolsFabItem.failedParsings:
        return 'failed_parsings';
      case ToolsFabItem.teachBank:
        return 'teach_bank';
      case ToolsFabItem.dataSync:
        return 'data_sync';
      case ToolsFabItem.webDashboard:
        return 'web_dashboard';
    }
  }
}
