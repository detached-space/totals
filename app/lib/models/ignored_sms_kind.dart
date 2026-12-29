/// A kind of message the user said isn't a payment: "It's not a payment or
/// transfer" while teaching, or "No" on a "Was this a transaction?"
/// notification. Messages like [exampleBody] from the same bank or sender
/// aren't offered for teaching again, and failing to read them isn't
/// reported.
class IgnoredSmsKind {
  IgnoredSmsKind({
    this.id,
    required this.scope,
    required this.sender,
    required String exampleBody,
    required this.createdAt,
  }) : exampleBody = exampleBody.trim().replaceAll(_digit, '0');

  static final RegExp _digit = RegExp(r'\d');
  static final RegExp _number = RegExp(r'\d(?:[\d.,:/*-]*\d)?');

  final int? id;

  /// Where it applies: `bank:<id>` or `sender:<name>`, like a teach source.
  final String scope;

  /// The sender of the example, normalized, so it still applies after the
  /// sender is taught as part of a bank.
  final String sender;

  /// A message of this kind, with a 0 for every digit: its words tell which
  /// kind it is. No amount, account number or code stays of a message that is
  /// no payment.
  final String exampleBody;
  final DateTime createdAt;

  /// The example for a list: "Your loan payment of ETB … is due".
  String get label => exampleBody.replaceAll(_number, '…');

  IgnoredSmsKind withId(int id) => IgnoredSmsKind(
        id: id,
        scope: scope,
        sender: sender,
        exampleBody: exampleBody,
        createdAt: createdAt,
      );

  Map<String, Object?> toRow() => <String, Object?>{
        if (id != null) 'id': id,
        'scope': scope,
        'sender': sender,
        'exampleBody': exampleBody,
        'createdAt': createdAt.toIso8601String(),
      };

  /// For backups. The id stays out: the phone it's restored on gives its
  /// own.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'scope': scope,
        'sender': sender,
        'exampleBody': exampleBody,
        'createdAt': createdAt.toIso8601String(),
      };

  /// From a backup, or null when the entry doesn't say where it applies or
  /// to what.
  static IgnoredSmsKind? tryFromJson(Map<String, dynamic> json) {
    final scope = json['scope']?.toString().trim() ?? '';
    final body = json['exampleBody']?.toString() ?? '';
    final known = scope.startsWith('bank:') || scope.startsWith('sender:');
    if (!known || body.trim().isEmpty) return null;
    return IgnoredSmsKind(
      scope: scope,
      sender: json['sender']?.toString() ?? '',
      exampleBody: body,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  factory IgnoredSmsKind.fromRow(Map<String, Object?> row) {
    return IgnoredSmsKind(
      id: row['id'] as int?,
      scope: row['scope'] as String,
      sender: row['sender'] as String,
      exampleBody: row['exampleBody'] as String,
      createdAt: DateTime.tryParse(row['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
