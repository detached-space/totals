import 'package:flutter/material.dart';

/// The film's first page grows over the page it is opened from.
class WrappedOpeningRoute extends PageRouteBuilder<void> {
  WrappedOpeningRoute({required WidgetBuilder builder, required bool reduced})
      : super(
          fullscreenDialog: true,
          transitionDuration:
              reduced ? Duration.zero : const Duration(milliseconds: 560),
          reverseTransitionDuration:
              reduced ? Duration.zero : const Duration(milliseconds: 260),
          pageBuilder: (context, _, __) => builder(context),
        );
}

/// The first page already covers the screen when this route takes over.
class WrappedPlayerRoute extends PageRouteBuilder<void> {
  WrappedPlayerRoute({required WidgetBuilder builder})
      : super(
          fullscreenDialog: true,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: _duration,
          pageBuilder: (context, _, __) => builder(context),
          transitionsBuilder: (_, animation, __, child) => SlideTransition(
            position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                .animate(animation),
            child: child,
          ),
        );

  static const _duration = Duration(milliseconds: 260);
  double? _distance;

  set reduced(bool value) {
    controller!.reverseDuration = value ? Duration.zero : _duration;
  }

  void startPull() {
    _distance = 1 - controller!.value;
  }

  void pull(double fraction) {
    if (_distance == null || !isCurrent) return;
    _distance = (_distance! + fraction).clamp(0.0, 1.0);
    if (controller!.reverseDuration != Duration.zero) {
      // A completed opaque route removes the page underneath from painting.
      controller!.value = 1 - _distance!;
    }
  }

  Future<void> finishPull(double? velocity, VoidCallback returned) async {
    final distance = _distance;
    if (distance == null || !isActive) return;
    _distance = null;
    if (isCurrent && velocity != null && (distance > .2 || velocity > 700)) {
      navigator!.pop();
      return;
    }
    if (controller!.value < 1) {
      try {
        await controller!
            .animateTo(1,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut)
            .orCancel;
      } on TickerCanceled {
        return;
      }
    }
    returned();
  }
}
