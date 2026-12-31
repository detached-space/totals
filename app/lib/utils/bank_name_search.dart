/// Finds a bank by its name the way people write it: in English or Amharic,
/// with or without "Bank", and with any of the Amharic letters that sound the
/// same.
library;

import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/theme/app_language_option.dart';

/// Letters with the same sound: the first letter of a family, and of the
/// family it is read as. Each has eight forms, in the same order.
const List<(int, int)> _sameSound = [
  (0x1210, 0x1200), // ሐ as ሀ
  (0x1280, 0x1200), // ኀ as ሀ
  (0x1220, 0x1230), // ሠ as ሰ
  (0x12D0, 0x12A0), // ዐ as አ
  (0x1340, 0x1338), // ፀ as ጸ
];

final RegExp _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// [text] without what makes no difference in a name: capitals, spaces and
/// signs, and which of the letters with the same sound it's written with.
/// ፀሐይ and ጸሀይ are the same, and so are ዓባይ and አባይ.
String bankSearchKey(String text) {
  final key = StringBuffer();
  for (var letter in text.toLowerCase().runes) {
    for (final (family, readAs) in _sameSound) {
      if (letter >= family && letter < family + 8) letter += readAs - family;
    }
    // ሃ sounds like ሀ, and ኣ like አ.
    if (letter == 0x1203) letter = 0x1200;
    if (letter == 0x12A3) letter = 0x12A0;
    final character = String.fromCharCode(letter);
    if (_letterOrDigit.hasMatch(character)) key.write(character);
  }
  return key.toString();
}

/// Whether [query] is in one of the names of [bank]. In both languages,
/// whichever the app is in, and also in the names its SMS come from.
bool bankMatchesSearch(Bank bank, String query) {
  final key = bankSearchKey(query);
  return _namesOf(bank).any((name) => bankSearchKey(name).contains(key));
}

/// The one of [banks] that [name] is the whole name of, whether or not "Bank"
/// is written along with it. Null when there is none.
Bank? bankCalled(String name, Iterable<Bank> banks) {
  final key = _withoutBank(name);
  if (key.isEmpty) return null;
  for (final bank in banks) {
    if (_namesOf(bank).any((known) => _withoutBank(known) == key)) return bank;
  }
  return null;
}

Iterable<String> _namesOf(Bank bank) => {
      bank.name,
      bank.shortName,
      ...bank.codes,
      for (final name in [bank.name, bank.shortName])
        AppLocalizations.translateText(AppLanguageOption.amharic, name),
    };

String _withoutBank(String name) =>
    bankSearchKey(name).replaceFirst(RegExp('^bankof|(?:bank|ባንክ)\$'), '');
