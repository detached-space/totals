import 'package:shared_preferences/shared_preferences.dart';

/// Whether the film shows amounts, kept from one time to the next.
class WrappedPreferences {
  WrappedPreferences(this._store);
  final SharedPreferences _store;
  bool get amounts => _store.getBool('wrapped.amounts') ?? true;
  set amounts(bool value) => _store.setBool('wrapped.amounts', value).ignore();
}
