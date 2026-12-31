/// An SMS that no import may bring in as a payment: the user deleted the
/// payment, or typed it in by hand before Totals could read the message.
class LeftOutSms {
  const LeftOutSms({
    this.id,
    this.profileId,
    required this.bankId,
    this.accountNumber,
    this.fingerprint,
    this.messageId,
    this.textKey,
    this.receivedAt,
    this.typedReference,
  });

  final int? id;
  final int? profileId;
  final int bankId;

  /// The account the payment was on.
  final String? accountNumber;

  /// Which SMS this is, see `SmsTransactionSource`: its fingerprint, and the
  /// key that stays the same when a long SMS lost a space on arrival. The
  /// phone's own number for it only counts without a fingerprint.
  final String? fingerprint;
  final String? messageId;
  final String? textKey;
  final DateTime? receivedAt;

  /// The payment typed in by hand that stands for it. Null when the payment
  /// was deleted.
  final String? typedReference;

  factory LeftOutSms.fromRow(Map<String, Object?> row) {
    return LeftOutSms(
      id: row['id'] as int?,
      profileId: row['profileId'] as int?,
      bankId: row['bankId'] as int,
      accountNumber: row['accountNumber'] as String?,
      fingerprint: row['fingerprint'] as String?,
      messageId: row['messageId'] as String?,
      textKey: row['textKey'] as String?,
      receivedAt: DateTime.tryParse(row['receivedAt'] as String? ?? ''),
      typedReference: row['typedReference'] as String?,
    );
  }

  /// Reads a row of a backup, or null when something is missing.
  static LeftOutSms? tryFromJson(Map<String, dynamic> json) {
    String? text(String key) {
      final value = json[key]?.toString().trim() ?? '';
      return value.isEmpty ? null : value;
    }

    final bankId = int.tryParse(text('bankId') ?? '');
    if (bankId == null) return null;
    return LeftOutSms(
      profileId: int.tryParse(text('profileId') ?? ''),
      bankId: bankId,
      accountNumber: text('accountNumber'),
      fingerprint: text('fingerprint'),
      messageId: text('messageId'),
      textKey: text('textKey'),
      receivedAt: DateTime.tryParse(text('receivedAt') ?? ''),
      typedReference: text('typedReference'),
    );
  }

  /// For a backup. The id is this phone's own.
  Map<String, dynamic> toJson() => toRow()..remove('id');

  Map<String, Object?> toRow() => <String, Object?>{
        if (id != null) 'id': id,
        'profileId': profileId,
        'bankId': bankId,
        'accountNumber': accountNumber,
        'fingerprint': fingerprint,
        'messageId': messageId,
        'textKey': textKey,
        'receivedAt': receivedAt?.toIso8601String(),
        'typedReference': typedReference,
      };
}
