import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';

import '../data/wrapped_season.dart';
import '../look/paper.dart';
import '../player/wrapped_preferences.dart';
import '../player/wrapped_route.dart';
import 'wrapped_cover.dart';
import 'wrapped_covers.dart';
import 'wrapped_library.dart';
import 'wrapped_opening.dart';

export 'wrapped_library.dart';

/// A dismissed Home card never removes the permanent You entry.
class WrappedDoor extends StatefulWidget {
  const WrappedDoor(
      {super.key,
      required this.library,
      required this.home,
      required this.year,
      this.version = (1, false)});
  final WrappedLibrary library;
  final bool home;
  final int year;
  final (int, bool) version;
  @override
  State<WrappedDoor> createState() => _WrappedDoorState();
}

class _WrappedDoorState extends State<WrappedDoor>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final AnimationController _growth;
  final _touches = <int>{};
  ValueNotifier<bool>? _scroll;
  Timer? _quiet;
  WrappedCoverSlot? _slot;
  WrappedHistory? _history;
  Offset? _finger;
  int _edition = 0;
  bool _current = false;
  bool _foreground = WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool _shown = false;
  bool get _active =>
      mounted && _current && _foreground && widget.library.enabled.value;
  bool get _still => _touches.isEmpty && _scroll?.value != true;

  @override
  void initState() {
    super.initState();
    _growth = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 250));
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    widget.library.enabled.addListener(_switch);
    _initialCard();
  }

  void _initialCard() {
    final slot = widget.library.initialSlot(widget.year, onHome: widget.home);
    if (slot != null) {
      _history = WrappedHistory(profileId: slot.profile, year: slot.year);
      _attach(slot);
      _shown = true;
      _growth.value = 1;
    }
  }

  @override
  void dispose() {
    _quiet?.cancel();
    _scroll?.removeListener(_activity);
    _slot?.removeListener(_picture);
    _growth.dispose();
    widget.library.enabled.removeListener(_switch);
    WidgetsBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position.isScrollingNotifier;
    if (_scroll != scroll) {
      _scroll?.removeListener(_activity);
      _scroll = scroll?..addListener(_activity);
    }
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (_current != current) {
      _current = current;
      _schedule();
    }
  }

  @override
  void didUpdateWidget(WrappedDoor old) {
    super.didUpdateWidget(old);
    if (old.library != widget.library ||
        old.year != widget.year ||
        old.home != widget.home) {
      old.library.enabled.removeListener(_switch);
      widget.library.enabled.addListener(_switch);
      _attach(null);
      _initialCard();
      _schedule();
    } else if (old.version != widget.version) {
      final slot = _slot;
      if (slot != null && !widget.library.matchesProfile(slot)) _attach(null);
      if (!_shown && _still) _initialCard();
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _touches.clear();
    _schedule();
  }

  void _switch() {
    setState(() {
      if (!widget.library.enabled.value) _attach(null);
      _schedule();
    });
  }

  void _schedule() {
    final edition = ++_edition;
    _quiet?.cancel();
    if (!_active) {
      _growth.stop();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && edition == _edition) _bind(edition).ignore();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _bind(int edition) async {
    final door = widget;
    final library = door.library;
    final season = library.season;
    if (!season.canOpen(door.year) || (door.home && door.year != season.year)) {
      return;
    }
    bool current() => _active && edition == _edition;
    final id = await library.profile();
    if (!current()) return;
    if (_slot != null && _slot!.profile != id) setState(() => _attach(null));
    if (id == null) return;
    final history = WrappedHistory(profileId: id, year: door.year);
    if (door.home && await history.dismissed) {
      if (current() && _slot != null) setState(() => _attach(null));
      return;
    }
    await library.access();
    if (!current()) return;
    final slot = library.covers.slot(id, door.year);
    final eligible = library.eligible(id, door.year);
    final restore = slot.restore();
    if (eligible == null) await restore;
    if (await library.profile() != id || !slot.valid || !current()) return;
    _history = history;
    if (_slot != slot) {
      _attach(slot);
      _picture(immediate: eligible == true || slot.value != null);
    } else if (eligible != null && eligible != _shown) {
      _picture(immediate: eligible);
    }
    await restore;
    if (!current() || !slot.valid) return;
    _activity();
  }

  void _attach(WrappedCoverSlot? slot) {
    _slot?.removeListener(_picture);
    _slot = slot?..addListener(_picture);
    _shown = false;
    _growth.reset();
  }

  void _pointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _touches.add(event.pointer);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _touches.remove(event.pointer);
    } else {
      return;
    }
    _activity();
  }

  void _activity() {
    _quiet?.cancel();
    if (!_active || !_still) {
      _growth.stop();
      return;
    }
    final slot = _slot;
    if (slot == null) return;
    if (!_growth.isCompleted && _available) _picture();
    final library = widget.library;
    if (!library.needsCheck(slot)) return;
    final edition = _edition;
    void check() {
      bool current() => _active && edition == _edition && _slot == slot;
      if (current() && _still) library.check(slot, current).ignore();
    }

    if (slot.stamp == null || (slot.value == null && _available)) {
      check();
    } else {
      _quiet = Timer(const Duration(seconds: 3), check);
    }
  }

  bool get _available {
    final slot = _slot;
    if (slot == null || !slot.valid) return false;
    return widget.library.eligible(slot.profile, slot.year) ??
        (slot.value != null);
  }

  void _picture({bool immediate = false}) {
    if (!_available) {
      if (!_shown) return;
      setState(() {
        _shown = false;
        _growth.reset();
      });
      return;
    }
    if (!_active || (widget.home && !_still && !_growth.isCompleted)) return;
    setState(() => _shown = true);
    if (immediate || !widget.home || Paper.still(context)) {
      _growth.value = 1;
    } else if (!_growth.isCompleted && !_growth.isAnimating) {
      _growth.forward();
    }
  }

  void _dismiss() {
    _history!.dismiss().ignore();
    _quiet?.cancel();
    setState(() {
      _edition++;
      _attach(null);
    });
  }

  Future<void> _open() async {
    final finger = _finger;
    _finger = null;
    final library = widget.library;
    final slot = _slot;
    if (library.opening || slot == null || !_available) return;
    library.opening = true;
    final history = _history!;
    try {
      final prefs = WrappedPreferences(await SharedPreferences.getInstance());
      final id = await library.profile();
      if (!mounted ||
          !_active ||
          _slot != slot ||
          !_available ||
          id != history.profileId) {
        return;
      }
      final navigator = Navigator.of(context);
      final screen =
          navigator.overlay!.context.findRenderObject()! as RenderBox;
      final card = context.findRenderObject()! as RenderBox;
      final from = screen.globalToLocal(
          finger ?? card.localToGlobal(card.size.center(Offset.zero)));
      await navigator.push(WrappedOpeningRoute(
          reduced: Paper.still(context),
          builder: (_) => WrappedOpening(
              from: from,
              load: () => library.open(slot),
              prepare: library.prepare,
              soundtrack: library.soundtrack,
              history: history,
              preferences: prefs)));
    } catch (_) {
      // Leave the door available if profile or preference storage failed.
    } finally {
      library.opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final slot = _slot;
    if (!_shown ||
        slot == null ||
        !slot.valid ||
        !widget.library.matchesProfile(slot) ||
        widget.library.eligible(slot.profile, slot.year) == false) {
      return const SizedBox.shrink();
    }
    final card = _card(context);
    if (!widget.home) return card;
    return SizeTransition(
      sizeFactor: _growth.drive(CurveTween(curve: Curves.easeOut)),
      axisAlignment: -1,
      child: card,
    );
  }

  Widget _card(BuildContext context) {
    final home = widget.home;
    final label = context.l10nFilled(
        home ? 'Your {year} is ready' : 'Your {year}', {'year': widget.year});
    final shape = home
        ? const PaperCut()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppColors.borderColor(context)));
    return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Material(
            color: home ? Paper.cream : AppColors.cardColor(context),
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: shape,
              overlayColor: home
                  ? WidgetStatePropertyAll(Paper.green.withValues(alpha: .12))
                  : null,
              onTapUp: (tap) => _finger = tap.globalPosition,
              onTap: _open,
              child: LayoutBuilder(builder: (context, box) {
                final compact = box.maxWidth < 230;
                final cover = WrappedCover(
                    image: _slot!.value,
                    side: compact
                        ? 38
                        : home
                            ? 58
                            : 40);
                final leading = home
                    ? cover
                    : ClipPath(
                        clipper: const ShapeBorderClipper(shape: PaperCut()),
                        child: cover,
                      );
                final text = Text(label,
                    style: home
                        ? Paper.type(context, label, 23)
                        : Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: AppColors.textPrimary(context),
                            fontWeight: FontWeight.w700));
                final trailing = home
                    ? IconButton(
                        tooltip: context.l10nText('Close'),
                        color: Paper.ink,
                        style: Paper.iconStyle(Paper.ink),
                        icon: const Icon(AppIcons.close, size: 18),
                        onPressed: _dismiss)
                    : Icon(AppIcons.chevron_right_rounded,
                        size: 19, color: AppColors.textSecondary(context));
                return Padding(
                    padding: EdgeInsets.fromLTRB(home ? 12 : 16, home ? 10 : 9,
                        home ? 4 : 16, home ? 10 : 9),
                    child: compact
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [leading, trailing]),
                                text,
                              ])
                        : Row(children: [
                            leading,
                            const SizedBox(width: 14),
                            Expanded(child: text),
                            trailing
                          ]));
              }),
            )));
  }
}
