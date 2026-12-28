part of 'film.dart';

class _Bunch extends _Order {
  _Bunch(this.person, this.index, int n, double unit) {
    final j = index;
    knot = n == 3
        ? const <P>[(267, 301), (140, 540), (395, 538)][j]
        : n == 4
            ? const <P>[(152, 304), (384, 296), (147, 529), (383, 515)][j]
            : const <P>[(153, 304), (378, 295), (120, 512), (266, 528), (417, 505)][j];
    label = j < 2 && n != 3
        ? _offset(knot, j == 0 ? 67 : 56, 35)
        : j == 0
            ? _offset(knot, 72, 36)
            : _offset(knot, 0, 83);
    final room = n == 3 || n == 4 && j > 1;
    final r = Rng(j == 0 ? 408 : 400 + j);
    final heads = designs[j];
    final days = person.paid.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final count = math.min(days.length, heads.length);
    final scale = (j == 0
            ? 1.0
            : j == 1
                ? 1.07
                : 1.13) *
        (room && j >= 2 ? 1.26 : 1.0);
    final tilt = const [-9, 13, -15, 4, 21][j] * deg;
    P at(double x, double y) => _rotate(_offset(knot, x, y), knot, tilt, scale);
    final stems = <(int, _Arc)>[];
    for (var k = 0; k < count; k++) {
      final u = 2 * k / (count - 1) - 1;
      final (x, y) = heads[((k / (count - 1)) * (heads.length - 1)).round()];
      final pts = [
        at(u * 4, 0),
        at(x * .28 + u * 4, y * .37),
        at(x * .63 + u * 2, y * .78),
        at(x, y)
      ];
      stems.add((k, _Arc(pts)));
      lines.add(
          smooth([at(-15 * u + 6 * r() - 3, 25 + 9 * r()), at(-u * 5, 10), ...pts], closed: false));
    }
    tie = smooth([at(-11, -1), at(-2, .7), at(7, .2), at(10, -.9)], closed: false);
    final order = [...stems]
      ..sort((a, b) => (a.$1 * 2 - count + 1).abs().compareTo((b.$1 * 2 - count + 1).abs()));
    final density = math.min(1.0, math.sqrt((j < 2 ? 49 : 28) / days.length));
    final floor = days.length <= 5
        ? 29.0
        : days.length < 25
            ? 21.0
            : 17.5;
    final maxLen = j == 0
        ? 45.0
        : j == 1
            ? 36.0
            : 30.0;
    double length(int i) =>
        clamp(24.6 * _pow(days[i].value * unit / 1250, .30), floor, maxLen) * density;
    // Sample the occupied cuts once. A later candidate tests these
    // same two parts of every leaf and the same stations on each stem.
    final occupied = <(_Blade, P, P)>[];
    final stations = [
      for (final (_, arc) in stems) [for (var u = .2; u <= 1; u += .13) arc.at(u)]
    ];
    void place(int i, P p, double angle, double len, double bend) {
      final tip = _polar(p, angle + bend, len);
      final inside = math.min(
          1.0,
          math.min((tip.$1 < p.$1 ? p.$1 - 19 : 521 - p.$1) / math.max(.01, (tip.$1 - p.$1).abs()),
              (p.$2 - 93) / math.max(.01, p.$2 - tip.$2)));
      final l = math.max(3.0, len * inside);
      blades.add(_Blade(days[i].key, p, angle + math.pi / 2, l, l * .407 + .87, bend, _paper,
          group: index));
      occupied.add((blades.last, blades.last.point(.56), blades.last.point(.62)));
    }

    for (final (i, (_, arc)) in order.indexed) {
      final bend = .32 * r() - .16;
      place(i, arc.at(1), arc.angle(1) - bend * .52, length(i), bend);
    }
    final sides = [for (var i = count; i < days.length; i++) i];
    for (var i = sides.length - 1; i > 0; i--) {
      final k = (r() * (i + 1)).floor(), q = sides[i];
      sides[i] = sides[k];
      sides[k] = q;
    }
    final space = stems.fold<double>(0, (v, m) => v + m.$2.length);
    var from = 0, part = 0.0;
    for (final (j, arc) in stems) {
      part += arc.length / space;
      final end = (part * sides.length).round(), total = end - from;
      for (var k = total - 1; k >= 0; k--) {
        final i = sides[from + k], prefer = (k + j).isEven ? 1 : -1;
        final ideal = .16 + .78 * (k + .5) / total;
        var best = -1e9, winner = (knot, 0.0, 0.0, 0.0);
        final aim = 46 + 14 * r(), curl = .155 + r() * .09;
        final l = length(i) * clamp(arc.length * 2.4 / (total * length(i)), .56, 1);
        for (final off in [0.0, -.32, .32, -.62, .62]) {
          final t = clamp(ideal + off * .76 / total, .17, .95), p = arc.at(t);
          final direction = arc.angle(t);
          for (final sign in [prefer, -prefer]) {
            for (final shift in [0, -18, 21]) {
              final penalty = off.abs() * 4 + (sign != prefer ? 2 : 0) + shift.abs() * .065;
              if (12 - penalty < best - 1e-8) continue;
              final a = direction + sign * (aim + shift) * deg;
              final bend = -sign * curl;
              final q = _polar(p, a + bend * .55, l * .58);
              final tip = _polar(p, a + bend, l);
              var gap = math.min(7.0, math.min(tip.$1 - 19, math.min(521 - tip.$1, tip.$2 - 92)));
              for (final (b, mid, end) in occupied) {
                if ((q.$1 - b.p.$1).abs() > b.length + l) continue;
                gap = math.min(gap, _dist(q, mid) - (b.width + l * .41) * .47);
                gap = math.min(gap, _dist(tip, end) - b.width * .48);
              }
              if (gap * 4 - penalty < best - 1e-8) continue;
              for (final (s, row) in stations.indexed) {
                if (s == j) continue;
                for (final station in row) {
                  gap = math.min(gap, _dist(station, q) - l * .21);
                  gap = math.min(gap, _dist(station, tip) - 1);
                }
              }
              final merit = math.min(3.0, gap) * 4 -
                  off.abs() * 4 -
                  (sign != prefer ? 2 : 0) -
                  shift.abs() * .065;
              if (merit > best) {
                winner = (p, a, l, bend);
                best = merit;
              }
            }
          }
        }
        place(i, winner.$1, winner.$2, winner.$3, winner.$4);
      }
      from = end;
    }
  }
  final WrappedPerson person;
  final int index;
  final lines = Shape();
  late final Shape tie;
  late final P knot, label;
  static const designs = <List<P>>[
    [(-90, -84), (-56, -135), (-10, -167), (42, -141), (84, -104)],
    [(-68, -86), (-26, -129), (16, -94), (70, -88)],
    [(-53, -65), (0, -101), (51, -79)],
    [(-50, -70), (0, -96), (50, -51)],
    [(-40, -56), (4, -89), (48, -56)]
  ];
}

extension _Bouquets on _Frame {
  // Follow the pen backwards through the whole word, one stroke at a
  // time. Its first curl draws the thread that ties the new stems.
  void unwindName(double beat, P knot) {
    if (beat >= 1.16) return;
    final writing = s.writing!, vine = writing.vine;
    final pull = bez(.36, 0, .48, 1)(beat / .9);
    final length = vine.total * (1 - pull);
    final width = mix(vine.penWidth, 2.04, s01((beat - .34) / .72));
    for (final (i, stroke) in vine.strokes.indexed) {
      final end = length - vine.from[i];
      if (end <= 0) break;
      final path = art.path(stroke.shape);
      drawPath(_trim(path, 0, end / stroke.length), _paper, width);
    }
    if (beat < .24) return;
    final join = art.cache.putIfAbsent(writing, () {
      final a = vine.strokes.first.at(0);
      return Path()
        ..moveTo(a.$1, a.$2)
        ..cubicTo(a.$1 - 32, a.$2 - 34, knot.$1 + 29, knot.$2 + 82, knot.$1, knot.$2);
    });
    final start = s01((beat - .9) / .26), end = s01((beat - .24) / .39);
    drawPath(_trim(join, start, end), _paper, width);
  }

  void people(_Cut c, double beat) {
    final name = c.before?.scene == WrappedScene.person;
    if (name) {
      canvas.drawColor(_blueInk, BlendMode.src);
      unwindName(beat, s.bunches.first.knot);
    } else {
      if (beat < 1) behind(c, beat);
      growPage(c, beat, _blueInk);
    }
    for (final bundle in s.bunches) {
      final i = bundle.index, first = i == 0;
      final land = first ? 1.5 : 2.0 + i;
      final v = (beat - land) * _beat;
      final growth = first
          ? (name ? s01((beat - .63) / .68) : s01((beat - .33) / .94))
          : _ease((beat - land + .72) / .72);
      if (growth == 0 && !first) continue;
      final kickUp = kick(v, 1, .27, .14, .66);
      final scale = growth * (1 + kickUp * (first ? .027 : .065));
      final angle = (1 - growth) * (i.isEven ? -.29 : .29) + kickUp * (i.isEven ? .044 : -.048);
      final knot = bundle.knot,
          p = _offset(
              knot, 0, -kickUp * (first ? 14 : 8) + (first && name ? 0 : (1 - growth) * 29));
      P at(P q) => _offset(_rotate(q, knot, angle, scale), 0, p.$2 - knot.$2);
      if (scale > 0) {
        add(batch(0, _paper, first ? 2.04 : 1.87), art.path(bundle.lines), p, angle, scale, scale,
            knot);
      }
      for (final b in bundle.blades) {
        final end = at(b.p);
        if (first && beat < 1.47) {
          final a = name ? s.handLeaves.byDay[b.day]?.first : null;
          final u = (beat - (b.day % 13) * .014) / 1.23;
          fly(a, b, u, _paper,
              origin: a?.p ?? knot, target: end, endAngle: b.angle + angle, size: scale, lift: 43);
        } else {
          final flick = kick(v - (b.day % 9) * .006, .20, .35, .09, .56);
          blade(b, at: end, scale: scale, turn: b.angle + angle + flick * (b.day.isEven ? -1 : 1));
        }
      }
      final close = first ? s01((beat - .92) / .57) : growth;
      if (close > 0) {
        final w = scale * (first ? 1 + .68 * (1 - close) - .16 * kickUp : 1);
        for (final border in [true, false]) {
          final path = _trim(art.path(bundle.tie), 0, close);
          add(batch(border ? 6 : 7, border ? _blueInk : _paper, border ? 6.4 : 2.5), path, p, angle,
              w, scale, knot);
        }
      }
      if (beat >= land) {
        final size = first ? 33.0 : 29.0;
        final beside = bundle.label.$1 != knot.$1;
        final left = knot.$1 + 25;
        final max = beside ? math.min(122.0, 518 - left) : 134.0;
        final label = labelWidth(bundle.person.name, max, size, first);
        final span = math.min(max, width(label, first ? _Face.bold : _Face.hand, size));
        final x = beside ? math.max(bundle.label.$1, left + span / 2) : bundle.label.$1;
        note(label, x, bundle.label.$2, c.start + _bt(land + .21), c.end - .26, _paper,
            bold: first, size: size, align: .5, max: max);
      }
    }
    flush();
    signedHeader(_paper, (name ? 1 : s01((beat - .75) / .48)) * (1 - s01((beat - 11.48) / .48)));
    final copy = s.reel.copy(c.scene, amounts);
    final end = c.end - .28;
    final last = s.bunches.length + 1.0;
    line(copy.first, 706, c.start + _bt(last - .13), end, _paper);
    line(copy.second, 756, c.start + _bt(last + .31), end, _paper);
    note(copy.note, 35, 802, c.start + _bt(last + .88), end, _paper, max: 468);
  }
}
