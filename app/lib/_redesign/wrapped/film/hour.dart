part of 'film.dart';

// Assemble each plant once. Its cast shadow uses the exact same paths,
// with a different projection about each month's foot at the horizon.
class _Horizon with _PathTransform {
  final stems = Path(), leaves = Path(), shadows = Path(), lines = Path();
  final month = Path();
  void project(Path into, Path source, double k, double shear, double rise) {
    matrix[0] = 1;
    matrix[1] = 0;
    matrix[4] = -shear * rise;
    matrix[5] = k * rise;
    matrix[12] = _horizon * shear * rise;
    matrix[13] = _horizon * (1 - k * rise);
    into.addPath(source, Offset.zero, matrix4: matrix);
  }

  void set(_Frame f, _Light light, double beat) {
    stems.reset();
    leaves.reset();
    shadows.reset();
    lines.reset();
    final garden = f.s.daylight;
    for (final (j, m) in garden.months.indexed) {
      final begin = .39 + .018 * j;
      final rise =
          s01((beat - begin) / .68) * (1 + kick((beat - begin - .57) * _beat, .068, .28, .085, .5));
      if (rise <= .005) continue;
      final k = light.k, shear = k * (m.foot - light.x) / light.far;
      month.reset();
      void dotAt(int i, P p, bool waiting) {
        f.probe?.mark(waiting ? 'bud' : 'quiet', i, p, 0, 4.608, 4.608, light.sky.$2.plant);
        add(month, f.art.cached(('dawn', i), () => dot(3.6, i)), p, 0, .64, .64);
      }

      for (final (i, p) in m.dots) {
        dotAt(i, p, false);
      }
      for (final b in m.leaves) {
        final dt = (beat - b.land) * _beat;
        if (dt <= 0) {
          dotAt(b.day, b.p, true);
          continue;
        }
        final u = s01(dt / (b.length > 28 ? .18 : .108));
        final size = mix(math.min(1, 3.8 / b.length), 1, u) *
            (1 + kick(dt, .37, .3, b.length > 28 ? .148 : .085, .48));
        final a = b.angle + (b.day.isOdd ? .55 : -.55) * (1 - u);
        final w = size * (1 - .37 * (1 - u));
        f.probe?.mark('blade', b.day, b.p, a, b.length * size, b.width * w, light.sky.$2.plant);
        add(month, f.art.leaves[b.day], b.p, a, .64 * w, .64 * size);
      }
      final stem = f.art.path(m.line);
      project(stems, stem, 1, 0, rise);
      project(leaves, month, 1, 0, rise);
      project(lines, stem, -k, shear, rise);
      project(shadows, month, -k, shear, rise);
      f.shapes += m.dots.length + m.leaves.length;
    }
  }
}

extension _TimeOfDay on _Frame {
  void hour(_Cut c, double beat) {
    final light = s.daylight.light(beat), picture = art.horizon;
    final (old, now, u) = light.sky;
    behind(c, beat);
    final edge = growPage(c, beat, old.paper);
    if (edge != null) {
      canvas.save();
      canvas.clipPath(edge);
    }
    picture.set(this, light, beat);
    void drawSky(_Sky sky) {
      final lift = s01((beat - .17) / .98);
      final k = lift * light.radius / 100;
      if (k > .006) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(bounds.left, bounds.top, bounds.right, _horizon));
        canvas.translate(light.x, _horizon - light.lift);
        canvas.scale(k);
        drawPath(light.lift < light.radius ? art.sunrise : art.disc, sky.disc);
        canvas.restore();
      }
      drawPath(picture.lines, sky.shade, 1.35);
      drawPath(picture.shadows, sky.shade);
      drawPath(picture.stems, sky.plant, 1.4);
      drawPath(picture.leaves, sky.plant);
      signedHeader(sky.ink, s01((beat - .8) / .48) * (1 - s01((beat - 11.45) / .5)));
    }

    drawSky(old);
    if (u < 1) {
      canvas.save();
      final (x, y) = light.center;
      final r = math.max(
          1150.0,
          hypot(math.max(x - bounds.left, bounds.right - x),
              math.max(y - bounds.top, bounds.bottom - y)));
      final path = Path();
      add(path, art.disc, light.center, 0, r * s01(u) / 100, r * s01(u) / 100);
      canvas.clipPath(path);
      canvas.drawColor(now.paper, BlendMode.src);
      drawSky(now);
      canvas.restore();
    }
    if (edge != null) canvas.restore();
    if (beat < 8) return;
    final copy = s.reel.copy(c.scene, amounts), end = c.end - .27;
    line(copy.first, 706, c.start + _bt(8), end, now.ink);
    final digits = _hourNumber(s.reel.hour);
    // Noon and midnight have a word of their own.
    if (s.reel.hour % 12 == 0) {
      line(copy.second, 756, c.start + _bt(8.31), end, now.ink);
    } else {
      withCount('around', digits, copy.second.substring('around $digits '.length), 756,
          c.start + _bt(8.31), end, now.ink);
    }
    note(copy.note, 35, 802, c.start + _bt(8.88), end, now.ink, max: 472, duration: .48);
  }

  void nightStems(double beat) {
    final k = 1 - s01((beat - 3.74) / 1.62);
    if (k <= 0) return;
    for (final m in s.daylight.months) {
      drawPath(_trim(art.path(m.line), 0, k), _Page.blue.dim, 1.4);
      for (final (i, p) in m.dots) {
        put(1, art.cached(('dawn', i), () => dot(3.6, i)), _Page.blue.dim, p, 0, .64 * k);
      }
    }
  }
}
