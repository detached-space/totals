import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:totals/_redesign/widgets/app_toast.dart';
import 'package:totals/l10n/app_localizations.dart';

import '../data/wrapped_season.dart';
import '../data/wrapped_year.dart';
import '../film/wrapped_film.dart';
import '../look/hopping_dot.dart';
import '../look/opening_page.dart';
import '../look/paper.dart';
import '../player/wrapped_player.dart';
import '../player/wrapped_preferences.dart';
import '../player/wrapped_route.dart';
import '../sound/wrapped_audio.dart';

/// From the tap straight into the film. Its green first page grows out of the
/// finger, and behind it the year is worked out, drawn and set to music. When
/// that takes longer, a small paper dot hops on the page until the film starts.
class WrappedOpening extends StatefulWidget {
  const WrappedOpening(
      {super.key,
      required this.load,
      required this.prepare,
      required this.history,
      required this.preferences,
      this.soundtrack = prepareAudio,
      this.from});

  /// The year as it is now. Null when Totals knows too little for a film.
  final Future<WrappedYear?> Function() load;
  final PrepareWrappedFilm prepare;
  final PrepareAudio soundtrack;
  final WrappedHistory history;
  final WrappedPreferences preferences;

  /// Where the page grows from. Without it, from the middle.
  final Offset? from;

  @override
  State<WrappedOpening> createState() => _WrappedOpeningState();
}

class _WrappedOpeningState extends State<WrappedOpening>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  // One hop to a beat of the song.
  late final _hop = AnimationController(
      vsync: this, duration: const Duration(microseconds: 60000000 ~/ 95.4));
  late final _dot = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 150));
  final _covered = Completer<void>();
  Animation<double>? _growth;
  Timer? _patience;
  bool _speaks = false;
  WrappedAudio? _audio;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _make();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_growth != null) return;
    _growth = (ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation)
      ..addStatusListener(_cover);
    // Until its first frame is over, every route says that it is open already.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cover(_growth!.status);
    });
  }

  void _cover(AnimationStatus status) {
    if (status != AnimationStatus.completed || _covered.isCompleted) return;
    _covered.complete();
    _patience = Timer(const Duration(milliseconds: 250), () {
      _dot.forward();
      if (!Paper.still(context)) _hop.repeat();
      _patience = Timer(const Duration(milliseconds: 1500),
          () => setState(() => _speaks = true));
    });
  }

  // Nobody expects a film to begin when they come back to the phone later.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _leave();
  }

  Future<void> _make() async {
    try {
      final year = await widget.load();
      if (!mounted) return;
      if (year == null) {
        return _leave('There are too few payments for a film.');
      }
      final plan =
          await widget.prepare(year).timeout(const Duration(seconds: 30));
      if (!mounted) return;
      final audio = await _sound(plan);
      if (!mounted) return audio?.dispose().ignore();
      _audio = audio;
      await _covered.future;
      await _land();
      if (mounted && ModalRoute.of(context)?.isCurrent != false) _play(plan);
    } catch (_) {
      _leave('Could not open your year. Please try again.');
    }
  }

  // The film also plays without its sound, say on a phone too slow to mix it.
  Future<WrappedAudio?> _sound(WrappedFilmPlan plan) async {
    final mix = widget
        .soundtrack(plan.film(const WrappedFilmOptions(showAmounts: false)));
    try {
      return await mix.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      mix.then((late) => late?.dispose()).ignore();
      return null;
    } catch (_) {
      return null;
    }
  }

  /// The dot finishes its hop and goes, so that the first page is empty.
  Future<void> _land() async {
    _patience?.cancel();
    if (_dot.isDismissed) return;
    try {
      if (_hop.isAnimating) await _hop.forward().orCancel;
      await _dot.reverse().orCancel;
    } on TickerCanceled {
      // Closed in the meantime.
    }
  }

  void _play(WrappedFilmPlan plan) {
    final player = WrappedPlayer(
        plan: plan, preferences: widget.preferences, audio: _audio);
    widget.history.markWatched().ignore();
    Navigator.of(context).pushReplacement(WrappedPlayerRoute(builder: (_) {
      // Until that page is built, a quick close is still ours to clean up.
      _audio = null;
      return player;
    }));
  }

  void _leave([String? message]) {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (message != null) {
      showAppToast(navigator.overlay!, message: context.l10nTextRead(message));
    }
    if (ModalRoute.of(context)?.isCurrent != false) navigator.maybePop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _patience?.cancel();
    _growth?.removeStatusListener(_cover);
    _hop.dispose();
    _dot.dispose();
    _audio?.dispose().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final growth = _growth!;
    final text = context.l10nText('Getting ready');
    return LayoutBuilder(builder: (context, box) {
      final unit = box.maxWidth / 540;
      return AnimatedBuilder(
        animation: growth,
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: (growth.value > .5 ||
                      Theme.of(context).brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark)
              .copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent),
          child: child!,
        ),
        child: CustomPaint(
          painter: OpeningPage(widget.from, growth, box.biggest),
          // Leaves at once when the page is taken back.
          child: FadeTransition(
            opacity: growth.drive(CurveTween(curve: const Interval(.7, 1))),
            child: Material(
              type: MaterialType.transparency,
              child: Stack(fit: StackFit.expand, children: [
                CustomPaint(painter: HoppingDot(_hop, _dot)),
                if (_speaks || Paper.still(context))
                  Align(
                    alignment: const Alignment(0, .13),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(text,
                          textAlign: TextAlign.center,
                          style: Paper.type(context, text, 34 * unit,
                              hand: true, color: Paper.cream)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      );
    });
  }
}
