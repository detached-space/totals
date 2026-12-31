import 'package:intl/intl.dart';

// Money accepts these older exports in addition to the ISO dates written today.
final _legacyFormats = [
  for (final date in _dates)
    for (final time in ['HH:mm:ss', 'HH:mm']) DateFormat('$date $time'),
  for (final date in _dates) DateFormat(date),
  for (final date in ['dd MMM yyyy', 'MMM dd yyyy', 'MMM dd, yyyy'])
    for (final time in ['HH:mm:ss', 'HH:mm', 'hh:mm a'])
      DateFormat('$date $time'),
  DateFormat("yyyy-MM-dd'T'HH:mm:ss.SSSZ"),
  DateFormat("yyyy-MM-dd'T'HH:mm:ssZ"),
  DateFormat('yyyy-MM-dd HH:mm:ssZ'),
];

const _dates = [
  'yyyy-MM-dd',
  'yyyy/MM/dd',
  'dd-MM-yyyy',
  'dd/MM/yyyy',
  'MM-dd-yyyy',
  'MM/dd/yyyy',
];

// Some ten-digit Unix times also parse as ISO dates with six-digit years.
// Give numeric imports the same precedence when Home already parsed the date.
DateTime? wrappedUnixTime(String? value) {
  if (value == null || value.isEmpty || (value.length > 4 && value[4] == '-')) {
    return null;
  }
  final unix = int.tryParse(value);
  if (unix == null) return null;
  try {
    final millis = value.trim().length <= 10 ? unix * 1000 : unix;
    return DateTime.fromMillisecondsSinceEpoch(millis);
  } on ArgumentError {
    return null;
  }
}

/// Use the same local day for the leaf, the question and its answer.
DateTime? wrappedPaymentTime(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  final unix = wrappedUnixTime(value);
  if (unix != null) return unix;
  final iso = DateTime.tryParse(value);
  if (iso != null) return iso.toLocal();
  final normalized = value.replaceAll(RegExp(r'\s+'), ' ');
  for (final format in _legacyFormats) {
    try {
      return format.parseLoose(normalized).toLocal();
    } on FormatException {
      continue;
    }
  }
  return null;
}
