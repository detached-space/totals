part of 'film.dart';

const _head = (265.0, 274.0);
const _golden = 141.0;
const _restingTurn = 16 * deg;

// Rotate the Béziers, then find their low point. The rocking petal
// stays in contact with the ground at every angle.
(double, double, double, double) _extent(Shape shape, double angle, [double width = 1]) {
  final turned = Shape();
  for (final c in shape.curves) {
    final row = <double>[];
    for (var i = 0; i < c.length; i += 2) {
      final p = _rotate((c[i] * width, c[i + 1]), (0, 0), angle);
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
  late final falls = [for (var j = 0; j < 4; j++) _Fall(this, j)];
  static const poses = <P>[(83, 242), (198, 80), (340, 117), (457, 292)];
  static const labels = <P>[(85, 507), (195, 511), (341, 505), (452, 512)];

  /// The lighter flower rises a little and sways when a petal has left it.
  double bounce(double beat) {
    var dy = 0.0;
    for (var j = 0; j < 4; j++) {
      dy -= kick((beat - _Fall.release(j)) * _beat, 8.5 + j, .42, .19, 1.15);
    }
    return dy;
  }

  P head(double beat) {
    final dy = bounce(beat);
    return _offset(_head, dy * .23, dy);
  }
}

/// A petal on its way down, as light as one is. It lets go, glides outward, all but stands
/// on the air where it turns, swings back, and touches the ground with one end first.
class _Fall {
  _Fall(_PayFlower pay, this.j)
      : petal = pay.petals[5 - j].$1,
        out = j < 2 ? -1 : 1,
        seconds = _flight[j] * _beat,
        half = -math.sin(_swings[j] * math.pi) {
    final (x, d) = _PayFlower.poses[j];
    final lying = _extent(petal, d * deg);
    rest = d * deg;
    level = _level[j] * deg;
    lean = (rest - level) * out + _over;
    // The petal turns about its own middle, not about the flower.
    middle = (.2 * _golden - petal.tightBounds().$2) / 2;
    landing = x - (lying.$1 + lying.$3) / 2 + middle * math.sin(rest);
    final beat = release(j);
    start = pay.petals[5 - j].$2 * deg + _restingTurn + pay.bounce(beat) * .0032;
    // The broad end goes down first, whichever way it has to turn.
    around = _turn(start, level, 1) - start;
    from = _polar(pay.head(beat), start - math.pi / 2, middle);
    // The air carries it: it drops after every turn and skims along before the next.
    var y = 0.0;
    for (var i = 0; i < _steps; i++) {
      final u = (i + .5) / _steps;
      way[i] = y;
      y += (1 - math.exp(-u * seconds / .13)) * (1 + .6 * math.cos(2 * _swing(u) - math.pi / 3));
    }
    way[_steps] = y;
    speed = out * _back[j] * _swings[j] * math.pi / seconds * math.cos(_swing(1));
  }

  // Beats in the air, and the half swings it makes there: out, back, and a little out again.
  static const _flight = [1.75, 2.3, 2.45, 2.55], _swings = [1.7, 1.86, 1.7, 1.74];
  // It floats lying flat, the broad end to the left or to the right.
  static const _level = [270.0, 90.0, 90.0, 270.0];
  // How far it tilts and swings out, how far it swings back, and what it still tips over
  // once it is down.
  static const _tilt = [27.0, 30.0, 30.0, 26.0], _reach = [24.0, 40.0, 40.0, 26.0];
  static const _back = [26.0, 40.0, 40.0, 30.0], _over = 7 * deg;
  // The part of the way on which it turns. First it slips out from between its neighbours.
  static const _waits = [.12, .05, .05, .08], _settled = [.50, .62, .55, .72];
  static const _steps = 90, _skid = .085;

  /// The beat on which a petal lets go. They land on the third to the sixth.
  static double release(int j) => 3 + j - _flight[j];

  final int j, out;
  final Shape petal;
  final double seconds, half;
  final way = Float64List(_steps + 1);
  late final double rest, level, lean, middle, landing, start, around, speed;
  late final P from;

  double _swing(double u) => _swings[j] * math.pi * u;

  /// The part of the way down it has come.
  double _down(double u) {
    final n = u * _steps, i = math.min(_steps - 1, n.floor());
    return (way[i] + (way[i + 1] - way[i]) * (n - i)) / way[_steps];
  }

  double _ground(double angle, double width) => 603.6 - _extent(petal, angle, width).$4;

  /// Where the flower's middle would be for this petal, its turn, and how wide it looks.
  (P, double, double) at(double beat) {
    final t = (beat - release(j)) * _beat;
    final touch = level + out * lean, narrow = .30 * half * half;
    if (t >= seconds) {
      // One end is down. The other follows, slides a little and rocks.
      final u = t - seconds;
      final rock = u > .9 ? 0 : math.exp(-u / .15) * math.cos(u * 2 * math.pi / .47);
      final angle = rest + out * _over * rock, width = 1 - narrow * math.exp(-u / .1);
      final x = landing +
          out * _over * rock * 20 -
          speed * _skid * math.exp(-u / _skid) -
          middle * math.sin(angle);
      return ((x, _ground(angle, width)), angle, width);
    }
    final u = t / seconds, side = math.sin(_swing(u)), begun = s01(u / .34);
    final back = s01((_swings[j] * u - .6) / .8);
    final tilt = mix(_tilt[j] * deg, lean / half, back) * begun;
    final turned = _smooth((u - _waits[j]) / (_settled[j] - _waits[j]));
    final angle = start + around * turned - out * tilt * side;
    final width = 1 - mix(.42, .30, back) * begun * side * side;
    final under = landing + out * (_over * 20 + _back[j] * half) - speed * _skid;
    final x = mix(from.$1, under, bez(.18, 0, .5, 1)(u / .85)) +
        out * mix(_reach[j], _back[j], back) * begun * side;
    final y = mix(from.$2, _ground(touch, 1 - narrow) - middle * math.cos(touch), _down(u));
    return (
      (x - middle * math.sin(angle), math.min(_ground(angle, width), y + middle * math.cos(angle))),
      angle,
      width
    );
  }

  static double _smooth(double u) {
    u = clamp(u);
    return u * u * u * (u * (6 * u - 15) + 10);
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
    final head = pay.head(beat);
    for (final (i, (shape, d)) in pay.petals.indexed) {
      final j = 5 - i;
      final loose = j >= 0 && j < 4 && beat >= _Fall.release(j);
      var p = center, a = turn + d * deg, width = 1.0;
      if (loose) {
        final (at, angle, seen) = pay.falls[j].at(beat);
        // The first lets go while the camera is still coming to rest.
        p = _offset(center, (at.$1 - head.$1) * scale, (at.$2 - head.$2) * scale);
        a = angle;
        width = seen;
        if (returning) {
          final close = 1 - s01((k - .24) / .76);
          p = _lerp(p, center, close);
          a = _turn(a, turn + d * deg, close);
        }
      }
      final path = art.path(shape);
      put(3, path, _sun, p, a, scale * width, scale);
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
