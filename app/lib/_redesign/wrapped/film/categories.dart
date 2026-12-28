part of 'film.dart';

class _Branch {
  _Branch(this.category, this.start, this.label, this.beat, this.dark, this.side, this.axis);
  final WrappedCategory category;
  final P start, label;
  final double beat, side;
  final bool dark;
  final Stroke axis;
  double bend(double b) => side * deg * (dark ? 4 : 2) * kick((b - beat) * _beat, 1, .38, .09, .62);
}

class _Tree extends _Order {
  _Tree(this.s) {
    final list = s.reel.branches;
    for (final (j, c) in list.indexed) {
      final rank = j * 6 / math.max(1, list.length - 1);
      final i = math.min(5, rank.floor()), f = rank - i;
      final start = _lerp(stalk[i + 1], stalk[i + 2], f);
      final side = j.isEven ? -1.0 : 1.0;
      final r = Rng(208 + j);
      final dark = s.reel.leaders.contains(c);
      final beat = 4.0 - j * .5;
      final total = math.max(.01, c.total);
      final entries = c.paid.entries.toList();
      if (entries.isEmpty) continue;
      final maxCost = math.max(.01, list.first.total);
      final base = 1800 * s.year.leaves / list.fold<double>(0, (v, c) => v + c.total);
      final lengths = [for (final e in entries) clamp(.743 * leafLength(e.value * base), 5, 42)];
      final top = entries.length - 1;
      final space = side < 0 ? start.$1 - 17 : 523 - start.$1;
      final high = start.$2 - 93;
      final natural =
          math.max(entries.length > 150 ? 128.0 : 80.0, 254 * math.sqrt(total / maxCost));
      final tilt = math.min(tilts[j] * deg, math.asin(clamp((high - 9) / natural)));
      final reach = math.min(natural, (space - lengths[top] * .9) / math.cos(tilt));
      final a = side > 0 ? -tilt : math.pi + tilt;
      final points = <P>[];
      for (var k = 0; k < 12; k++) {
        final t = k / 11;
        final bow = reach * bows[j] * math.sin(math.pi * t) * (1 + .31 * math.cos(math.pi * t));
        points.add(_polar(_polar(start, a, t * reach), a + side * math.pi / 2, bow));
      }
      final line = finer(points, 16), distances = [0.0];
      for (var i = 1; i < line.length; i++) {
        distances.add(distances.last + _dist(line[i - 1], line[i]));
      }
      final arc = Stroke(smooth(points, closed: false), line, distances);
      final label = list.length == 7
          ? anchors[j]
          : (side < 0 ? 37.0 : 381.0, math.max(117.0, points.last.$2 - 31));
      limbs.add(_Branch(c, start, label, beat, dark, side, arc));
      void grow(int i, double u, double turn, double bend, double density,
          {double depth = 0, double fork = 0, bool tip = false}) {
        final p = arc.at(u * arc.length),
            p0 = arc.at((u - .005) * arc.length),
            p1 = arc.at((u + .005) * arc.length);
        final dir = math.atan2(p1.$2 - p0.$2, p1.$1 - p0.$1) + turn;
        final length = math.max(1.35, lengths[i] * density),
            width = (lengths[i] * .34 + .62) * density;
        final position = depth == 0 ? p : _polar(p, dir, depth);
        if (tip) {
          twigs.putIfAbsent(j, Shape.new).add(smooth([p, position], closed: false));
        }
        final b = entries[i];
        blades.add(_Blade(
            b.key, position, dir + fork + math.pi / 2, length, width, bend, dark ? _green : _pale,
            group: j,
            land: math.max(1.58 + .16 * u, beat - (1 - u) * math.min(.49, (beat - .65) * .4)),
            seed: 6100 + j * 100 + i,
            value: b.value));
      }

      for (final sd in [1, -1]) {
        final ids = [for (var i = sd == 1 ? 0 : 1; i < top; i += 2) i];
        if (ids.isEmpty) continue;
        double weight(int i) => lengths[i] * .34 + 1.21;
        final load = ids.fold<double>(0, (sum, i) => sum + weight(i));
        var pos = (sd < 0 ? .12 : .065) * arc.length;
        final room = (arc.length - pos - .3 * lengths[top]) / load;
        // When nearly every day is on the same branch, put short sprays
        // along it instead of reducing the entire row to a hairline.
        if (ids.length * 3.8 > arc.length) {
          final per = clamp(ids.length * 13 / arc.length, 7, 19).round();
          final count = (ids.length / per).ceil(), sign = side * sd;
          final spacing = arc.length * .86 / count;
          for (var column = 0; column < count; column++) {
            final from = (column * ids.length / count).round();
            final to = ((column + 1) * ids.length / count).round();
            final u = .085 + .84 * (column + (sd == 1 ? .34 : .65)) / count;
            final shape = math.sin(u * math.pi);
            final radius = (10 + 1.22 * (to - from)) * (.58 + .52 * shape) * (.87 + .20 * r());
            final tilt = sign * (44 + 31 * shape + 7 * r()) * deg;
            for (var k = from; k < to; k++) {
              final i = ids[k], tip = k == to - 1, v = (k - from + 1) / (to - from);
              final turn = tip ? 0.0 : (k.isEven ? 1 : -1) * (55 - 14 * v) * deg;
              final len = math.min(spacing * .51, 3 + .18 * lengths[i]) * (.88 + .24 * r());
              grow(i, u, tilt, turn > 0 ? -.16 : .16, len / lengths[i],
                  depth: radius * v, fork: turn, tip: tip);
            }
          }
          continue;
        }
        for (final i in ids) {
          final w = room * weight(i), u = (pos + w * .5) / arc.length;
          pos += w;
          final tilt = (room < 1.33
                  ? 86
                  : room < 1.7
                      ? 72
                      : 51) -
              (sd < 0 ? math.max(0, 1 - u * 3.1) * 29 : 0);
          final sign = side * sd;
          grow(i, u, sign * (tilt + r() * 4.4 - 2.2 - 6 * u) * deg, -sign * (.145 + .055 * r()),
              clamp(room * 1.44, .18, 1));
        }
      }
      grow(top, 1, -side * .02, -side * .18, 1);
    }
  }
  final _Story s;
  final limbs = <_Branch>[];
  final twigs = <int, Shape>{};
  static const stalk = <P>[
    (272, 604),
    (281, 552),
    (268, 468),
    (258, 399),
    (266, 328),
    (282, 267),
    (283, 203),
    (265, 143)
  ];
  static const anchors = <P>[
    (35, 417),
    (440, 325),
    (33, 286),
    (396, 246),
    (60, 175),
    (435, 141),
    (87, 119)
  ];
  static const tilts = [22, 29, 27, 19, 27, 25, 23],
      bows = [-.135, -.138, -.113, -.122, .028, -.12, -.085];
  late final trunk = ribbon(finer(stalk, 6), 3.68, 1.3);
  @override
  late final P origin =
      blades.where((b) => limbs[b.group].dark).reduce((a, b) => a.length > b.length ? a : b).tip;
  List<_Label> tags(_Type type) {
    final set = _Labels(type, this);
    for (final b in limbs) {
      for (var i = 0; i <= b.axis.length; i += 4) {
        set.dot(b.axis.at(i.toDouble()), 3);
      }
    }
    for (final p in finer(stalk, 12)) {
      set.dot(p, 4);
    }
    for (final b in limbs) {
      set.place(b.category.name, b.label, b.dark ? _green : _ink,
          math.max(3.95, b.beat + .26) + (limbs.length - limbs.indexOf(b)) * .13,
          size: b.dark ? 32 : 29, bold: b.dark);
    }
    return set.labels;
  }
}

extension _Branches on _Frame {
  void categories(_Cut c, double beat) {
    final tree = s.tree;
    final flight = s.flights[c]!;
    canvas.drawColor(_paper, BlendMode.src);
    final back = s01(beat / .95), fold = _ease((beat - .95) / 1.79);
    if (beat < .95) {
      release(s.closeBefore(c), back);
    } else {
      if (fold < 1) {
        for (final m in s.field.stems) {
          final start = m.at(0);
          final points = [for (var j = 0; j <= 7; j++) _lerp(m.at(j / 7), _Tree.stalk[j], fold)];
          drawPath(_path(smooth(points, closed: false)), _fade(_pale, 1 - .9 * fold), 1.5);
          for (final d in s.days) {
            if (d.month == m.month && d.quiet) {
              waitDot(d.i, _lerp(d.stem, start, fold), 2.04 * (1 - fold), _pale);
            }
          }
        }
        for (final a in flight.leaving) {
          blade(a, scale: 1 - fold, group: -1);
        }
      }
      final gold = s01((beat - 4) / .45);
      drawPath(art.path(tree.trunk), _fade(_pale, s01((beat - .89) / .73)));
      for (final (i, limb) in tree.limbs.indexed) {
        final growth = _ease(
            (beat - limb.beat + math.min(.88, limb.beat - .61)) / math.min(.81, limb.beat - .64));
        if (growth <= 0) continue;
        final angle = limb.bend(beat);
        final p = limb.start;
        canvas.save();
        canvas.translate(p.$1, p.$2);
        canvas.rotate(angle);
        canvas.translate(-p.$1, -p.$2);
        drawPath(_trim(art.path(limb.axis.shape), 0, growth),
            limb.dark ? _blend(_pale, _green, gold) : _pale, limb.dark ? 1.8 : 1.55);
        final twigs = tree.twigs[i];
        if (twigs != null) {
          final ink = limb.dark ? _blend(_pale, _green, gold) : _pale;
          drawPath(art.path(twigs), _fade(ink, s01((growth - .4) * 2)), .68);
        }
        canvas.restore();
      }
      if (beat > 5.18) {
        resting(tree);
      } else {
        for (final b in tree.blades) {
          final limb = tree.limbs[b.group], a = flight.origins[b];
          final duration = math.min(1.14, math.max(.04, b.land - .95));
          final u = 1 + (beat - b.land) / duration;
          final color = limb.dark ? _blend(_pale, _green, gold) : _pale;
          if (u < 1) {
            final from = a?.p ?? s.days[b.day].stem;
            final d = s.days[b.day];
            final j = clamp(d.onStem * 7, 0, 6.999);
            final p = _lerp(_Tree.stalk[j.floor()], _Tree.stalk[j.floor() + 1], j % 1);
            final origin = _lerp(from, p, fold);
            fly(a, b, u, color, origin: origin, lift: 39);
          } else {
            final angle = limb.bend(beat), p = limb.start, v = (beat - b.land) * _beat;
            final q = _polar(p, math.atan2(b.p.$2 - p.$2, b.p.$1 - p.$1) + angle, _dist(p, b.p));
            blade(b,
                at: q,
                turn: b.angle + angle + kick(v, .28, .32, .07, .5) * limb.side,
                scale: press(v, .17),
                color: color);
          }
        }
      }
      flush();
    }
    final left = 1 - s01((beat - 11.45) / .52);
    signedHeader(_ink, left * s01((beat - 1.95) / .48));
    if (back > .95) {
      canvas.save();
      canvas.translate(0, 3.1);
      drawPath(_trim(art.ground, 0, s01((beat - .82) / .44)), _fade(_ink, left), 1.1);
      canvas.restore();
    }
    if (beat < 4) return;
    writeLabels(c, art.tags.putIfAbsent(tree, () => tree.tags(type)));
    final copy = s.reel.copy(c.scene, amounts);
    line(copy.first, 706, c.start + _bt(4.27), c.end - .27, _ink);
    line(copy.second, 756, c.start + _bt(4.7), c.end - .27, _ink);
    note(copy.note, 35, 802, c.start + _bt(5.32), c.end - .27, _ink, max: 460);
  }
}
