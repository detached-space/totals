part of 'film.dart';

extension _Dial on _Frame {
  void hour(_Cut c, double beat) {
    final clock = s.clock, flight = s.flights[c]!;
    final center = clock.center;
    final top = _ease(beat), bump = kick((beat - 1) * _beat, 1, .3, .063, .46);
    if (beat < 1) behind(c, beat);
    final upper = art.cache.putIfAbsent(
        clock,
        () => Path()
          ..addPath(art.path(clock.horizon), Offset.zero)
          ..lineTo(605, -1)
          ..lineTo(-60, -1)
          ..close());
    final edge = center.$2;
    final bottom = mix(bounds.bottom + 2, edge - 3, top);
    paint
      ..color = _ink
      ..style = PaintingStyle.fill;
    canvas.drawRect(Rect.fromLTRB(bounds.left, bottom, bounds.right, bounds.bottom), paint);
    canvas.save();
    canvas.translate(0, (bounds.top - edge - 4) * (1 - top));
    paint.color = _paper;
    canvas.drawRect(Rect.fromLTRB(bounds.left, bounds.top, bounds.right, edge - 4), paint);
    drawPath(upper, _paper);
    if (bounds.left < -50) canvas.drawRect(Rect.fromLTRB(bounds.left, edge - 5, -50, edge), paint);
    if (bounds.right > 588) {
      canvas.drawRect(Rect.fromLTRB(588, edge - 5, bounds.right, edge), paint);
    }
    canvas.restore();
    final grow = _ease((beat - .66) / .68);
    if (grow * _radius >= 1.2) dial(clock, beat, grow, bump);
    if (beat > 7.04) {
      resting(clock);
    } else {
      final enter = s01(beat / .93);
      for (final b in flight.leaving) {
        if (enter < 1) blade(b, scale: 1 - enter, color: _pale, group: -1 - b.group);
      }
      for (final b in clock.blades) {
        final a = takeOff(c, flight, b);
        final phase = (b.day * 17 % 43) / 43;
        final v = beat - b.land;
        final angle = _ray(b.value);
        final waiting = _polar(center, angle, _radius + 4 + 3.8 * (b.day % 3));
        final z = (beat - phase * .18) / 1.04;
        if (z < 1) {
          final ink = _blend(a?.color ?? _pale, _pale, s01(beat / .65));
          collect(a, b, waiting, z, _fade(ink, s01(beat / .26)), lift: 55);
        }
        if (v < .19) {
          final bright = b.value >= 6 && b.value < 18 ? _green : _paper;
          waitDot(b.day, waiting, 1.94 * s01((z - .62) / .38) * (1 - s01(v / .19)), bright);
        }
        if (v > 0) {
          final k = _ease(v / .46);
          final p = _lerp(waiting, b.p, k);
          final size = s01(v / .38);
          final turn = b.angle + (1 - k) * (.63 + phase * .64);
          final pulse = kick((v - .37) * _beat, 1, .36, .081, .44);
          final accent = b.color == _pale ? 0.0 : kick((beat - 5.96) * _beat, .23, .35, .11, .6);
          blade(b,
              at: p,
              turn: turn + .18 * pulse * (b.day.isEven ? -1 : 1),
              scale: size * (1 + .17 * pulse + accent),
              color: _blend(_pale, b.color, s01((beat - 5.89) / .24)));
        }
      }
      flush();
    }
    signedHeader(_ink, s01((beat - 1.18) / .46) * (1 - s01((beat - 11.44) / .52)));
    if (beat > 4.95) clockNotes(c, clock);
  }

  void dial(_Clock clock, double beat, double grow, double bump) {
    final center = clock.center, o = Offset(center.$1, center.$2);
    final r = _radius * (1 + .032 * bump) * grow;
    final circle = Rect.fromCircle(center: o, radius: r);
    for (final day in [true, false]) {
      paint
        ..color = day ? _green : _pale
        ..strokeWidth = 1.55
        ..style = PaintingStyle.stroke;
      canvas.drawArc(circle, day ? math.pi : 0, math.pi, false, paint);
    }
    final sweep = clamp((beat - 1.5) / 4);
    for (var i = 0; i < 24; i++) {
      final a = _ray(i.toDouble()),
          size = (i % 6 == 0
                  ? 11.0
                  : i % 3 == 0
                      ? 7.0
                      : 4.5) *
              grow;
      final k = kick((sweep * 24 - i) * .15, .55, .32, .06, .3);
      final from = _polar(center, a, r - size * (1 + k) - 2), to = _polar(center, a, r - 2);
      paint
        ..color = i >= 6 && i < 18 ? _ink : _paper
        ..strokeWidth = 1.4;
      canvas.drawLine(Offset(from.$1, from.$2), Offset(to.$1, to.$2), paint);
    }
    final reach = s01((beat - 1) / .5) * (1 - s01((beat - 5.5) / .39));
    final rotate = _ray(sweep * 24);
    for (final day in [true, false]) {
      canvas.save();
      canvas.clipRect(
          day ? Rect.fromLTRB(0, 0, 540, center.$2) : Rect.fromLTRB(0, center.$2, 540, 960));
      final color = day ? _ink : _paper;
      if (grow * 8 >= 1.2) put(1, art.cached('pivot', () => dot(4, 5)), color, center, 0, grow);
      if (reach * 5.4 >= 1.2) {
        final end = _polar(center, rotate, r * reach);
        paint
          ..color = color
          ..strokeWidth = 1.7
          ..style = PaintingStyle.stroke;
        canvas.drawLine(o, Offset(end.$1, end.$2), paint);
        put(1, art.cached('hourTip', () => bead(2.7, 8)), color, end, 0, reach);
      }
      flush();
      canvas.restore();
    }
  }

  void clockNotes(_Cut c, _Clock clock) {
    final (x, y) = clock.center;
    final peak = clock.peak;
    final start = c.start + _bt(5.84), end = c.end - .26;
    void label(String word, int h, double dx, double dy) {
      note(word, x + dx, y + dy, start + .02 * h / 6, end, dy < 0 ? _ink : _paper,
          align: .5, bold: peak == h, size: h % 12 == 0 ? 26 : 23, duration: .27);
    }

    label('noon', 12, 0, -47);
    label('midnight', 0, 0, 56);
    label('6 am', 6, -49, -9);
    label('6 pm', 18, 48, 22);
    final copy = s.reel.copy(c.scene, amounts);
    line(copy.first, 706, c.start + _bt(5.27), end, _paper);
    final words = RegExp(r'^around (\d+) (.*)$').firstMatch(copy.second);
    if (words == null) {
      line(copy.second, 756, start, end, _paper);
    } else {
      withCount('around', words[1]!, words[2]!, 756, start, end, _paper);
    }
    if (copy.note.isEmpty) return;
    final labels = art.tags.putIfAbsent(clock, () {
      final tags = _Labels(type, clock);
      tags.place(copy.note, (60, 557), _paper, 7.23, max: 215, reach: 109);
      return tags.labels;
    });
    writeLabels(c, labels);
    if (labels.isEmpty) return;
    final tag = labels.first;
    final p = _offset(tag.p, width(copy.note, _Face.hand, tag.size) * .49, -32);
    final night = clock.blades.where((b) => b.value < 6);
    if (night.isEmpty) return;
    final endPoint = night.map((b) => b.tip).reduce((a, b) => _dist(a, p) < _dist(b, p) ? a : b);
    final gap = _dist(p, endPoint);
    if (gap < 32 || gap > 165) return;
    final q = _lerp(p, endPoint, 1 - 10 / gap);
    pen(
        Path()
          ..moveTo(p.$1, p.$2)
          ..cubicTo(p.$1 + 2, p.$2 - 22, q.$1 - 10, q.$2 + 13, q.$1, q.$2),
        c.start + _bt(7.5),
        end,
        _paper);
  }
}
