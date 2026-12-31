part of 'film.dart';

extension _Earth on _Frame {
  void accounts(_Cut c, double beat) {
    final descend = bez(.55, 0, .24, 1)((beat - .56) / 1.32);
    if (beat < 1) behind(c, beat);
    final mask = beat < 1 ? growPage(c, beat, _paper) : null;
    if (mask != null) {
      canvas.save();
      canvas.clipPath(mask);
    }
    if (beat >= 1) canvas.drawColor(_paper, BlendMode.src);
    final down = 414 * (1 - descend);
    if (beat < 1.54) gatherMonths(beat, down);
    soil(c, beat, offset: down);
    if (mask != null) canvas.restore();
    writing(c, _paper, 3.42);
  }

  // Feet travel first. The crowns follow in an arc and meet the exact
  // line of the root neck as the ground moves up through the frame.
  void gatherMonths(double beat, double down) {
    final axis = s.roots.axis;
    final target = <P>[...axis.reversed, (259, -116), (259, -245), (259, -385)];
    final u = [for (final p in target) (189 - p.$2) / 574];
    canvas.save();
    canvas.translate(0, down);
    final ease = bez(.50, 0, .27, 1);
    for (final stem in s.field.stems) {
      final side = (stem.x - 270) / 243;
      double progress(double v) => ease((beat - .07 - .22 * v - .09 * side.abs()) / 1.14);
      P sweep(P from, P to, double v) {
        final k = progress(v);
        return _offset(_lerp(_offset(from, 0, -411), to, k), side * 49 * v * math.sin(math.pi * k),
            -23 * v * math.sin(math.pi * k));
      }

      final points = [for (final (j, v) in u.indexed) sweep(stem.at(v), target[j], v)];
      final k = progress(.55);
      final j = axis.length;
      final path = ribbon(points.take(j).toList(), mix(1.5, 8.4, k), mix(1.5, 3.7, k));
      batch(1, _pale).addPath(_path(path), Offset.zero);
      shapes++;
      batch(2, _pale, mix(1.5, 3.7, k))
          .addPath(_path(smooth(points.sublist(j - 1), closed: false)), Offset.zero);
      if (beat >= .94) continue;
      final month = s.year.months[stem.month];
      for (var i = month.from; i <= month.to; i++) {
        final d = s.days[i], v = d.onStem;
        final fold = s01((beat - .08 - .28 * v - .07 * side.abs()) / .46);
        if (fold >= 1) continue;
        final p = sweep(d.stem, (270, 189 - 574 * v), v);
        if (d.quiet) {
          waitDot(i, p, 2.05 * (1 - fold), _pale);
        } else {
          final b = s.standing.byDay[i]!.first;
          blade(b, at: p, turn: _turn(b.angle, 0, fold * .89), scale: 1 - fold);
        }
      }
    }
    flush();
    canvas.restore();
  }

  void soil(_Cut c, double beat, {bool done = false, double offset = 0}) {
    final roots = s.roots;
    final next = c.after?.scene == WrappedScene.fees;
    if (done) {
      canvas.drawColor(_paper, BlendMode.src);
      calls++;
    }
    canvas.save();
    canvas.translate(0, offset);
    final earth = art.cache.putIfAbsent(
        'earth',
        () => Path()
          ..addPath(art.path(roots.horizon), Offset.zero)
          ..lineTo(3000, 164)
          ..lineTo(3000, 3000)
          ..lineTo(-3000, 3000)
          ..lineTo(-3000, 176)
          ..close());
    drawPath(earth, _ink);
    if (done || beat >= 1.54) {
      const ink = _pale;
      drawPath(art.path(roots.stem), ink);
      shapes++;
      drawPath(
          Path()
            ..moveTo(259, -3)
            ..lineTo(259, bounds.top - 480),
          ink,
          3.7);
    }
    final end = next ? c.after!.end - .26 : c.end - .26;
    if (done || beat >= 1.62) {
      for (final b in roots.banks) {
        final ink = b.ink;
        final points = b.lines;
        if (done || beat > 7.02) {
          final path = art.cache.putIfAbsent(b, () {
            final path = Path();
            for (final branch in points) {
              path.addPath(art.path(branch.shape), Offset.zero);
            }
            return path;
          });
          drawPath(path, ink);
          shapes += points.length;
        } else {
          for (final root in points) {
            if (beat <= root.start) continue;
            if (beat >= root.end) {
              batch(0, ink).addPath(art.path(root.shape), Offset.zero);
              shapes++;
              continue;
            }
            final k = root.growth(beat);
            if (k * root.arc.length < 1.2) continue;
            final pts = root.arc.points;
            final n = (k * (pts.length - 1)).floor();
            final partial = [...pts.take(n + 1), root.arc.at(k)];
            final stroke = ribbon(partial, root.width, mix(root.width, root.tip, k) * .54);
            batch(0, ink).addPath(_path(stroke), Offset.zero);
          }
          flush();
        }
        final first = b.index == 0, size = first ? 32.0 : 29.0;
        final name = _account(b.account, amounts);
        final start = done ? c.before!.start : c.start;
        note(amounts && b.account.ending != null ? name : labelWidth(name, b.maxLabel, size, first),
            b.label.$1, b.label.$2, start + _bt(b.lines.first.end + .16), end, ink,
            bold: first, size: size, align: .5, max: b.maxLabel);
        if (probe != null) {
          for (final (j, line) in b.lines.indexed) {
            if (j == 0) continue;
            final a = done ? 1.0 : line.growth(beat);
            final length = line.arc.length * a;
            if (length >= 1.2) {
              probe!.mark('root', b.index * 1000 + j, line.arc.at(a), 0, length, line.width, ink);
            }
          }
        }
      }
    }
    canvas.restore();
    final opacity = (done ? 1.0 : s01((beat - 1.28) / .55)) *
        (next ? 1 : 1 - s01((beat - c.length + .53) / .44));
    signedHeader(_ink, opacity);
  }
}
