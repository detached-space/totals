import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

_AppToastHandle? _currentToast;

/// Shows a short message, with an optional action such as Undo, floating
/// above every route on [overlay] (use the root overlay).
///
/// A SnackBar is drawn inside the Scaffold under a bottom sheet, so a sheet
/// that fills the screen hides it. This toast looks like the app's snack bars
/// but stays visible over sheets. A new toast replaces the one showing.
void showAppToast(
  OverlayState overlay, {
  required String message,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 4),
}) {
  if (!overlay.mounted) return;
  _currentToast?.remove();
  late final _AppToastHandle handle;
  final entry = OverlayEntry(
    builder: (context) => _AppToast(
      message: message,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      onClosed: () => handle.remove(),
    ),
  );
  handle = _AppToastHandle(entry);
  _currentToast = handle;
  overlay.insert(entry);
}

class _AppToastHandle {
  final OverlayEntry entry;
  bool _removed = false;

  _AppToastHandle(this.entry);

  void remove() {
    if (_removed) return;
    _removed = true;
    if (identical(_currentToast, this)) _currentToast = null;
    entry.remove();
    entry.dispose();
  }
}

class _AppToast extends StatefulWidget {
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final VoidCallback onClosed;

  const _AppToast({
    required this.message,
    required this.actionLabel,
    required this.onAction,
    required this.duration,
    required this.onClosed,
  });

  @override
  State<_AppToast> createState() => _AppToastState();
}

class _AppToastState extends State<_AppToast>
    with SingleTickerProviderStateMixin {
  final Key _dismissibleKey = UniqueKey();
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 160),
  )..forward();
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  Timer? _timer;
  bool _closing = false;

  bool get _hasAction => widget.actionLabel != null && widget.onAction != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Like a SnackBar with an action, give screen-reader users longer.
    _timer ??= Timer(
      MediaQuery.accessibleNavigationOf(context) && _hasAction
          ? widget.duration * 3
          : widget.duration,
      _close,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    final onClosed = widget.onClosed;
    try {
      await _controller.reverse().orCancel;
    } on TickerCanceled {
      // Removed while closing, e.g. replaced by a newer toast.
    }
    onClosed();
  }

  void _handleAction() {
    if (_closing) return;
    widget.onAction?.call();
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snackBarTheme = theme.snackBarTheme;
    final mediaQuery = MediaQuery.of(context);
    final background =
        snackBarTheme.backgroundColor ?? theme.colorScheme.inverseSurface;
    final textStyle = (theme.textTheme.bodyMedium ?? const TextStyle())
        .copyWith(color: theme.colorScheme.onInverseSurface)
        .merge(snackBarTheme.contentTextStyle);
    // The theme's default action colour is close to the snack bar's own in
    // dark mode, so the action uses the message colour, in bold.
    final actionColor = snackBarTheme.actionTextColor ?? textStyle.color;
    final inset =
        snackBarTheme.insetPadding ?? const EdgeInsets.fromLTRB(15, 5, 15, 10);
    final bottom = math.max(
          mediaQuery.viewInsets.bottom,
          mediaQuery.viewPadding.bottom,
        ) +
        inset.bottom;

    return Positioned(
      left: inset.left + mediaQuery.viewPadding.left,
      right: inset.right + mediaQuery.viewPadding.right,
      bottom: bottom,
      child: FadeTransition(
        opacity: _curve,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.3),
            end: Offset.zero,
          ).animate(_curve),
          child: Dismissible(
            key: _dismissibleKey,
            direction: DismissDirection.down,
            onDismissed: (_) {
              _closing = true;
              _timer?.cancel();
              widget.onClosed();
            },
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Material(
                color: background,
                elevation: snackBarTheme.elevation ?? 0,
                shape: snackBarTheme.shape ??
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: 16,
                    end: _hasAction ? 6 : 16,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Text(widget.message, style: textStyle),
                        ),
                      ),
                      if (_hasAction)
                        TextButton(
                          onPressed: _handleAction,
                          style: TextButton.styleFrom(
                            foregroundColor: actionColor,
                            textStyle: textStyle.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: Text(widget.actionLabel!),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
