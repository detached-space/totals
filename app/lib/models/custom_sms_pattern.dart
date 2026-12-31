import 'package:totals/models/sms_pattern.dart';

/// An SMS pattern the user taught the app from one of their own messages.
class CustomSmsPattern {
  static const String descriptionPrefix = 'Custom: ';

  final int? id;
  final int bankId;

  /// Sender address the example came from.
  final String senderId;
  final String regex;

  /// CREDIT or DEBIT.
  final String type;

  /// The example with its values as placeholders, e.g.
  /// `debited with ETB {amount} to {name}`.
  final String skeleton;
  final bool hasAccount;

  /// The message the pattern was taught from. Stays on the device.
  final String exampleBody;
  final DateTime createdAt;

  const CustomSmsPattern({
    this.id,
    required this.bankId,
    required this.senderId,
    required this.regex,
    required this.type,
    required this.skeleton,
    required this.hasAccount,
    required this.exampleBody,
    required this.createdAt,
  });

  bool get isCredit => type == 'CREDIT';

  SmsPattern toSmsPattern() {
    return SmsPattern(
      bankId: bankId,
      senderId: senderId,
      regex: regex,
      type: type,
      description: '$descriptionPrefix$skeleton',
      refRequired: false,
      hasAccount: hasAccount,
    );
  }

  factory CustomSmsPattern.fromRow(Map<String, Object?> row) {
    final description = (row['description'] as String?) ?? '';
    return CustomSmsPattern(
      id: row['id'] as int?,
      bankId: row['bankId'] as int,
      senderId: (row['senderId'] as String?) ?? '',
      regex: row['regex'] as String,
      type: (row['type'] as String?) ?? 'DEBIT',
      skeleton: description.startsWith(descriptionPrefix)
          ? description.substring(descriptionPrefix.length)
          : description,
      hasAccount: row['hasAccount'] == 1,
      exampleBody: (row['exampleBody'] as String?) ?? '',
      createdAt: DateTime.tryParse((row['createdAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, Object?> toRow() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'bankId': bankId,
      'senderId': senderId,
      'regex': regex,
      'type': type,
      'description': '$descriptionPrefix$skeleton',
      'hasAccount': hasAccount ? 1 : 0,
      'exampleBody': exampleBody,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  /// For backups. The id stays out: the phone it's restored on gives its
  /// own.
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'bankId': bankId,
      'senderId': senderId,
      'regex': regex,
      'type': type,
      'skeleton': skeleton,
      'hasAccount': hasAccount,
      'exampleBody': exampleBody,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  /// From a backup, or null when the entry can't be a pattern: no bank, or
  /// a regex that doesn't compile or read an amount.
  static CustomSmsPattern? tryFromJson(Map<String, dynamic> json) {
    final bankId = json['bankId'];
    final regex = json['regex'];
    if (bankId is! int || regex is! String || regex.trim().isEmpty) {
      return null;
    }
    try {
      RegExp(regex, caseSensitive: false, multiLine: true, dotAll: true);
    } on FormatException {
      return null;
    }
    if (!regex.contains('(?<amount>')) return null;
    final hasAccount = json['hasAccount'];
    return CustomSmsPattern(
      bankId: bankId,
      senderId: json['senderId']?.toString() ?? '',
      regex: regex,
      type: json['type']?.toString().toUpperCase() == 'CREDIT'
          ? 'CREDIT'
          : 'DEBIT',
      skeleton: json['skeleton']?.toString() ?? '',
      hasAccount: hasAccount == true || hasAccount == 1,
      exampleBody: json['exampleBody']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
