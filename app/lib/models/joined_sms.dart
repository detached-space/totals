/// The second SMS a bank sent about a payment. It was joined to that payment
/// instead of counting again, and it's remembered so that reading the inbox
/// another time never adds it, not even after the payment was deleted.
class JoinedSms {
  const JoinedSms({
    this.id,
    required this.bankId,
    required this.fingerprint,
    required this.textKey,
    this.messageId,
    this.receivedAt,
    required this.transactionReference,
    this.paymentFingerprint,
    this.number,
  });

  final int? id;
  final int bankId;

  /// Which SMS this is, see `SmsTransactionSource`: its fingerprint, and the
  /// key that stays the same when a long SMS lost a space on arrival.
  final String fingerprint;
  final String textKey;

  /// The id in the phone's inbox, when it was known. Another phone gives the
  /// same id to another SMS, so it never identifies one by itself.
  final String? messageId;
  final DateTime? receivedAt;

  /// The payment it belongs to, and the fingerprint of the payment's own SMS:
  /// a deleted payment can come back from the inbox with another reference.
  final String transactionReference;
  final String? paymentFingerprint;

  /// The transaction number this SMS shows. When it came second, the payment
  /// has a reference made from the date, and this is the only place that knows.
  final String? number;

  factory JoinedSms.fromRow(Map<String, Object?> row) {
    return JoinedSms(
      id: row['id'] as int?,
      bankId: row['bankId'] as int,
      fingerprint: row['fingerprint'] as String,
      textKey: row['textKey'] as String,
      messageId: row['messageId'] as String?,
      receivedAt: DateTime.tryParse(row['receivedAt'] as String? ?? ''),
      transactionReference: row['transactionReference'] as String,
      paymentFingerprint: row['paymentFingerprint'] as String?,
      number: row['number'] as String?,
    );
  }

  /// Reads a row of a backup, or null when something is missing.
  static JoinedSms? tryFromJson(Map<String, dynamic> json) {
    String? text(String key) {
      final value = json[key]?.toString().trim() ?? '';
      return value.isEmpty ? null : value;
    }

    final bankId = int.tryParse(text('bankId') ?? '');
    final fingerprint = text('fingerprint');
    final textKey = text('textKey');
    final transactionReference = text('transactionReference');
    if (bankId == null ||
        fingerprint == null ||
        textKey == null ||
        transactionReference == null) {
      return null;
    }
    return JoinedSms(
      bankId: bankId,
      fingerprint: fingerprint,
      textKey: textKey,
      messageId: text('messageId'),
      receivedAt: DateTime.tryParse(text('receivedAt') ?? ''),
      transactionReference: transactionReference,
      paymentFingerprint: text('paymentFingerprint'),
      number: text('number'),
    );
  }

  /// For a backup. The id is this phone's own.
  Map<String, dynamic> toJson() => toRow()..remove('id');

  Map<String, Object?> toRow() => <String, Object?>{
        if (id != null) 'id': id,
        'bankId': bankId,
        'fingerprint': fingerprint,
        'textKey': textKey,
        'messageId': messageId,
        'receivedAt': receivedAt?.toIso8601String(),
        'transactionReference': transactionReference,
        'paymentFingerprint': paymentFingerprint,
        'number': number,
      };
}
