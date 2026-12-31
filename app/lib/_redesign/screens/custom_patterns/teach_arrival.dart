import 'dart:async';

import 'package:flutter/material.dart';

/// Tells a second tap from a new one. On a slow phone people tap again,
/// because nothing seems to happen: two taps on the same thing within
/// [window] are one.
class TeachTapGuard {
  static const Duration window = Duration(milliseconds: 400);

  Object? _last;
  Timer? _justNow;

  bool isSecond(Object target) {
    final isSecond = target == _last && (_justNow?.isActive ?? false);
    _last = target;
    _justNow?.cancel();
    _justNow = Timer(window, () {});
    return isSecond;
  }

  void dispose() => _justNow?.cancel();
}

/// Something that has just come up on the screen, and takes taps only after a
/// moment. A second tap, or a late one, was meant for what stood there before
/// and mustn't answer a question nobody has read yet.
///
/// It fades in during that moment, so the wait is something people see. Give
/// it a new key for every new button and every new question.
class TeachArrival extends StatefulWidget {
  const TeachArrival({
    super.key,
    required this.child,
    this.after = Duration.zero,
    this.takes = button,
    this.fades = true,
  });

  final Widget child;

  /// How long to wait before the fade begins: [pageSlide] on a new page.
  final Duration after;

  /// How long the fade takes. The [child] can be tapped when it's over.
  final Duration takes;

  /// Without a fade the [child] is there at once, but doesn't take taps yet.
  final bool fades;

  static const Duration button = Duration(milliseconds: 500);

  /// The time a new page needs to slide in and come to rest.
  static const Duration pageSlide = Duration(milliseconds: 300);

  @override
  State<TeachArrival> createState() => _TeachArrivalState();
}

class _TeachArrivalState extends State<TeachArrival>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  bool _isHere = false;

  @override
  void initState() {
    super.initState();
    final total = widget.after + widget.takes;
    _controller = AnimationController(
      vsync: this,
      duration: total,
      // The wait stays as long with "Remove animations" on in the phone's
      // settings, where other animations are over at once.
      animationBehavior: AnimationBehavior.preserve,
    );
    _opacity = CurvedAnimation(
      parent: _controller,
      curve: Interval(
        widget.after.inMicroseconds / total.inMicroseconds,
        1,
        curve: Curves.easeIn,
      ),
    );
    _controller.forward().whenComplete(() {
      if (mounted) setState(() => _isHere = true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !_isHere,
      child: widget.fades
          ? FadeTransition(opacity: _opacity, child: widget.child)
          : widget.child,
    );
  }
}
