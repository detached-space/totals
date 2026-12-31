part of 'film.dart';

extension _Petals on _Art {
  Path petal(_Petal p) => cached(p, p.shape);

  /// A little wider than the petal: it keeps it apart from the one underneath.
  Path rimOfPetal(_Petal p) => cache[(p, 'rim')] ??= () {
        final rim = Path()..addPath(_path(p.shape(vein: false)), Offset.zero);
        final sx = 1 + 5 / p.width, sy = 1 + 5 / p.length;
        return rim.transform(
            Float64List.fromList([sx, 0, 0, 0, 0, sy, 0, 0, 0, 0, 1, 0, 0, 240 / p.length, 0, 1]));
      }();
  Path get flowerEye => cached('flowerEye', () => bead(_flowerEye, 5));

  /// Twelve, in the order of a sunflower.
  Path get seeds => cache['seeds'] ??= () {
        final path = Path();
        for (var i = 0; i < 12; i++) {
          final (x, y) = _polar((0, 0), i * 137.508 * deg, 25 * math.sqrt((i + .4) / 12));
          path.addPath(_path(dot(2.6, i)), Offset(x, y));
        }
        return path;
      }();
}

extension _TimeOfDay on _Frame {
  void hour(_Cut c, double beat) {
    if (beat < 1) behind(c, beat);
    growPage(c, beat, _ink);
    final flower = s.clockFlower;
    final grown = s01((beat - .45) / .62) / 2;
    if (grown > 0) {
      canvas.save();
      canvas.translate(0, _soil - 600.9);
      drawPath(_trim(art.ground, .5 - grown, .5 + grown), _Page.green.dim, 2);
      canvas.restore();
    }
    final up = step((beat - .85) * _beat, 1.25, .66);
    final leaving = 1 - s01((beat - c.length + .55) / .5);
    if (up > .01) {
      final (turn, head) = flower.head(beat, up);
      bloom(head, turn, up, (p) => flower.open(p, beat), _ink);
      clockNumbers(head, turn, beat, _fade(_paper, leaving));
    }
    signedHeader(_paper, s01((beat - .8) / .48) * leaving);
    hourCaption(c);
  }

  /// The flower on a page of this colour, as it is or all in one [ink].
  void bloom(P head, double turn, double up, double Function(_Petal) open, Color page,
      [Color? ink]) {
    final flower = s.clockFlower, main = flower.main;
    stalk(head, ink ?? _Page.green.dim);
    for (final p in flower.layers) {
      final k = open(p);
      if (k <= .04) continue;
      final color = ink ?? (p.isMain ? _paper : _sun);
      final a = p.angle(k) + turn;
      canvas.save();
      canvas.translate(head.$1, head.$2);
      canvas.rotate(a);
      canvas.scale(p.width / 36 * (.4 + .6 * k), p.length / 100 * k);
      drawPath(art.rimOfPetal(p), page);
      drawPath(art.petal(p), color);
      canvas.restore();
      shapes++;
      probe?.mark('petal', p.hour, _polar(head, a - math.pi / 2, p.length * k * .62), a,
          p.length * k, p.width * (.4 + .6 * k), color);
    }
    canvas.save();
    canvas.translate(head.$1, head.$2);
    canvas.rotate(turn);
    canvas.scale(math.min(1, up * 1.3));
    canvas.save();
    canvas.scale(1.08);
    drawPath(art.flowerEye, page);
    canvas.restore();
    drawPath(art.flowerEye, ink ?? _rasp);
    drawPath(art.seeds, ink == null ? _paper : page);
    canvas.restore();
    shapes += 2;
    // The longest petal carries its number.
    final far = open(main), k = (far - .35) / .65;
    if (k < .05) return;
    final number = _hourNumber(main.hour);
    final v = type.layout(number, _Face.bold, 52, page, 0);
    final p = _polar(head, main.angle(far) + turn - math.pi / 2, main.length * .77 * far);
    canvas.save();
    canvas.translate(p.$1, p.$2 + 14.2 * k);
    canvas.scale(k);
    canvas.drawParagraph(
        v, Offset(-v.maxIntrinsicWidth / 2 - inkMiddle(number, 52), -v.alphabeticBaseline));
    canvas.restore();
    calls++;
  }

  void stalk(P head, Color ink) {
    final flower = s.clockFlower, foot = flower.foot;
    final a = (foot.$1 - 14 * flower.side, mix(_soil, head.$2, .42));
    final b = (mix(foot.$1, head.$1, .5), mix(_soil, head.$2, .8));
    drawPath(
        _path(ribbon([
          for (var i = 0; i <= 28; i++)
            _lerp(_lerp(_lerp(foot, a, i / 28), _lerp(a, b, i / 28), i / 28),
                _lerp(_lerp(a, b, i / 28), _lerp(b, head, i / 28), i / 28), i / 28)
        ], 11, 8)),
        ink);
  }

  // The other numbers a clock has. Each comes when the petals there are open.
  void clockNumbers(P head, double turn, double beat, Color ink) {
    final flower = s.clockFlower, main = flower.main.hour;
    for (final hour in const [0, 3, 6, 9]) {
      if (hour == main) continue;
      final k = step((beat - 1.8 - 1.9 * ((hour - main) % 12) / 12) * _beat, 2, .66);
      if (k <= .02) continue;
      final petal = flower.layers.firstWhere((p) => p.hour == hour);
      final v = '${hour == 0 ? 12 : hour}', far = petal.length * flower.open(petal, beat);
      final p = _polar(head, petal.turn + turn - math.pi / 2, math.max(_flowerEye, far) + 19);
      text(v, p.$1 - inkMiddle(v, 27) * k, p.$2 + 7.4 * k, ink,
          face: _Face.bold, size: 27, align: .5, scale: k);
    }
  }

  /// How far the visible part of a number is off the middle of its box.
  double inkMiddle(String v, double size) =>
      (type.bearing(v, size) - type.bearing(v, size, right: true)) / 2;

  void hourCaption(_Cut c) {
    double at(double beat) => c.start + _bt(beat);
    final copy = s.reel.copy(c.scene, amounts), end = c.end - .27;
    line(copy.first, 706, at(1), end, _paper);
    final digits = _hourNumber(s.reel.hour);
    // Noon and midnight have a word of their own.
    if (s.reel.hour % 12 == 0) {
      line(copy.second, 756, at(3.8), end, _paper);
    } else {
      withCount('around', digits, copy.second.substring('around $digits '.length), 756, at(3.8),
          end, _paper);
    }
    note(copy.note, 35, 802, at(4.6), end, _paper, max: 472, duration: .48);
  }

  /// On the page of the name. The leaves for it come out of the petals of
  /// their hours. Then the flower closes and goes back into the ground.
  void flowerOver(double beat) {
    final up = 1 - s01((beat - 4.35) / .72);
    if (up <= 0) return;
    // The new page gives it a nudge as it passes.
    final nudge = 2.8 * deg * ring((beat - .3) * _beat, 1, 1.1, .16);
    bloom(_offset(s.clockFlower.head(1000, up).$2, nudge * 90, 0), nudge, up,
        (p) => 1 - s01((beat - 2.7 - .38 * p.at) / .55), _blueInk, _Page.blue.dim);
  }
}
