part of 'film.dart';

// Each individual path can be made between two turns of the event loop.
class _Paths {
  _Paths(int count, this.draw) : _paths = List<Path?>.filled(count, null);
  final List<Path?> _paths;
  final Path Function(int) draw;
  Path operator [](int i) => _paths[i] ??= draw(i);
}

extension _Preload on _Art {
  // Font measurement and native paths need the UI isolate. Yield to the
  // intro between small batches while it is waiting for the plan.
  Future<void> prepare() async {
    final watch = Stopwatch()..start();
    for (final _ in _supply()) {
      if (watch.elapsedMicroseconds < 1200) continue;
      await Future<void>.delayed(Duration.zero);
      watch.reset();
    }
    final recorder = PictureRecorder();
    _Frame(this, Canvas(recorder), 0, false, false, const Rect.fromLTWH(0, 0, 540, 960)).draw();
    recorder.endRecording().dispose();
  }

  Iterable<Object> _supply() sync* {
    for (final q in s.opening.dots) {
      yield dots[q.i];
    }
    yield examples;
    yield metric;
    for (final d in s.days) {
      yield waiting[d.i];
      yield leaves[d.i];
    }
    yield ground;
    yield dates;
    if (s.script.lending) yield loanLabels;
    yield legend;
    if (s.year.bills.isNotEmpty && s.meadow.waves.isNotEmpty) {
      for (final heads in s.meadow.waves.values) {
        final wave = _CloverWave(heads);
        cloverWaves.add(wave);
        for (final h in heads) {
          wave.include(this, h);
          yield h;
        }
      }
    } else if (s.year.bills.isNotEmpty) {
      for (final h in s.meadow.heads) {
        yield path(h.stalk);
        for (final leaflet in h.crown) {
          yield path(leaflet.body);
          yield path(leaflet.vein);
        }
        final recorder = PictureRecorder();
        _Frame(this, Canvas(recorder), 0, false, false, const Rect.fromLTWH(0, 0, 540, 960))
            .crown(h, 8.25, (0, 0), 0, 1);
        yield crowns[h] = recorder.endRecording();
      }
    }
    if (s.year.accounts.isNotEmpty) {
      for (final bank in s.roots.banks) {
        for (final line in bank.lines) {
          yield path(line.shape);
        }
      }
    }
    for (final f in s.flowers) {
      for (final (shape, _) in f.eye) {
        yield path(shape);
      }
    }
    if (s.year.categories.isNotEmpty) {
      yield cutNames;
      for (final q in s.collage.leaves) {
        yield path(q.cut.outline);
        yield path(q.cut.cuts);
      }
    }
    if (s.year.places.isNotEmpty) {
      yield tags[s.scroll] = s.scroll.tags(type);
      for (final q in s.scroll.stops) {
        yield path(q.link);
        yield path(q.coil);
      }
    }
    if (s.year.openedAt.isNotEmpty) {
      yield sunrise;
      yield disc;
      for (final m in s.daylight.months) {
        yield path(m.line);
      }
      for (final d in s.days) {
        yield cached(('dawn', d.i), () => dot(3.6, d.i));
      }
    }
    for (final q in s.signatures) {
      for (final l in q.lines) {
        yield path(l.path);
      }
      yield path(q.ink);
    }
    for (final order in [
      if (s.year.categories.isNotEmpty) ...[s.standing, s.collage],
      if (s.year.places.isNotEmpty) s.scroll,
      if (s.year.people.isNotEmpty && s.writing != null) s.handLeaves,
      ...s.signatures
    ]) {
      for (final b in order.blades) {
        yield cached(b, b.shape);
      }
    }
  }
}
