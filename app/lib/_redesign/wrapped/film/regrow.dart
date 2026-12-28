part of 'film.dart';

extension _Growth on _Frame {
  void fromSheet(_Cut c, double beat) {
    if (beat < 1) behind(c, beat);
    final ink = s.background(c.scene);
    final edge = growPage(c, beat, ink);
    if (edge != null) {
      canvas.save();
      canvas.clipPath(edge);
    }
    foreground = true;
    if (c.scene == WrappedScene.loans) {
      final k = bez(.24, 0, .26, 1)((beat - .12) / .85);
      if (k > 0) {
        canvas.save();
        canvas.translate(0, 600 * (1 - k));
        canvas.scale(1, k);
        illustrationOnly = true;
        draw();
        canvas.restore();
      }
      if (beat > .16) words();
    } else {
      spiral(c, beat);
    }
    if (edge != null) canvas.restore();
  }

  // The old spiral starts as twelve standing months. After a different
  // sheet there are no months to wind up, so draw it from the first day.
  void spiral(_Cut c, double beat) {
    final last = c.scene == WrappedScene.lastPage;
    final k = bez(.35, 0, .42, 1)((beat - .12) / (last ? 1.22 : 1.74));
    final stem = last ? _green : _Page.green.dim;
    final (z, x, y, angle) = view;
    canvas.save();
    canvas.translate(270 + x, 480 + y);
    canvas.rotate(angle * deg);
    canvas.scale(z);
    canvas.translate(-270, -480);
    if (k > 0) {
      drawPath(_trim(art.coil, 0, k, art.metric), stem, 1.5);
      for (final d in s.days) {
        if (d.onCoil > k) break;
        final u = mix(s01((k - d.onCoil) / .037), 1, s01((beat - (last ? 1.32 : 1.82)) / .17));
        final hue = last
            ? d.quiet
                ? _ink
                : s.nameIndex.containsKey(d.i)
                    ? _blueInk
                    : _green
            : stem;
        if (d.quiet) {
          waitDot(d.i, d.coil, 2.05 * u, hue, kind: 'dayDot');
        } else {
          final scale = d.coilSize * u;
          if (d.len * scale < 1.2) continue;
          probe?.mark('leaf', d.i, d.coil, d.rotCoil, d.len * scale, d.width * scale, hue);
          put(2, art.leaves[d.i], hue, d.coil, d.rotCoil, scale);
        }
      }
      flush();
      for (final ring in s.loans) {
        final u = s01((k - ring.day.onCoil) / .026);
        final size = ring.endSeat.scale * u;
        if (size * ring.radius < 1.2) continue;
        final hue = last ? _rasp : stem;
        final p = ring.settled;
        put(3, art.path(ring.shape), hue, p, 0, size, size, 1.9 * size);
        if (ring.loan.isBack) {
          put(4, art.path(ring.pearl), hue, _offset(p, ring.gap.$1 * size, ring.gap.$2 * size), 0,
              size);
        }
      }
      if (s.flowers.isNotEmpty) {
        for (final f in s.flowers) {
          if (t < f.open - .05 || f.day.onCoil > k) continue;
          final a = f.day.coil, b = f.point(t);
          final u = _ease((t - f.open + .05) / .14);
          final p = _lerp(a, b, u);
          batch(2, stem, 1.2)
            ..moveTo(a.$1, a.$2)
            ..lineTo(p.$1, p.$2);
        }
        flush();
        blooms();
      }
      flush();
    }
    canvas.restore();
    if (beat > .2) {
      signedHeader(last ? _ink : _paper, s01((beat - .28) / .59));
      if (last) {
        line(script.title, 706, c.start + .16, null, _ink);
        line(script.ending, 756, c.start + .36, null, _ink);
        if (t >= script.pressAt(_Key.leaves) - .3) key();
      } else {
        incomeCaption();
      }
    }
  }
}
