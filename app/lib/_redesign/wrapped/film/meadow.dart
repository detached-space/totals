part of 'film.dart';

// Neighbouring clovers that open on the same sixteenth move together. Only
// the waves still opening need individual spring and leaflet transforms.
class _CloverWave with _PathTransform {
  _CloverWave(this.heads);
  final List<_Clover> heads;
  late final x = (heads.first.point.$1 + heads.last.point.$1) / 2;
  final stalks = <int, Path>{}, leaves = <int, Path>{}, mine = <int, Path>{};
  final borders = Path(), veins = Path();
  int count = 0;

  void include(_Art art, _Clover h) {
    stalks.putIfAbsent(h.row, Path.new).addPath(_path(h.stalk), Offset.zero);
    for (final (i, leaf) in h.crown.indexed) {
      final body = art.path(leaf.body);
      final ink = (i == h.own ? mine : leaves).putIfAbsent(h.row, Path.new);
      add(borders, body, h.point, leaf.angle, 1.04, 1.04);
      add(ink, body, h.point, leaf.angle, 1, 1);
      add(veins, art.path(leaf.vein), h.point, leaf.angle, 1, 1);
      count++;
    }
  }
}

extension _CloverField on _Frame {
  void shared(_Cut c, double beat) {
    if (beat < 1) behind(c, beat);
    growPage(c, beat, _paper);
    final meadow = s.meadow;
    final end = c.end - .28;
    final daylight = s01((beat - 5.91) / .18);
    final (landed, last) = art.cloverWaves.isEmpty
        ? _individualClovers(meadow, beat, daylight)
        : _denseClovers(beat, daylight);
    groundLine(s01((beat - .41) / .57), _ink);
    signedHeader(_ink, s01((beat - .89) / .42) * (1 - s01((beat - 11.43) / .5)));
    if (landed == 0) return;
    final count = (landed * s.year.bills.length / meadow.heads.length).round();
    final friends = s.year.billFriends;
    final copy = s.reel.copy(c.scene, amounts);
    withCount(
        'You shared', '$count', count == 1 ? 'bill' : 'bills', 706, c.start + _bt(1.54), end, _ink,
        changed: c.start + _bt(last), accent: _green);
    if (friends == 1) {
      line(copy.second, 756, c.start + _bt(5.78), end, _ink);
    } else {
      withCount('with', '$friends', 'others.', 756, c.start + _bt(5.78), end, _ink,
          accent: _green);
    }
    final start = c.start + _bt(6.32);
    if (amounts) {
      note(copy.note, 35, 802, start, end, _ink, max: 465);
    } else {
      const label = 'your part:';
      note(label, 35, 802, start, end, _ink);
      hiddenAmount(46 + width(label, _Face.hand, 29), 802, start + .2, end, _green);
    }
  }

  (int, double) _individualClovers(_Meadow meadow, double beat, double daylight) {
    for (final h in meadow.heads.reversed) {
      if (beat <= h.start) continue;
      final growth = bez(.24, 0, .20, 1)((beat - h.start) / .6);
      final wind = math.sin(beat * 1.73 + h.point.$1 * .014) * s01((beat - 5.9) / 1.35);
      final dx = wind * (604 - h.point.$2) * .009;
      final color = _blend(_green, _pale, h.row * .26);
      if (growth * h.stem.length < 1.2) continue;
      shapes++;
      if (growth >= 1) {
        canvas.save();
        canvas.translate(0, 604);
        canvas.skew(dx / (h.point.$2 - 604), 0);
        canvas.translate(0, -604);
        drawPath(art.path(h.stalk), color);
        canvas.restore();
      } else {
        final n = math.max(3, (growth * 16).ceil());
        final pts = [for (var j = 0; j <= n; j++) h.stem.at(growth * j / n)];
        drawPath(_path(ribbon(pts, 1.85 - .28 * h.row, .99)), color);
      }
    }
    var count = 0;
    double last = 0;
    for (final h in meadow.heads.reversed) {
      if (beat <= h.open) continue;
      if (beat >= h.land) {
        count++;
        last = math.max(last, h.land);
      }
      final t = (beat - h.land) * _beat;
      final nod = kick(t, .28, .4, .09, .64) * (h.index.isEven ? 1 : -1);
      final wind = math.sin(beat * 1.73 + h.point.$1 * .014) * s01((beat - 5.9) / 1.35);
      final p = _offset(h.point, wind * (604 - h.point.$2) * .009, 0);
      // Once open, a clover turns in the breeze as a single head.
      if (beat >= 5.97 + .46 / _beat && probe == null) {
        canvas.save();
        canvas.translate(p.$1, p.$2);
        canvas.rotate(.036 * wind);
        canvas.drawPicture(art.crowns[h]!);
        canvas.restore();
        shapes += 3 * h.crown.length;
        calls++;
      } else {
        crown(h, beat, p, nod + .036 * wind, daylight);
      }
    }
    return (count, last);
  }

  (int, double) _denseClovers(double beat, double daylight) {
    final breeze = .009 * s01((beat - 5.9) / 1.35);
    final pulse = kick((beat - 5.97) * _beat, .15, .26, .096, .46);
    void sway(_CloverWave wave, double growth) {
      canvas.save();
      canvas.translate(0, 604);
      canvas.skew(-breeze * math.sin(beat * 1.73 + wave.x * .014), 0);
      canvas.scale(1, growth);
      canvas.translate(0, -604);
    }

    for (final wave in art.cloverWaves) {
      final elapsed = beat - wave.heads.first.start;
      if (elapsed <= 0) break;
      sway(wave, bez(.24, 0, .20, 1)(elapsed / .6));
      for (final e in wave.stalks.entries) {
        drawPath(e.value, _blend(_green, _pale, .32 + e.key * .19));
      }
      shapes += wave.heads.length;
      canvas.restore();
    }
    var count = 0;
    double last = 0;
    for (final wave in art.cloverWaves) {
      final h = wave.heads.first;
      if (beat <= h.open) break;
      if (beat >= h.land) {
        count += wave.heads.length;
        last = h.land;
      }
      sway(wave, 1);
      final elapsed = (beat - h.land) * _beat;
      if (elapsed < .64 || probe != null) {
        final nod = kick(elapsed, .28, .4, .09, .64);
        for (final head in wave.heads) {
          crown(head, beat, head.point, head.index.isEven ? nod : -nod, daylight, batch: true);
        }
        flush();
      } else {
        drawPath(wave.borders, _paper);
        for (final e in wave.leaves.entries) {
          drawPath(e.value, _blend(_pale, _paper, e.key * .17));
        }
        for (final e in wave.mine.entries) {
          final other = _blend(_pale, _paper, e.key * .17);
          final ink = _blend(other, _blend(_green, _pale, e.key * .21), daylight);
          drawPath(e.value, ink);
          if (pulse > .01) drawPath(e.value, ink, pulse * 6);
        }
        drawPath(wave.veins, _paper);
        shapes += 3 * wave.count;
      }
      canvas.restore();
    }
    return (count, last);
  }

  void crown(_Clover h, double beat, P p, double sway, double daylight, {bool batch = false}) {
    for (final (i, leaf) in h.crown.indexed) {
      final own = i == h.own;
      final u = (beat - h.open - .21 * i / (h.crown.length - 1)) * _beat;
      if (u <= 0) continue;
      final pulse = own ? kick((beat - 5.97) * _beat, .15, .26, .096, .46) : 0.0;
      final scale = spring(u, .13, .16) * (1 + pulse);
      final l = scale * leaf.length;
      if (l < 1.2) continue;
      final angle = leaf.angle + sway + .54 * (1 - s01(u / .18)) * (i.isEven ? 1 : -1);
      final ink = _blend(_pale, _paper, h.row * .17);
      final color = own ? _blend(ink, _blend(_green, _pale, h.row * .21), daylight) : ink;
      probe?.mark('clover', h.index * 32 + i, p, angle, l, l * .69, color);
      final path = art.path(leaf.body);
      put(0, path, _paper, p, angle, scale * 1.04);
      put(1, path, color, p, angle, scale);
      put(2, art.path(leaf.vein), _paper, p, angle, scale);
    }
    if (!batch) flush();
  }
}
