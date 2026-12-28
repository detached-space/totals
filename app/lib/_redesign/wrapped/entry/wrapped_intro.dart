import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';

import '../data/wrapped_season.dart';
import '../data/wrapped_story_source.dart';
import '../data/wrapped_year.dart';
import '../film/wrapped_film.dart';
import '../look/opening_page.dart';
import '../look/paper.dart';
import '../player/wrapped_player.dart';
import '../player/wrapped_preferences.dart';
import '../player/wrapped_route.dart';
import '../sound/wrapped_audio.dart';
import 'wrapped_cover.dart';
import 'wrapped_payment.dart';

/// Resolves the biggest payment and prepares the selected version off screen.
class WrappedIntro extends StatefulWidget {
  const WrappedIntro(
      {super.key,
      required this.year,
      required this.history,
      required this.source,
      required this.prepare,
      required this.preferences,
      this.cover,
      this.reload,
      this.loading = false,
      this.loadFailed = false,
      this.soundtrack = prepareAudio,
      this.initialPlan});
  final WrappedYear? year;
  final ui.Image? cover;
  final Future<WrappedYear?> Function()? reload;
  final bool loading, loadFailed;
  final WrappedHistory history;
  final WrappedStorySource source;
  final PrepareWrappedFilm prepare;
  final PrepareAudio soundtrack;
  final WrappedPreferences preferences;
  final WrappedFilmPlan? initialPlan;

  @override
  State<WrappedIntro> createState() => _WrappedIntroState();
}

class _WrappedIntroState extends State<WrappedIntro>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final _card = GlobalKey();
  final _button = GlobalKey();
  Rect? _origin;
  late final AnimationController _opening;
  late final AnimationController _nudge;
  bool _preparing = false;
  bool _mixing = false;
  bool _watching = false;
  bool _waiting = false;
  Timer? _soundLimit;
  bool _foreground = WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool get _reduced => Paper.still(context);
  late WrappedYear _year;
  ui.Image? _kept;
  WrappedQuestion? _question;
  WrappedFilmPlan? _plan;
  WrappedFilm? _cover;
  WrappedAudio? _audio;
  bool _ready = false;
  bool _busy = true;
  int _revision = 0;
  int _asked = 0;
  String? _error;
  WrappedPreferences get _prefs => widget.preferences;
  bool get _canWatch => _plan != null && (!_prefs.sound || _ready);

  @override
  void initState() {
    super.initState();
    _opening = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 560));
    _nudge = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 260));
    WidgetsBinding.instance.addObserver(this);
    _kept = widget.cover?.clone();
    if (!widget.loading) _loaded();
  }

  @override
  void didUpdateWidget(WrappedIntro old) {
    super.didUpdateWidget(old);
    if (old.loading && !widget.loading) _loaded();
  }

  void _loaded() {
    if (widget.year == null) {
      _failed(widget.loadFailed
          ? 'Please reopen your year.'
          : 'There are too few payments for a film.');
      return;
    }
    _year = widget.year!;
    _prepare();
    _ask();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _mix();
    } else if (_opening.isAnimating || _waiting) {
      _soundLimit?.cancel();
      _soundLimit = null;
      _opening.reset();
      setState(() {
        _waiting = false;
        _watching = false;
        _origin = null;
      });
    }
  }

  Future<void> _prepare() async {
    if (widget.loading || _error != null) return;
    _revision++;
    _soundLimit?.cancel();
    _soundLimit = null;
    _ready = false;
    _audio?.dispose().ignore();
    _plan = null;
    _audio = null;
    // A plan owns a full motion simulation and native paths. Allow one at a
    // time and use its result if the user has switched back in the meantime.
    if (_preparing) return;
    _preparing = true;
    try {
      while (mounted && _error == null) {
        final year = _year;
        final named = _prefs.names;
        bool current() =>
            mounted &&
            _error == null &&
            identical(year, _year) &&
            named == _prefs.names;
        try {
          final reuse =
              named && identical(widget.year, year) ? widget.initialPlan : null;
          final plan = reuse ??
              await widget
                  .prepare(named ? year : year.withoutNames())
                  .timeout(const Duration(seconds: 30));
          if (!current()) continue;
          final cover = plan.film(const WrappedFilmOptions(showAmounts: false));
          setState(() {
            _plan = plan;
            _cover = cover;
          });
          _mix();
          _continue();
          return;
        } catch (_) {
          if (!current()) continue;
          _failed();
          return;
        }
      }
    } finally {
      _preparing = false;
    }
  }

  // Coalesce option changes while the previous mix is still running.
  Future<void> _mix() async {
    if (!_prefs.sound ||
        _mixing ||
        _ready ||
        !_foreground ||
        _watching ||
        _plan == null ||
        _error != null) {
      return;
    }
    _mixing = true;
    final revision = _revision;
    WrappedAudio? audio;
    try {
      final pending = widget.soundtrack(_cover!);
      try {
        audio = await pending.timeout(const Duration(seconds: 20));
      } on TimeoutException {
        pending.then((lateAudio) => lateAudio?.dispose()).ignore();
      }
    } catch (_) {
      // Sound is optional, including on hosts without an audio backend.
    }
    _mixing = false;
    if (!mounted ||
        _watching ||
        !_foreground ||
        revision != _revision ||
        _error != null ||
        _ready) {
      audio?.dispose().ignore();
      if (mounted) _mix();
      return;
    }
    setState(() {
      _audio = audio;
      _ready = true;
    });
    _continue();
  }

  void _failed([String message = 'Please reopen your year.']) {
    _soundLimit?.cancel();
    _waiting = false;
    _audio?.dispose().ignore();
    _audio = null;
    setState(() => _error = message);
  }

  Future<void> _ask() async {
    try {
      final question = _asked >= 3
          ? null
          : await widget.source
              .question(_year)
              .timeout(const Duration(seconds: 15));
      if (mounted) {
        setState(() {
          _question = question;
          _busy = false;
        });
        _continue();
      }
    } catch (_) {
      if (mounted) _failed();
    }
  }

  Future<void> _answer(bool spent) async {
    if (_busy || _question == null) return;
    setState(() => _busy = true);
    try {
      await widget.source
          .answer(_question!, wasSpending: spent)
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      _asked++;
      if (spent) {
        setState(() {
          _question = null;
          _busy = false;
        });
        return;
      }
      final year =
          await (widget.reload?.call() ?? widget.source.load(_year.year))
              .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (year == null) {
        _failed('There are too few payments for a film.');
        return;
      }
      setState(() {
        _year = year;
        _cover = null;
        _question = null;
      });
      _prepare();
      _ask();
    } catch (_) {
      if (mounted) _failed();
    }
  }

  Future<void> _watch() async {
    if (_watching ||
        _waiting ||
        !_foreground ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    if (_question == null && (_busy || !_canWatch)) {
      setState(() => _waiting = true);
      _continue();
      return;
    }
    if (_question != null) {
      final card = _card.currentContext;
      if (card != null) {
        final viewport = Scrollable.of(card).position.viewportDimension;
        Scrollable.ensureVisible(card,
            alignment: card.size!.height > viewport ? 0 : .84,
            duration:
                _reduced ? Duration.zero : const Duration(milliseconds: 200),
            curve: Curves.easeOut);
      }
      if (!_reduced) _nudge.forward(from: 0);
      return;
    }
    _watching = true;
    if (!_reduced) {
      final page = context.findRenderObject()! as RenderBox;
      final button = _button.currentContext!.findRenderObject()! as RenderBox;
      setState(() {
        _origin =
            button.localToGlobal(Offset.zero, ancestor: page) & button.size;
      });
      try {
        await _opening.forward(from: 0).orCancel;
      } on TickerCanceled {
        return;
      }
      if (!mounted) return;
      if (!_foreground || ModalRoute.isCurrentOf(context) == false) {
        setState(() {
          _watching = false;
          _origin = null;
        });
        return;
      }
    }
    final player = WrappedPlayer(
        plan: _plan!, preferences: _prefs, audio: _prefs.sound ? _audio : null);
    widget.history.markWatched().ignore();
    Navigator.of(context).pushReplacement(WrappedPlayerRoute(
      builder: (_) {
        // Until the new route is built we still own the player on a quick close.
        if (player.audio != null) _audio = null;
        return player;
      },
    ));
  }

  void _continue() {
    if (!_waiting || !_foreground || _busy || _error != null) return;
    if (ModalRoute.isCurrentOf(context) == false) {
      setState(() => _waiting = false);
      return;
    }
    if (_question == null && !_canWatch) {
      if (_plan != null) {
        _soundLimit ??= Timer(const Duration(seconds: 12), () {
          _ready = true;
          _continue();
        });
      }
      return;
    }
    _soundLimit?.cancel();
    _soundLimit = null;
    setState(() => _waiting = false);
    _watch();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _kept?.dispose();
    _soundLimit?.cancel();
    _nudge.dispose();
    _opening.dispose();
    _audio?.dispose().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    return LayoutBuilder(builder: (context, screen) {
      final unit =
          screen.maxWidth * view.devicePixelRatio / view.physicalSize.width;
      final media = MediaQuery.of(context);
      return Stack(fit: StackFit.expand, children: [
        AbsorbPointer(
            absorbing: _watching,
            child: MediaQuery(
              data: media.copyWith(padding: media.padding * unit),
              child: ScaffoldMessenger(
                child: Scaffold(
                  backgroundColor: Paper.cream,
                  appBar: AppBar(
                    toolbarHeight: 48 * unit,
                    leadingWidth: 52 * unit,
                    systemOverlayStyle: SystemUiOverlayStyle.dark.copyWith(
                        statusBarColor: Colors.transparent,
                        systemNavigationBarColor: Paper.cream,
                        systemNavigationBarIconBrightness: Brightness.dark),
                    elevation: 0,
                    scrolledUnderElevation: 0,
                    backgroundColor: Paper.cream,
                    leading: IconButton(
                        style: Paper.iconStyle(Paper.ink),
                        icon: const Icon(AppIcons.arrow_back_rounded),
                        color: Paper.ink,
                        tooltip: context.l10nText('Back'),
                        onPressed: () => Navigator.pop(context)),
                  ),
                  body: SafeArea(
                      top: false,
                      child: LayoutBuilder(
                          builder: (context, box) =>
                              _body(context, box, unit))),
                ),
              ),
            )),
        if (_origin != null)
          IgnorePointer(
              child: CustomPaint(
                  painter: OpeningPage(_origin!, _opening, screen.biggest))),
      ]);
    });
  }

  Widget _body(BuildContext context, BoxConstraints box, double unit) {
    final side = math.min(260 * unit, box.maxWidth * .62);
    final content = Center(
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: _content(context, side))));
    final button = Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child:
            SizedBox(key: _button, width: 440, child: _watchButton(context)));

    // A narrow label can wrap until the pinned button fills the whole page.
    final labelSize = MediaQuery.textScalerOf(context).scale(25);
    if (box.biggest.shortestSide <
        4 * labelSize + 2 * kMinInteractiveDimension) {
      return SingleChildScrollView(
          child: Column(children: [content, if (_error == null) button]));
    }
    return Column(children: [
      Expanded(child: LayoutBuilder(builder: (context, viewport) {
        return SingleChildScrollView(
            child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: viewport.maxHeight),
                child: content));
      })),
      if (_error == null) button,
    ]);
  }

  Widget _content(BuildContext context, double side) {
    final title =
        context.l10nFilled('Your {year}', {'year': widget.history.year});
    final error = _error == null ? null : context.l10nText(_error!);
    final note =
        context.l10nText('Your year, day by day. It stays on this phone.');
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: WrappedCover(film: _cover, image: _kept, side: side)),
          const SizedBox(height: 16),
          Text(title, style: Paper.type(context, title, 38)),
          const SizedBox(height: 4),
          Text(note,
              style: Paper.type(context, note, 21,
                  hand: true, color: Paper.green)),
          SizedBox(
              height:
                  MediaQuery.textScalerOf(context).scale(16) > 22 ? 40 : 24),
          if (error != null)
            Text(error, style: Paper.type(context, error, 22))
          else ...[
            _payment(),
            PaperSwitch(
                label: context.l10nText('Show amounts'),
                value: _prefs.amounts,
                toggle: (value) => setState(() => _prefs.amounts = value)),
            PaperSwitch(
                label: context.l10nText('Show names'),
                value: _prefs.names,
                toggle: (value) {
                  setState(() => _prefs.names = value);
                  _prepare();
                }),
            PaperSwitch(
                label: context.l10nText('Play sound'),
                value: _prefs.sound,
                toggle: (value) {
                  setState(() => _prefs.sound = value);
                  _mix();
                  _continue();
                }),
          ],
        ]);
  }

  Widget _payment() {
    final question = _question;
    final child = question == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: AnimatedBuilder(
              animation: _nudge,
              builder: (_, child) => Transform.translate(
                  offset: Offset(
                      _reduced ? 0 : math.sin(2 * math.pi * _nudge.value) * 5,
                      0),
                  child: child),
              child: SizedBox(
                  width: double.infinity,
                  child: WrappedPayment(
                      question: question, answer: _busy ? null : _answer)),
            ));
    return KeyedSubtree(
        key: _card,
        child: _reduced
            ? child
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, size) => SizeTransition(
                    sizeFactor: size, axisAlignment: -1, child: child),
                child: child,
              ));
  }

  Widget _watchButton(BuildContext context) {
    final loading = _waiting || (_busy && _question != null);
    return PaperButton(context.l10nText(loading ? 'Getting ready' : 'Watch'),
        press: loading ? null : _watch,
        busy: loading,
        height: 58,
        size: 25,
        icon: PhosphorIconsFill.play);
  }
}
