import 'dart:async';

import 'package:flutter/material.dart';

/// A bottom sheet with a look of its own, like [showModalBottomSheet] opens
/// it, but the dark page around it closes it only once it has come up.
///
/// On a slow phone people tap twice. The second tap lands beside the sheet
/// that the first one has just opened, and used to close it again: it looked
/// as if nothing had happened.
Future<T?> showSettledBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useSafeArea = false,
}) {
  final navigator = Navigator.of(context);
  final words = MaterialLocalizations.of(context);
  return navigator.push(
    _SettledBottomSheetRoute<T>(
      builder: builder,
      capturedThemes:
          InheritedTheme.capture(from: context, to: navigator.context),
      isScrollControlled: true,
      barrierLabel: words.scrimLabel,
      barrierOnTapHint: words.scrimOnTapHint(words.bottomSheetLabel),
      backgroundColor: Colors.transparent,
      modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
      useSafeArea: useSafeArea,
    ),
  );
}

class _SettledBottomSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _SettledBottomSheetRoute({
    required super.builder,
    super.capturedThemes,
    required super.isScrollControlled,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.backgroundColor,
    super.modalBarrierColor,
    super.useSafeArea,
  });

  /// Longer than the sheet takes to come up, and than two taps of one double
  /// tap are apart.
  static const Duration _wait = Duration(milliseconds: 400);

  Timer? _settling;

  @override
  bool get barrierDismissible =>
      super.barrierDismissible && !(_settling?.isActive ?? false);

  @override
  TickerFuture didPush() {
    _settling = Timer(_wait, changedInternalState);
    return super.didPush();
  }

  @override
  void dispose() {
    _settling?.cancel();
    super.dispose();
  }
}
