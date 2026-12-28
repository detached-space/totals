import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show appFlavor;

/// Stable profile and release builds always use the ordinary calendar.
bool wrappedPreview({
  bool debug = kDebugMode,
  String? flavor = appFlavor,
  bool requested = const bool.fromEnvironment('WRAPPED_PREVIEW'),
  bool? testing,
}) {
  if (!debug && flavor == 'stable') return false;
  if (flavor == 'qa' || requested) return true;
  return debug && !(testing ?? Platform.environment['FLUTTER_TEST'] == 'true');
}
