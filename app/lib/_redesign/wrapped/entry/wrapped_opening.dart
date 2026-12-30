import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:totals/_redesign/widgets/app_toast.dart';
import 'package:totals/l10n/app_localizations.dart';

import '../data/wrapped_season.dart';
import '../data/wrapped_year.dart';
import '../film/wrapped_film.dart';
import '../look/growing_line.dart';
import '../look/hopping_paper.dart';
import '../look/opening_page.dart';
import '../look/paper.dart';
import '../player/wrapped_player.dart';
import '../player/wrapped_preferences.dart';
import '../player/wrapped_room.dart';
import '../player/wrapped_route.dart';
import '../sound/wrapped_audio.dart';

/// From the tap straight into the film. Its green first page grows out of the
/// finger, and behind it the year is worked out, drawn and set to music. A stem
/// shows how far that is, and on it hops a small piece of paper that turns into
/// one thing from the film after the other. Then the year unwinds from it.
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
  late final _hops = AnimationController(
      vsync: this,
      upperBound: HoppingPaper.round.toDouble(),
      duration: HoppingPaper.hop * HoppingPaper.round);
  late final _size = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 150));
  late final _progress = AnimationController(vsync: this);
  // From the paper to the film's first picture.
  late final _lead = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 450));
  late final _leaving = _lead.drive(CurveTween(curve: const Interval(0, .3)));
  final _covered = Completer<void>();
  Animation<double>? _growth;
  Timer? _patience;
  bool _hopping = false, _speaks = false;
  // Most years are ready after a hop or two. The next time, others come.
  static int _next = 1;
  final _first = _next;
  WrappedAudio? _audio;
  WrappedFilmPlan? _plan;
  WrappedFilm? _film;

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
    _growth = ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    // Until its first frame is over, every route says that it is open already.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _growth!.addListener(_grow);
      _grow();
    });
  }

  // The middle of the screen is covered well before its corners.
  void _grow() {
    if (_growth!.value >= .8 && !_hopping) {
      _hopping = true;
      _size.forward();
      if (Paper.still(context)) {
        _hops.value = 1;
      } else {
        _hops.repeat();
      }
      _patience = Timer(const Duration(milliseconds: 1750),
          () => setState(() => _speaks = true));
    }
    if (_growth!.isCompleted && !_covered.isCompleted) _covered.complete();
  }

  // Nobody expects a film to begin when they come back to the phone later.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _leave();
  }

  bool get _current => mounted && ModalRoute.of(context)?.isCurrent != false;

  Future<void> _make() async {
    try {
      _progress.animateWith(_Closer(0, .15, .3));
      final year = await widget.load();
      if (!mounted) return;
      if (year == null) {
        return _leave('There are too few payments for a film.');
      }
      _progress.animateWith(_Closer(_progress.value, .6, .7));
      final plan =
          await widget.prepare(year).timeout(const Duration(seconds: 30));
      if (!mounted) return;
      // The sound takes about as long as the film did on the same phone.
      final took = _progress.lastElapsedDuration ?? Duration.zero;
      _progress.animateWith(_Closer(
          _progress.value, .97, math.max(.4, took.inMilliseconds * .0006)));
      final audio = await _sound(plan);
      if (!mounted) return audio?.dispose().ignore();
      _audio = audio;
      await _covered.future;
      if (_current) await _begin(plan);
      if (_current) _play(plan);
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

  /// The paper spins away, and all days of the year come out of it. They stop
  /// where the film goes on with them.
  Future<void> _begin(WrappedFilmPlan plan) async {
    _patience?.cancel();
    if (Paper.still(context)) return;
    _progress
        .animateTo(1, duration: const Duration(milliseconds: 120))
        .orCancel
        .ignore();
    _hops.stop();
    setState(() => _plan = plan);
    try {
      await _lead.forward().orCancel;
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
    _growth?.removeListener(_grow);
    _next = math.max(1, (_first + _hops.value.ceil()) % HoppingPaper.round);
    _hops.dispose();
    _size.dispose();
    _progress.dispose();
    _lead.dispose();
    _audio?.dispose().ignore();
    super.dispose();
  }

  WrappedFilm? _firstPicture(Size size) {
    if (_plan == null) return null;
    final insets = WrappedRoom(context, size).insets;
    if (_film?.options.insets != insets) {
      _film =
          _plan!.film(WrappedFilmOptions(showAmounts: false, insets: insets));
    }
    return _film;
  }

  @override
  Widget build(BuildContext context) {
    final growth = _growth!;
    final text = context.l10nText('Getting ready');
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final unit = math.min(size.width / 540, size.height / 960);
      final paper = HoppingPaper(
          hops: _hops,
          size: _size,
          leaving: _leaving,
          unit: unit,
          first: _first);
      final film = _firstPicture(size);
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
          painter: OpeningPage(widget.from, growth, size),
          // Leaves at once when the page is taken back.
          child: FadeTransition(
            opacity: growth.drive(CurveTween(curve: const Interval(.6, .8))),
            child: Material(
              type: MaterialType.transparency,
              child: Stack(fit: StackFit.expand, children: [
                if (film != null)
                  CustomPaint(
                      painter: _FirstDays(film, paper.middle(size), _lead)),
                CustomPaint(painter: GrowingLine(paper, _progress)),
                CustomPaint(painter: paper),
                if (_speaks || Paper.still(context))
                  Positioned(
                    left: 0,
                    right: 0,
                    top: size.height / 2 + 54 * unit,
                    child: FadeTransition(
                      opacity: ReverseAnimation(_leaving),
                      child: TweenAnimationBuilder(
                        tween: Tween(begin: 0.0, end: 1.0),
                        duration: const Duration(milliseconds: 250),
                        builder: (_, opacity, child) =>
                            Opacity(opacity: opacity, child: child),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(text,
                              textAlign: TextAlign.center,
                              style: Paper.type(context, text, 34 * unit,
                                  hand: true, color: Paper.cream)),
                        ),
                      ),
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

/// Nobody knows how long a step takes on this phone. So the stem comes ever
/// closer to the end of the step, but passes it only when it is done.
class _Closer extends Simulation {
  _Closer(this.from, this.to, this.seconds);
  final double from, to, seconds;

  @override
  double x(double time) => to - (to - from) * math.exp(-time / seconds);
  @override
  double dx(double time) => (to - x(time)) / seconds;
  @override
  bool isDone(double time) => false;
}

/// The days of the year on their way to the film's first picture.
class _FirstDays extends CustomPainter {
  _FirstDays(this.film, this.from, this.lead) : super(repaint: lead);
  final WrappedFilm film;
  final Offset from;
  final Animation<double> lead;

  @override
  void paint(Canvas canvas, Size size) =>
      film.paintLead(canvas, size, from, lead.value);

  @override
  bool shouldRepaint(_FirstDays old) =>
      old.film != film || old.from != from || old.lead != lead;
}
