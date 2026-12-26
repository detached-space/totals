import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/repositories/profile_repository.dart';

/// An import that was started and not finished yet.
class UnfinishedImport {
  const UnfinishedImport._({
    required this.id,
    required this.bankId,
    required this.profileId,
    this.accountNumber,
    this.saved,
    this.newSender,
    this.changed = const <String>{},
  });

  final String id;
  final int bankId;

  /// Whose payments it is about: accounts and payments belong to a profile.
  final int? profileId;

  /// The account that was added, when it is about its first import.
  final String? accountNumber;

  /// The taught patterns whose old payments have to come in. Null for the
  /// first import of an account, which brings in everything. So does one with
  /// none, at a bank that only Totals' own patterns read.
  final List<TaughtPatternKey>? saved;

  /// The sender that became the bank's with this save, as
  /// `normalizeBankSenderToken` writes it. Totals never read a message from
  /// it, so all that it can read now has to come in.
  final String? newSender;

  /// The payments, by reference, that this gave another amount or another bank
  /// before it was cut short. Whether they are in Totals twice since is still
  /// to be looked at, and nothing about them tells that they changed.
  final Set<String> changed;

  bool get isFirstImport => saved == null;
  bool get isAboutEverything => saved?.isEmpty ?? true;

  /// Whether it is at work now or waiting for its turn, so that nothing else
  /// has to do it.
  bool get isUnderWay => UnfinishedImports._underWay.contains(id);

  /// More than a day on the list.
  bool get isOld {
    final since = int.tryParse(id.split('-').first);
    return since == null ||
        DateTime.now().difference(DateTime.fromMicrosecondsSinceEpoch(since)) >
            const Duration(days: 1);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'bankId': bankId,
        if (profileId != null) 'profileId': profileId,
        if (accountNumber != null) 'accountNumber': accountNumber,
        if (saved case final saved?)
          'saved': [for (final key in saved) key.toJson()],
        if (newSender != null) 'newSender': newSender,
        if (changed.isNotEmpty) 'changed': [...changed],
      };

  static UnfinishedImport fromJson(Map<String, dynamic> json) {
    final saved = json['saved'] as List?;
    return UnfinishedImport._(
      id: json['id'] as String,
      bankId: json['bankId'] as int,
      profileId: json['profileId'] as int?,
      accountNumber: json['accountNumber'] as String?,
      saved: saved == null
          ? null
          : [
              for (final key in saved.cast<Map<String, dynamic>>())
                TaughtPatternKey.fromJson(key),
            ],
      newSender: json['newSender'] as String?,
      changed: {...?(json['changed'] as List?)?.cast<String>()},
    );
  }
}

/// Tells one taught pattern of a bank from another. Not by its id: that
/// changes when a newer pattern goes in front of it.
class TaughtPatternKey {
  const TaughtPatternKey(this.type, this.regex);

  TaughtPatternKey.of(CustomSmsPattern pattern)
      : this(pattern.type, pattern.regex);

  final String type;
  final String regex;

  bool matches(SmsPattern pattern) =>
      pattern.type == type &&
      pattern.regex == regex &&
      pattern.description.startsWith(CustomSmsPattern.descriptionPrefix);

  Map<String, dynamic> toJson() => {'type': type, 'regex': regex};

  static TaughtPatternKey fromJson(Map<String, dynamic> json) =>
      TaughtPatternKey(json['type'] as String, json['regex'] as String);
}

/// The imports still to do, kept on the phone until they are done, so that
/// closing the app in the middle loses nothing: the next one for the bank
/// does them too.
class UnfinishedImports {
  UnfinishedImports._();

  static const String _key = 'unfinished_payment_imports_v1';
  static int _count = 0;

  static final Set<String> _underWay = <String>{};

  /// It is under way until [firstImportOver] is called.
  static Future<UnfinishedImport> addFirstImport(
    int bankId, {
    String? accountNumber,
  }) async {
    final entry = await _add(bankId, accountNumber: accountNumber);
    _underWay.add(entry.id);
    return entry;
  }

  static void firstImportOver(UnfinishedImport entry) =>
      _underWay.remove(entry.id);

  /// Written down before a save is done, so that closing the app right after
  /// is no problem either. Bringing the payments in asks for it once more.
  /// For the active profile, unless [profileId] is another one.
  static Future<void> addTaught(
    int bankId, {
    required Iterable<CustomSmsPattern> saved,
    String? newSender,
    int? profileId,
  }) async {
    String key(TaughtPatternKey key) => '${key.type} ${key.regex}';
    final keys = {
      for (final pattern in saved) key(TaughtPatternKey.of(pattern))
    };
    for (final entry in await left(bankId: bankId, profileId: profileId)) {
      if (entry.isFirstImport) continue;
      final waiting = {...entry.saved!.map(key)};
      if (waiting.length == keys.length && waiting.containsAll(keys)) return;
    }
    await _add(
      bankId,
      saved: saved,
      newSender: newSender,
      profileId: profileId,
    );
  }

  static Future<UnfinishedImport> _add(
    int bankId, {
    String? accountNumber,
    Iterable<CustomSmsPattern>? saved,
    String? newSender,
    int? profileId,
  }) async {
    final entry = UnfinishedImport._(
      id: '${DateTime.now().microsecondsSinceEpoch}-${_count++}',
      bankId: bankId,
      profileId: profileId ?? await ProfileRepository().getActiveProfileId(),
      accountNumber: accountNumber,
      saved: saved == null
          ? null
          : [for (final pattern in saved) TaughtPatternKey.of(pattern)],
      newSender: newSender,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [
      ...?prefs.getStringList(_key),
      jsonEncode(entry.toJson()),
    ]);
    return entry;
  }

  /// What's left to do for the active profile, or for [profileId], for one
  /// bank or for all.
  static Future<List<UnfinishedImport>> left({
    int? bankId,
    int? profileId,
  }) async {
    final profile = profileId ?? await ProfileRepository().getActiveProfileId();
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final raw in prefs.getStringList(_key) ?? const <String>[])
        if (_decode(raw) case final entry?
            when (bankId == null || entry.bankId == bankId) &&
                entry.profileId == profile)
          entry,
    ];
  }

  static Future<void> done(Iterable<UnfinishedImport> entries) async {
    final ids = {for (final entry in entries) entry.id};
    if (ids.isEmpty) return;
    await _keepOnly((entry) => !ids.contains(entry.id));
  }

  /// Writes down which payments [entry] is about to change.
  static Future<void> noteChanged(
    UnfinishedImport entry,
    Set<String> references,
  ) =>
      _rewrite(
        (other) => other.id == entry.id
            ? {
                ...other.toJson(),
                'changed': [
                  ...other.changed,
                  ...references.difference(other.changed)
                ],
              }
            : null,
      );

  /// When the account of a first import gets another number.
  static Future<void> moveAccount({
    required int bankId,
    required String from,
    required String to,
  }) =>
      _rewrite(
        (entry) => entry.bankId == bankId && entry.accountNumber == from
            ? {...entry.toJson(), 'accountNumber': to}
            : null,
      );

  /// [change] returns what an entry becomes, or null when it stays.
  static Future<void> _rewrite(
    Map<String, dynamic>? Function(UnfinishedImport entry) change,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = prefs.getStringList(_key);
    if (entries == null) return;
    await prefs.setStringList(_key, [
      for (final raw in entries)
        switch (_decode(raw)) {
          final entry? => switch (change(entry)) {
              final changed? => jsonEncode(changed),
              null => raw,
            },
          null => raw,
        },
    ]);
  }

  /// For when everything that was taught is cleared: the work of a save holds
  /// parts of messages. In every profile, because they share what was taught.
  static Future<void> forgetTaught() =>
      _keepOnly((entry) => entry.isFirstImport);

  static Future<void> _keepOnly(bool Function(UnfinishedImport) wanted) async {
    final prefs = await SharedPreferences.getInstance();
    final left = [
      for (final raw in prefs.getStringList(_key) ?? const <String>[])
        // One that can't be read can't be done either.
        if (_decode(raw) case final entry? when wanted(entry)) raw,
    ];
    if (left.isEmpty) {
      await prefs.remove(_key);
    } else {
      await prefs.setStringList(_key, left);
    }
  }

  static UnfinishedImport? _decode(String raw) {
    try {
      return UnfinishedImport.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}
