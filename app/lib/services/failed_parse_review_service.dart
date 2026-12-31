import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_transaction_source.dart';

class FailedParseReviewService {
  FailedParseReviewService._();

  static final FailedParseReviewService instance = FailedParseReviewService._();

  static const String _prefsKey = 'failed_parse_review_candidates_v1';

  Future<String> storeCandidate({
    required Bank bank,
    required String address,
    required String body,
    DateTime? messageDate,
  }) async {
    final timestamp = (messageDate ?? DateTime.now()).toIso8601String();
    final candidate = _PendingFailedParseReview(
      id: _buildId(address, timestamp),
      bankId: bank.id,
      bankName: bank.shortName,
      address: address,
      body: body,
      timestamp: timestamp,
    );

    final candidates = await _readCandidates();
    candidates[candidate.id] = candidate;
    await _writeCandidates(candidates);
    return candidate.id;
  }

  /// "Yes": the message goes to the list of messages Totals couldn't read,
  /// where it can be taught. Returns the question, or null when there's
  /// nothing to add it to.
  Future<FailedParseReviewQuestion?> confirmCandidate(String id) async {
    final candidates = await _readCandidates();
    final candidate = candidates.remove(id);
    await _writeCandidates(candidates);
    if (candidate == null) return null;

    final hasRegisteredAccount = (await AccountRepository().getAccounts())
        .any((account) => account.bank == candidate.bankId);
    if (!hasRegisteredAccount) return null;

    final repo = FailedParseRepository();
    final existing = await repo.getAll();
    final alreadyRecorded = existing.any(
      (item) =>
          item.reason == FailedParse.noMatchingPatternReason &&
          item.address == candidate.address &&
          item.body == candidate.body &&
          item.timestamp == candidate.timestamp,
    );
    if (alreadyRecorded) return candidate.question;

    await repo.add(
      FailedParse(
        address: candidate.address,
        body: candidate.body,
        reason: FailedParse.noMatchingPatternReason,
        timestamp: candidate.timestamp,
      ),
    );
    return candidate.question;
  }

  Future<void> discardCandidate(String id) async {
    final candidates = await _readCandidates();
    if (candidates.remove(id) == null) return;
    await _writeCandidates(candidates);
  }

  /// "No": it wasn't a transaction, so messages like it from this bank
  /// aren't asked about again. It's the same memory as "It's not a payment"
  /// while teaching a bank, and it's listed there to change later.
  ///
  /// The question is kept, with what was remembered, so [undoReject] can take
  /// the answer back: "No" is one tap in the notification shade, and a slip
  /// would otherwise hide a type of payment. Returns the question, or null
  /// when it's no longer known.
  Future<FailedParseReviewQuestion?> rejectCandidate(String id) async {
    final candidates = await _readCandidates();
    final candidate = candidates[id];
    if (candidate == null) return null;

    final (kind, isNew) = await CustomPatternService.instance.ignoreMessage(
      bankId: candidate.bankId,
      address: candidate.address,
      body: candidate.body,
    );
    // A kind that was there already isn't this answer's to take back.
    candidates[id] = candidate.withIgnoredKind(isNew ? kind.id : null);
    await _writeCandidates(candidates);
    return candidate.question;
  }

  /// Takes a "No" back: forgets what [rejectCandidate] remembered, and
  /// returns the question so it can be asked again.
  Future<FailedParseReviewQuestion?> undoReject(String id) async {
    final candidates = await _readCandidates();
    final candidate = candidates[id];
    if (candidate == null) return null;

    final kindId = candidate.ignoredKindId;
    if (kindId != null) {
      await CustomPatternService.instance.forgetIgnoredKindById(kindId);
    }
    candidates[id] = candidate.withIgnoredKind(null);
    await _writeCandidates(candidates);
    return candidate.question;
  }

  /// Forgets the questions about messages of [bankId] that are among [texts],
  /// see [SmsTransactionSource.textKey]: Totals has read those by now. Returns
  /// their ids, to take the notifications down.
  Future<List<String>> forgetRead(int bankId, Set<String> texts) async {
    final candidates = await _readCandidates();
    final read = [
      for (final candidate in candidates.values)
        if (candidate.bankId == bankId &&
            texts.contains(
              SmsTransactionSource.textKey(
                bankId: bankId,
                body: candidate.body,
              ),
            ))
          candidate.id,
    ];
    if (read.isEmpty) return read;
    read.forEach(candidates.remove);
    await _writeCandidates(candidates);
    return read;
  }

  Future<Map<String, _PendingFailedParseReview>> _readCandidates() async {
    final prefs = await SharedPreferences.getInstance();
    // A question is stored where the SMS was read and answered where the
    // notification was tapped, which can be two isolates, each with its own
    // copy of the preferences: read what's really saved.
    await prefs.reload();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, _PendingFailedParseReview>{};
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return <String, _PendingFailedParseReview>{};
      }

      final now = DateTime.now();
      final candidates = <String, _PendingFailedParseReview>{};
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final candidate = _PendingFailedParseReview.fromJson(
          Map<String, dynamic>.from(entry),
        );
        final timestamp = DateTime.tryParse(candidate.timestamp);
        if (timestamp != null && now.difference(timestamp).inDays > 14) {
          continue;
        }
        candidates[candidate.id] = candidate;
      }
      return candidates;
    } catch (_) {
      return <String, _PendingFailedParseReview>{};
    }
  }

  Future<void> _writeCandidates(
    Map<String, _PendingFailedParseReview> candidates,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(candidates.values.map((entry) => entry.toJson()).toList()),
    );
  }

  String _buildId(String address, String timestamp) {
    final timePart = timestamp.hashCode.abs().toRadixString(36);
    final addressPart = address.hashCode.abs().toRadixString(36);
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_$timePart$addressPart';
  }
}

/// What a "Was this a transaction?" notification asks about, to put the
/// notification up again, or to teach the message.
class FailedParseReviewQuestion {
  const FailedParseReviewQuestion({
    required this.id,
    required this.bankId,
    required this.bankName,
    required this.address,
    required this.body,
    this.date,
  });

  final String id;
  final int bankId;
  final String bankName;
  final String address;
  final String body;
  final DateTime? date;
}

class _PendingFailedParseReview {
  final String id;
  final int bankId;
  final String bankName;
  final String address;
  final String body;
  final String timestamp;

  /// Set once the answer was "No": the kind of message that was remembered
  /// as not a payment because of it.
  final int? ignoredKindId;

  const _PendingFailedParseReview({
    required this.id,
    required this.bankId,
    required this.bankName,
    required this.address,
    required this.body,
    required this.timestamp,
    this.ignoredKindId,
  });

  factory _PendingFailedParseReview.fromJson(Map<String, dynamic> json) {
    return _PendingFailedParseReview(
      id: (json['id'] ?? '').toString(),
      bankId: (json['bankId'] as num?)?.toInt() ?? 0,
      bankName: (json['bankName'] ?? '').toString(),
      address: (json['address'] ?? '').toString(),
      body: (json['body'] ?? '').toString(),
      timestamp: (json['timestamp'] ?? '').toString(),
      ignoredKindId: (json['ignoredKindId'] as num?)?.toInt(),
    );
  }

  FailedParseReviewQuestion get question => FailedParseReviewQuestion(
        id: id,
        bankId: bankId,
        bankName: bankName,
        address: address,
        body: body,
        date: DateTime.tryParse(timestamp),
      );

  _PendingFailedParseReview withIgnoredKind(int? kindId) =>
      _PendingFailedParseReview(
        id: id,
        bankId: bankId,
        bankName: bankName,
        address: address,
        body: body,
        timestamp: timestamp,
        ignoredKindId: kindId,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'bankId': bankId,
        'bankName': bankName,
        'address': address,
        'body': body,
        'timestamp': timestamp,
        if (ignoredKindId != null) 'ignoredKindId': ignoredKindId,
      };
}
