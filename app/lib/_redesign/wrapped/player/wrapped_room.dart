import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'wrapped_controls.dart';

/// Where the film goes on a screen, below the status bar and its own buttons.
/// The page before the film needs the same place, so that nothing jumps.
class WrappedRoom {
  WrappedRoom(BuildContext context, Size size, {bool failed = false}) {
    final view = View.of(context);
    // The application zoom transforms the navigator but leaves system padding in dp.
    unit = size.width * view.devicePixelRatio / view.physicalSize.width;
    padding = MediaQuery.paddingOf(context) * unit;
    top = padding.top +
        (WrappedControls.height + (failed ? WrappedControls.errorHeight : 0)) *
            unit;
    // On short screens borrow only the empty edge above the film's header.
    final excess = math.max(0.0, top + padding.bottom - size.height * .12);
    final margin = math.min(8 * unit, excess / 2);
    insets = padding.copyWith(
        top: top - margin, bottom: math.max(0, padding.bottom - margin));
  }

  late final double unit, top;
  late final EdgeInsets padding, insets;
}
