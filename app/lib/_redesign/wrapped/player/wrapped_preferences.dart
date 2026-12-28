import 'package:shared_preferences/shared_preferences.dart';

/// Privacy and playback settings shared by the introduction and the film.
class WrappedPreferences {
  WrappedPreferences(this._store);
  final SharedPreferences _store;
  bool get amounts => _store.getBool('wrapped.amounts') ?? true;
  bool get names => _store.getBool('wrapped.names') ?? true;
  bool get sound => _store.getBool('wrapped.sound') ?? true;
  set amounts(bool value) => _store.setBool('wrapped.amounts', value).ignore();
  set names(bool value) => _store.setBool('wrapped.names', value).ignore();
  set sound(bool value) => _store.setBool('wrapped.sound', value).ignore();
}
