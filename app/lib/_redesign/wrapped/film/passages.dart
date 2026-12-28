part of 'film.dart';

extension _Passages on _Story {
  _CloseUp closeBefore(_Cut c) => c.before?.scene == WrappedScene.smallestDay ? small : large;
  _Order orderBefore(_Cut c) => switch (c.before?.scene) {
        WrappedScene.categories => collage,
        WrappedScene.places => scroll,
        WrappedScene.hour => daylight,
        _ => standing,
      };

  P originOf(_Cut c) => switch (c.before?.scene) {
        null => large.origin,
        WrappedScene.smallestDay => small.origin,
        WrappedScene.person => writing!.origin,
        WrappedScene.people => signatures.last.end,
        WrappedScene.shared => meadow.origin,
        WrappedScene.accounts || WrappedScene.fees => roots.origin,
        WrappedScene.loans => standingLoans[script.loans.lastIndexWhere((l) => l.isBack)].at,
        WrappedScene.income => flowers.last.center,
        WrappedScene.pay => _head,
        _ => orderBefore(c).origin,
      };

  ColourPage sheet(_Cut c) => sheets.putIfAbsent(c, () {
        final p = originOf(c);
        return ColourPage(
            t0: c.start,
            dur: .59,
            middle: (_) => p,
            seed: 3 + c.scene.index,
            ease: bez(.19, .38, .31, 1));
      });

  Color background(WrappedScene? scene) => switch (scene) {
        WrappedScene.places ||
        WrappedScene.income ||
        WrappedScene.pay ||
        WrappedScene.stayed =>
          _green,
        WrappedScene.person || WrappedScene.people => _blueInk,
        WrappedScene.loans => _rasp,
        WrappedScene.hour => daylight.light(10).top,
        _ => _paper,
      };
  Color topAt(double time) {
    final c = reel.at(time);
    if (c == null) return pageAt((270, 0), time).color;
    if (c.scene == WrappedScene.hour) {
      if (time < c.start + .59 && !sheet(c).has((270, 0), time)) return background(c.before?.scene);
      return daylight.light(c.local(time)).top;
    }
    if (c.source != null && (c.before?.source != null || c.before == null)) {
      return pageAt((270, 0), reel.sourceTime(c, time)).color;
    }
    return time >= c.start + .59 || sheet(c).has((270, 0), time)
        ? background(c.scene)
        : background(c.before?.scene);
  }

  void preparePassages() {
    for (final c in reel.cuts) {
      switch (c.scene) {
        case WrappedScene.categories:
          collage;
        case WrappedScene.places:
          scroll;
        case WrappedScene.hour:
          daylight;
        case WrappedScene.people:
          signatures;
        case WrappedScene.shared:
          meadow;
        case WrappedScene.accounts:
          roots;
        case WrappedScene.pay:
          payFlower;
        default:
          break;
      }
      if (c.source == null || c.before != null && c.before!.source == null) sheet(c);
    }
  }
}

extension _Directions on _Frame {
  void play(_Cut? c, double time) {
    cut = c;
    if (c == null) {
      draw();
      return;
    }
    final beat = c.local(time);
    if (c.source != null) {
      if (c.before != null && c.before!.source == null) {
        if (c.scene == WrappedScene.person && beat < 8.6) {
          fromLeaves(c, beat);
          return;
        }
        if (c.scene == WrappedScene.stayed && beat < 1.09) {
          returnToVine(beat);
          return;
        }
        final regrow = switch (c.scene) {
          WrappedScene.loans => beat < 2.02,
          WrappedScene.income || WrappedScene.lastPage => beat < 2.02 || t < s.homeEnd,
          _ => false,
        };
        if (regrow) {
          fromSheet(c, beat);
          return;
        }
      }
      draw();
      return;
    }
    switch (c.scene) {
      case WrappedScene.smallestDay:
        smallest(c, beat);
      case WrappedScene.categories:
        categories(c, beat);
      case WrappedScene.places:
        places(c, beat);
      case WrappedScene.hour:
        hour(c, beat);
      case WrappedScene.people:
        people(c, beat);
      case WrappedScene.shared:
        shared(c, beat);
      case WrappedScene.accounts:
        accounts(c, beat);
      case WrappedScene.fees:
        fees(c, beat);
      case WrappedScene.pay:
        pay(c, beat);
      default:
        throw StateError('Missing original clock for ${c.scene}');
    }
  }

  Path? growPage(_Cut c, double beat, Color color) {
    final page = s.sheet(c);
    final time = c.start + beat * _beat;
    if (time >= page.t1) {
      canvas.drawColor(color, BlendMode.src);
      calls++;
      return null;
    }
    final p = page.mid(time);
    final path = Path();
    final k = page.size(time);
    final r = hypot(math.max(p.$1 - bounds.left, bounds.right - p.$1),
        math.max(p.$2 - bounds.top, bounds.bottom - p.$2));
    final scale = k + math.max(0.0, r / 962 - 1) * _pow(k, 4);
    add(path, art.cached(page, page.blob), p, page.angle(time), scale, scale, page.origin);
    drawPath(path, color);
    probe?.mark('page', c.scene.index, p, 0, scale * page.radius, scale * page.radius, color);
    return path;
  }

  void behind(_Cut c, double beat) {
    final prev = c.before;
    final page = s.background(prev?.scene);
    canvas.drawColor(page, BlendMode.src);
    if (beat >= 1) return;
    if (prev == null || prev.scene == WrappedScene.smallestDay) {
      release(s.closeBefore(c), 0);
      return;
    }
    hold((prev, bounds, amounts), (canvas) {
      final end = prev.end - .002;
      return _Frame(art, canvas, s.reel.sourceTime(prev, end), amounts, false, bounds)
        ..play(prev, end);
    });
  }

  // A moving camera or turning page can reuse a drawing held at one instant.
  // Keep just this one recording, including its crop and privacy choice.
  void hold(Object key, _Frame Function(Canvas) record) {
    if (art.behindKey != key) {
      final recorder = PictureRecorder();
      art.backdropShapes = record(Canvas(recorder)).shapes;
      art.backdrop?.dispose();
      art.backdrop = recorder.endRecording();
      art.behindKey = key;
    }
    canvas.drawPicture(art.backdrop!);
    shapes += art.backdropShapes;
    calls++;
  }

  void fromLeaves(_Cut c, double beat) {
    final source = s.orderBefore(c);
    final close = source == s.standing;
    behind(c, beat);
    final edge = growPage(c, beat, _blueInk);
    if (edge != null) {
      canvas.save();
      canvas.clipPath(edge);
    }
    name();
    if (close && beat < 1.7) {
      release(s.closeBefore(c), s01(beat / 1.7), tint: _Page.blue.dim);
    } else {
      if (close && beat < 5.4) {
        final weight = 1 - s01((beat - 3.74) / 1.62);
        for (final stem in s.field.stems) {
          final path = art.cached(('held', stem),
              () => smooth([for (var j = 0; j < 13; j++) stem.at(j / 12)], closed: false));
          drawPath(_trim(path, 0, weight), _Page.blue.dim, 1.5);
        }
        for (final d in s.days) {
          if (d.quiet) put(1, art.leaves[d.i], _Page.blue.dim, d.stem, 0, .83 * weight);
        }
      }
      if (source is _Daylight) nightStems(beat);
      final spent = <int>{};
      for (final b in source.blades) {
        final i = b.day, trip = s.marks[i]?.flight;
        if (trip != null && spent.add(i)) {
          toLetter(b, trip, false);
        } else {
          final drop = s01((beat - 4 - (i % 19) * .028) / 1.3);
          if (drop < 1) {
            blade(b, at: _offset(b.p, 0, drop * 44), scale: 1 - drop, color: _Page.blue.dim);
          }
        }
      }
      // A payment can have neither a known time nor a place. Let that
      // day's leaf open with its own count, before the writing begins.
      for (final i in script.paid) {
        if (!spent.contains(i)) toLetter(s.standing.byDay[i]!.first, s.marks[i]!.flight!, true);
      }
      flush();
    }
    if (edge != null) canvas.restore();
    header();
    personCaption();
  }

  void toLetter(_Blade b, _Trip trip, bool folded) {
    final i = b.day;
    if (t < trip.start) {
      final lit = s01((t - trip.lit + .065) / .12);
      final bounce = kick(t - trip.lit + .04, .55, .28, .09, .52);
      blade(b,
          turn: b.angle - .22 * bounce,
          scale: (folded ? lit : 1) * (1 + bounce),
          color: _blend(_Page.blue.dim, _paper, lit));
      return;
    }
    final d = s.days[i];
    final (p, a, x, y) = s.marks[i]!.pose(t);
    final w = s.writing!.hand ? art.leaves[i] : art.cached(('letter', d), d.onLetter);
    final k = s01((t - trip.start) / .22);
    put(7, w, _paper, p, a * deg, mix(b.width / d.width, x, k), y);
  }
}
