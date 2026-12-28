part of 'film.dart';

const _head = (265.0, 274.0);
const _golden = 141.0;
const _restingTurn = 16 * deg;

// Rotate the Béziers, then find their low point. The rocking petal
// stays in contact with the ground at every angle.
(double, double, double, double) _extent(Shape shape, double angle) {
  final turned = Shape();
  for (final c in shape.curves) {
    final row = <double>[];
    for (var i = 0; i < c.length; i += 2) {
      final p = _rotate((c[i], c[i + 1]), (0, 0), angle);
      row.addAll([p.$1, p.$2]);
    }
    turned.curves.add(row);
  }
  return turned.tightBounds();
}

class _PayFlower {
  _PayFlower(this.flower) {
    petals = adey(_golden, flower.day.i);
    final r = Rng(flower.k + 3);
    for (final (x, y) in const <P>[
      (0, 0),
      (2.1, -.6),
      (-1.7, -1.3),
      (.3, 2.1),
      (-1.5, 1.4),
      (1.3, -2.3)
    ]) {
      eye.add((
        dot(.80, flower.k * 7 + jsRound(x * 10).toInt()),
        ((x + (r() - .5) * .5) * _golden / 12.9, (y + (r() - .5) * .5) * _golden / 12.9)
      ));
    }
  }
  final _Flower flower;
  late final List<(Shape, double)> petals;
  final eye = <(Shape, P)>[];
  late final stem = ribbon(
      finer([(267, 604), (262, 531), (273, 462), (291, 394), (285, 330), (262, 294)], 5), 6, 4.25);
  static const poses = <P>[(83, 242), (198, 80), (340, 117), (457, 292)];
  static const labels = <P>[(85, 507), (195, 511), (341, 505), (452, 512)];
  double bounce(double beat) {
    var dy = 0.0;
    for (var j = 0; j < 4; j++) {
      final u = (beat - 2.1 - j) * _beat;
      dy += -kick(u, 15 + 1.5 * j, .44, .135, .74) + kick(u + .105, 3, .26, .073, .20);
    }
    return dy;
  }

  P head(double beat) {
    final dy = bounce(beat);
    return _offset(_head, dy * .23, dy);
  }

  (P, double) fall(int j, double beat) {
    final start = 2.1 + j, u = beat - start;
    final (petal, deg0) = petals[5 - j];
    final q = deg0 * deg + _restingTurn;
    final (x, d) = poses[j];
    final turn = d * deg;
    final side = j.isEven ? -1 : 1;
    final v = clamp((u - .115) / .785);
    final rock = kick((beat - 3 - j) * _beat, .16 * side, .25, .09, .44);
    final angle = _turn(q, turn, s01(v)) +
        side * (.32 * s01(u / .12) * (1 - v) + .54 * math.sin(3 * math.pi * v) * (1 - v)) +
        rock;
    final foot = _polar(head(start), q - math.pi / 2, .2 * _golden);
    final pivot = _polar(foot, angle + math.pi / 2, .2 * _golden);
    final (left, _, right, bottom) = _extent(petal, angle);
    final rest = (x - (left + right) / 2 - rock * 28, 603.6 - bottom);
    final k = s01(v), swing = math.sin(2.6 * math.pi * v) * math.sin(math.pi * v);
    final px = mix(pivot.$1, rest.$1, k) + side * 41 * swing;
    final py = mix(pivot.$2, rest.$2, v * v * (2.32 - 1.32 * v)) + 7 * swing;
    return ((clamp(px, 14 - left, 526 - right), math.min(rest.$2, py)), angle);
  }
}

extension _Pay on _Frame {
  void pay(_Cut c, double beat) {
    final k = bez(.6, 0, .18, 1)(beat / 1.57);
    final held = s.reel.sourceTime(c.before!, c.start - .001);
    payZoom(held, k, beat);
    final end = c.end - .26;
    for (final (j, (x, y)) in _PayFlower.labels.indexed) {
      final when = c.start + _bt(3.13 + j);
      note('day ${s.year.payGone[j]}', x, y, when, end, _paper, align: .5, max: 97, duration: .25);
    }
    signedHeader(_paper, s01((beat - .89) / .46));
    final copy = s.reel.copy(c.scene, amounts);
    line(copy.first, 706, c.start + _bt(1.5), end, _paper);
    line(copy.second, 756, c.start + _bt(5.89), end, _paper);
    note(copy.note, 35, 802, c.start + _bt(6.41), end, _paper);
  }

  void payZoom(double time, double k, double beat, {bool returning = false}) {
    canvas.drawColor(_green, BlendMode.src);
    calls++;
    final pay = s.payFlower;
    var center = pay.head(beat), size = _golden, turn = _restingTurn;
    if (k < 1) {
      final f = pay.flower;
      final frame = _Frame(art, canvas, time, amounts, false, bounds)..illustrationOnly = true;
      final small = s.camera.see(f.point(time), time);
      final r = frame.bloomSizes().last * f.radius * frame.view.$1;
      size = mix(r, size, k);
      center = _lerp(small, center, k);
      turn = mix((f.turn(time) + frame.view.$4) * deg, turn, k);
      if (k < .74) {
        canvas.save();
        canvas.translate(center.$1, center.$2);
        canvas.scale(size / r);
        canvas.translate(-small.$1, -small.$2);
        if (returning) {
          frame.draw();
          calls += frame.calls;
          shapes += frame.shapes;
        } else {
          hold(
              (pay, time, bounds),
              (canvas) => _Frame(art, canvas, time, amounts, false, bounds)
                ..illustrationOnly = true
                ..draw());
        }
        canvas.restore();
        if (k > 0) canvas.drawColor(_fade(_green, s01(k / .74)), BlendMode.srcOver);
      }
    }
    final scale = size / _golden;
    turn += pay.bounce(beat) * .0032;
    if (k > 0) {
      canvas.save();
      canvas.translate(center.$1, center.$2);
      canvas.scale(scale);
      canvas.translate(-_head.$1, -_head.$2);
      final dy = pay.bounce(beat);
      canvas.translate(0, 604);
      canvas.skew(-dy * .23 / 330, 0);
      canvas.scale(1, 1 - dy / 330);
      canvas.translate(0, -604 - dy);
      drawPath(art.path(pay.stem), _fade(_Page.green.dim, s01(k)));
      canvas.restore();
    }
    final ground = returning ? k : s01((beat - .93) / .68);
    groundLine(ground, _paper);
    for (final (i, (shape, d)) in pay.petals.indexed) {
      final j = 5 - i;
      final loose = j >= 0 && j < 4 && beat >= 2.1 + j;
      var p = center, a = turn + d * deg;
      if (loose) {
        final (rest, angle) = pay.fall(j, beat);
        p = _offset(center, (rest.$1 - _head.$1) * scale, (rest.$2 - _head.$2) * scale);
        if (!returning) p = rest;
        a = angle;
        if (returning) {
          final close = 1 - s01((k - .24) / .76);
          p = _lerp(p, center, close);
          a = _turn(a, turn + d * deg, close);
        }
      }
      final path = art.path(shape);
      put(3, path, _sun, p, a, scale);
      if (k < .38) put(4, path, _green, p, a, scale, scale, 1.24 * (1 - k / .38));
      if (probe != null) {
        final mid = _polar(p, a - math.pi / 2, .61 * size);
        probe!.mark('petal', i, mid, a, size * .8, size * .47, _sun);
      }
    }
    for (final (shape, p) in pay.eye) {
      final q = _rotate(p, (0, 0), turn, scale);
      put(5, art.path(shape), _ink, _offset(center, q.$1, q.$2), turn, scale * _golden / 12.9);
    }
    flush();
  }

  void returnToVine(double beat) {
    final k = 1 - bez(.52, 0, .21, 1)(beat / 1.09);
    payZoom(t, k, 8, returning: true);
    signedHeader(_paper, 1 - s01(beat / .21) + s01((beat - .91) / .18));
    if (beat > .54) incomeCaption();
  }
}
