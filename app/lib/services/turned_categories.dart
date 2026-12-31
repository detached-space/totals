import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The categories that payments lost when new answers turned them from money
/// out into money in, or the other way round: a category is for one of the two.
///
/// "Did money come in or go out?" is quickly answered wrong. The next answers
/// turn those payments back, and then their categories are back as well.
class TurnedCategories {
  TurnedCategories._();

  static const String _key = 'categories_before_turning_v1';

  /// Newest last. It's here so the list can't grow forever.
  static const int _max = 2000;

  static Future<Map<String, TurnedCategory>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return <String, TurnedCategory>{};
    try {
      return {
        for (final MapEntry(key: reference, value: json)
            in (jsonDecode(raw) as Map<String, dynamic>).entries)
          reference: TurnedCategory._(
            type: json['type'] as String?,
            categoryId: json['categoryId'] as int?,
            categoryIds: json['categoryIds'] as String?,
          ),
      };
    } catch (_) {
      return <String, TurnedCategory>{};
    }
  }

  /// Keeps those of [rows] from `transactions` that have a category, before
  /// their payments turn.
  static Future<void> keep(Iterable<Map<String, Object?>> rows) async {
    final lost = {
      for (final row in rows)
        if (row['categoryId'] case final int categoryId)
          '${row['reference']}': TurnedCategory._(
            type: row['type'] as String?,
            categoryId: categoryId,
            categoryIds: row['categoryIds'] as String?,
          ),
    };
    if (lost.isEmpty) return;
    final known = await load()
      ..removeWhere((reference, _) => lost.containsKey(reference));
    final all = {...known, ...lost};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        for (final MapEntry(key: reference, value: category)
            in all.entries.skip(all.length > _max ? all.length - _max : 0))
          reference: {
            'type': category.type,
            'categoryId': category.categoryId,
            'categoryIds': category.categoryIds,
          },
      }),
    );
  }
}

class TurnedCategory {
  const TurnedCategory._({
    required this.type,
    required this.categoryId,
    required this.categoryIds,
  });

  /// What the payment was then.
  final String? type;

  /// As the columns of `transactions` have them.
  final int? categoryId;
  final String? categoryIds;
}
