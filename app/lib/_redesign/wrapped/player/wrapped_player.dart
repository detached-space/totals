import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../film/wrapped_film.dart';
import '../look/paper.dart';
import '../sound/wrapped_audio.dart';
import 'wrapped_clock.dart';
import 'wrapped_controls.dart';
import 'wrapped_end.dart';
import 'wrapped_picture.dart';
import 'wrapped_preferences.dart';
import 'wrapped_route.dart';
import 'wrapped_share.dart';
import 'wrapped_sign.dart';

/// Plays a single snapshot. Provider changes cannot replace it mid-scene.
class WrappedPlayer extends StatefulWidget {
  const WrappedPlayer(
      {super.key,
      required this.plan,
      required this.preferences,
      this.audio,
      this.share = shareWrappedPage});
  final WrappedFilmPlan plan;
  final WrappedPreferences preferences;
  final WrappedAudio? audio;
  final ShareWrappedPage share;
  @override
  State<WrappedPlayer> createState() => _WrappedPlayerState();
}

class _WrappedPlayerState extends State<WrappedPlayer>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final WrappedClock _clock;
  late final AnimationController _sheet, _flash;
  WrappedPlayerRoute? _route;
  bool _stills = false;
  bool _first = true;
  bool _reduced = false;
  bool _current = true;
  bool _foreground = WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool _sharing = false;
  Timer? _delay, _error;
  WrappedFilm? _drawing;
  bool get _interactive => _current && _foreground && !_sharing && !_clock.held;

  @override
  void initState() {
    super.initState();
    _sheet = AnimationController(vsync: this);
    _flash = AnimationController(vsync: this);
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp])
        .ignore();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).ignore();
    // The clock only needs the timing. The drawing owns the visible captions.
    _clock = WrappedClock(
        widget.plan.film(const WrappedFilmOptions(showAmounts: false)),
        widget.audio,
        _changed,
        sound: widget.preferences.sound);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _route = route is WrappedPlayerRoute ? route : null;
    _current = route?.isCurrent ?? true;
    final reduced = Paper.still(context);
    _route?.reduced = reduced;
    if (!_current && route!.isActive) _clock.interrupt();
    if (reduced && !_reduced) {
      _stills = true;
      _clock.pause();
      _delay?.cancel();
      _delay = null;
      _sheet.value = 0;
      _flash.reset();
    }
    _reduced = reduced;
    if (_first) {
      _first = false;
      if (!_stills) {
        if (_current && _foreground) {
          _clock.play();
        } else {
          _clock.interrupt();
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _clock.interrupt();
  }

  void _changed() {
    if (!mounted) return;
    if (_clock.ended && !_stills) {
      _delay ??= Timer(const Duration(milliseconds: 2500), () {
        if (mounted && !_stills) _slide(1);
      });
    } else if (_delay != null) {
      _delay!.cancel();
      _delay = null;
      _sheet.value = 0;
    }
    setState(() {});
  }

  void _slide(double target) {
    if (_reduced) {
      _sheet.value = target;
    } else {
      _sheet.animateTo(target,
          duration: const Duration(milliseconds: 350), curve: Curves.easeOut);
    }
  }

  void _play() {
    if (!_interactive) return;
    _clearError();
    if (_stills) {
      _stills = false;
      _clock.seek(0);
    }
    _clock.play();
  }

  void _tap(double fraction) {
    _clearError();
    if (!_interactive) return;
    if (_clock.ended) {
      if (_sheet.value == 1 && fraction < .3) {
        _clock.back();
      } else if (_sheet.value < 1 && _delay?.isActive == false) {
        _slide(1);
      }
      return;
    }
    if (!_clock.interrupted && (fraction < .3 || fraction > .7)) {
      _flash.reset();
      if (fraction < .3) {
        _clock.back();
      } else {
        _clock.seek(_clock.chapter + 1);
      }
      return;
    }
    if (_clock.playing) {
      _clock.pause();
    } else {
      _clock.play();
    }
    _flash
      ..duration = Duration(milliseconds: _clock.playing ? 440 : 700)
      ..forward(from: 0);
  }

  void _clearError() {
    if (_error == null) return;
    _error!.cancel();
    setState(() => _error = null);
  }

  void _toggleAmounts() {
    _clearError();
    setState(() => widget.preferences.amounts = !widget.preferences.amounts);
  }

  Future<void> _share() async {
    if (!_interactive) return;
    _clearError();
    _clock.interrupt();
    _flash.reset();
    setState(() => _sharing = true);
    final route = ModalRoute.of(context);
    try {
      await widget.share(widget.plan, _clock.chapter,
          () => mounted && _foreground && route?.isCurrent != false);
    } catch (_) {
      if (mounted) _error = Timer(const Duration(seconds: 3), _clearError);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _error?.cancel();
    _sheet.dispose();
    _flash.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    SystemChrome.setPreferredOrientations([]).ignore();
    super.dispose();
  }

  Widget _gestures(double height, double unit, Widget child) {
    final route = _route;
    void release() => _clock.release(WrappedHold.press);
    void finish(double? velocity) {
      route?.finishPull(velocity, () => _clock.release(WrappedHold.pull));
    }

    // An accepted vertical drag otherwise reports a cancelled pointer as a lift.
    return Listener(
      onPointerCancel: (_) {
        release();
        finish(null);
      },
      child: GestureDetector(
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: route == null
            ? null
            : (_) {
                _flash.reset();
                _clock.hold(WrappedHold.pull);
                route.startPull();
              },
        onVerticalDragUpdate: route == null
            ? null
            : (details) => route.pull(details.primaryDelta! / height),
        onVerticalDragEnd: route == null
            ? null
            : (details) => finish(details.primaryVelocity! / unit),
        onVerticalDragCancel: route == null ? null : () => finish(null),
        onLongPressStart: _stills
            ? null
            : (_) {
                _flash.reset();
                _clock.hold(WrappedHold.press);
              },
        onLongPressEnd: _stills ? null : (_) => release(),
        onLongPressCancel: _stills ? null : release,
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(onPopInvokedWithResult: (popped, _) {
      if (popped) _clock.pause();
    }, child: Material(child: LayoutBuilder(builder: (context, box) {
      final view = View.of(context);
      // The application zoom transforms the navigator but leaves system padding in dp.
      final unit =
          box.maxWidth * view.devicePixelRatio / view.physicalSize.width;
      final padding = MediaQuery.paddingOf(context) * unit;
      final failed = _error != null && _sheet.value == 0;
      final top = padding.top +
          (WrappedControls.height +
                  (failed ? WrappedControls.errorHeight : 0)) *
              unit;
      // On short screens borrow only the empty edge above the film's header.
      final excess = math.max(0.0, top + padding.bottom - box.maxHeight * .12);
      final margin = math.min(8 * unit, excess / 2);
      final insets = _stills
          ? EdgeInsets.zero
          : padding.copyWith(
              top: top - margin, bottom: math.max(0, padding.bottom - margin));
      final showAmounts = widget.preferences.amounts;
      if (_drawing?.options.insets != insets ||
          _drawing?.options.showAmounts != showAmounts) {
        _drawing = widget.plan
            .film(WrappedFilmOptions(showAmounts: showAmounts, insets: insets));
      }
      final film = _drawing!;
      final chapter = film.chapters[_clock.chapter];
      final background =
          film.pageColorAt(_stills ? chapter.stillAt : _clock.time);
      final light = background.computeLuminance() < .35;
      final ink = light ? Paper.cream : Paper.ink;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: (light ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              light ? Brightness.light : Brightness.dark,
        ),
        child: ColoredBox(
            color: background,
            child: _gestures(
                box.maxHeight,
                unit,
                Stack(fit: StackFit.expand, children: [
                  if (_stills)
                    Padding(
                        padding: padding.copyWith(top: top),
                        child: GestureDetector(
                          excludeFromSemantics: true,
                          onTap: _clearError,
                          child: WrappedStills(
                            film: film,
                            unit: unit,
                            clock: _clock,
                            play: _play,
                            ink: ink,
                          ),
                        ))
                  else
                    WrappedStage(
                      sheet: _sheet,
                      unit: unit,
                      film: film,
                      replay: _play,
                      share: _sharing ? null : _share,
                      failed: _error != null,
                      slide: _slide,
                      reduced: _reduced,
                      picture: RepaintBoundary(
                          child: CustomPaint(
                        painter: WrappedPicture(film, clock: _clock),
                        willChange: _clock.playing,
                      )),
                      gestures: Semantics(
                        label: chapter.sentence,
                        onIncrease: () => _clock.seek(_clock.chapter + 1),
                        onDecrease: _clock.back,
                        onTap: () => _tap(.5),
                        onDismiss: () => Navigator.pop(context),
                        child: GestureDetector(
                          excludeFromSemantics: true,
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (tap) =>
                              _tap(tap.localPosition.dx / box.maxWidth),
                        ),
                      ),
                    ),
                  if (!_stills && !_clock.ended && !_clock.pressing && _current)
                    WrappedSign(
                      play: _clock.interrupted || _clock.playing,
                      flash: _clock.interrupted ? null : _flash,
                      ink: ink,
                      paper: background,
                      unit: unit,
                      reduced: _reduced,
                    ),
                  Positioned(
                    top: padding.top,
                    left: padding.left,
                    right: padding.right,
                    child: WrappedControls(
                      clock: _clock,
                      sheet: _sheet,
                      failed: failed,
                      ink: ink,
                      share: _sharing ? null : _share,
                      unit: unit,
                      stills: _stills,
                      showAmounts: showAmounts,
                      toggleAmounts: _toggleAmounts,
                    ),
                  ),
                ]))),
      );
    })));
  }
}
