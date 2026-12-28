part of 'film.dart';

extension _PlaceNames on _Scroll {
  List<_Label> tags(_Type type) {
    final boxes = <Rect>[], result = <_Label>[];
    final ranked = [...stops]..sort((a, b) => b.days.compareTo(a.days));
    final links = [
      for (final z in stops)
        for (var k = 0; k <= 6; k++) _lerp(z.from, z.foot, k / 6)
    ];
    for (final q in ranked.take(5)) {
      final face = q.main ? _Face.bold : _Face.hand;
      final chars = q.place.name.runes.take(32).toList();
      final end = 1 + (q.open - 1) / speed;
      for (final factor in [1.0, .87, .75, .66]) {
        final em = (q.main ? 34 : 26) * factor;
        var word =
            String.fromCharCodes(chars) + (chars.length < q.place.name.runes.length ? '…' : '');
        while (chars.length > 2 && type.width(word, face, em) > 165 * factor) {
          chars.removeLast();
          word = '${String.fromCharCodes(chars)}…';
        }
        final w = type.width(word, face, em) + 6, h = em * .8;
        var score = -1e9;
        Rect? winner;
        for (var a = 0; a < 48; a++) {
          final co = math.cos(a * _tau / 48), si = math.sin(a * _tau / 48);
          for (final e in [
            15,
            22,
            30,
            40,
            if (factor < 1) ...[55, 80, 110, 145]
          ]) {
            final x = q.x + co * (q.radius + e * scale + w * .42 * co.abs()),
                y = q.y + si * (q.radius + e * scale + h * .5);
            final b = Rect.fromCenter(center: Offset(x, y), width: w, height: h);
            if (b.left < 16 || b.right > 526 || b.top < 88 || b.bottom > 636) continue;
            double dist(double x, double y) =>
                hypot(x - clamp(x, b.left, b.right), y - clamp(y, b.top, b.bottom));
            var clear = 30.0;
            for (final z in stops) {
              clear = math.min(clear, dist(z.x, z.y) - z.radius - 10 * scale);
              if (clear <= -2) break;
            }
            if (clear <= -2) continue;
            for (final z in boxes) {
              clear = math.min(
                  clear,
                  math.max(math.max(z.left - b.right, b.left - z.right),
                      math.max(z.top - b.bottom, b.top - z.bottom)));
            }
            for (final p in links) {
              clear = math.min(clear, dist(p.$1, p.$2) - 3);
              if (clear <= -2) break;
            }
            final v = math.min(clear, 5.0) * 6 - e;
            if (clear > (stops.length > 16 ? 1 : -2) && v > score) {
              score = v;
              winner = b;
            }
          }
        }
        if (winner != null) {
          boxes.add(winner.inflate(4));
          result.add(_Label(
              word, (winner.left + 3, winner.center.dy + em * .28), em, q.main, _paper, end + .09));
          break;
        }
      }
    }
    return result;
  }
}

extension _Winding on _Frame {
  void places(_Cut c, double beat) {
    behind(c, beat);
    growPage(c, beat, _green);
    final scroll = s.scroll, time = 1 + (beat - 1) * scroll.speed;
    final dim = _Page.green.dim, stroke = math.sqrt(scroll.scale);

    for (final q in scroll.stops) {
      final start = q.index == 0 ? .74 : q.arrival;
      if (time <= start) break;
      final u = clamp((time - start) / (q.start - start));
      drawPath(_trim(art.path(q.link), 0, u), dim, 2.5 * stroke);
      shapes++;
    }
    for (final q in scroll.stops) {
      if (time <= q.start) break;
      final dt = (time - q.open) * _beat;
      final u = 1 - _pow(1 - clamp((time - q.start) / (q.open - q.start)), 1.85);
      final ink = q.main && dt >= 0 ? _paper : dim;
      final turn = q.main ? q.side * kick(dt, 3.8 * deg, .4, .08, .64) : 0.0;
      canvas.save();
      if (turn != 0) {
        final p = q.foot;
        canvas.translate(p.$1, p.$2);
        canvas.rotate(turn);
        canvas.translate(-p.$1, -p.$2);
      }
      drawPath(_trim(art.path(q.coil), 0, u), ink, (q.main ? 2.9 : 2.5) * stroke);
      if (dt > .55 && probe == null) {
        restingBlades(q, q.leaves, ink);
      } else {
        for (final b in q.leaves) {
          if (b.land > time) break;
          final v = (time - b.land) * _beat;
          final k = s01(v / .093);
          blade(b,
              scale: k * (1 + kick(v, .26, .25, .083, .46)),
              turn: b.angle + q.side * (1 - k) * .7,
              color: ink);
        }
        flush();
      }
      canvas.restore();
    }
    signedHeader(_paper, s01((beat - .26) / .48) * (1 - s01((beat - 15.45) / .5)));
    if (beat > 1) writeLabels(c, art.tags.putIfAbsent(scroll, () => scroll.tags(type)));
    placeCount(c, time, scroll.stops);
  }

  void placeCount(_Cut c, double beat, List<_Stop> stops) {
    final end = c.end - .27;
    line('You left leaves', 706, c.start + _bt(1.34), end, _paper);
    final open = stops.where((p) => p.open <= beat);
    final n = open.length;
    if (n == 0) return;
    final at = open.map((s) => s.open).reduce(math.max);
    final digits = stops.length > 12, word = digits ? '$n' : _count(n);
    withCount('in', word, n == 1 ? 'place.' : 'places.', 756, c.start + _bt(1.72), end, _paper,
        changed: c.start + _bt(1 + (at - 1) / s.scroll.speed), handwritten: digits);
    note(s.reel.copy(c.scene, amounts).note, 35, 802, c.start + _bt(9.04), end, _paper,
        max: 472, duration: .62);
  }
}
