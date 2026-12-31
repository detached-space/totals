part of 'film.dart';

// The contact circles have already been fitted to the paper. Fill them
// from the foot to the tip, retaining the day of every incoming payment.
class _CutLeaf {
  _CutLeaf(this.item, this.rank, this.dark, _SeatOfCut seat)
      : center = (seat.$1, seat.$2),
        angle = seat.$3 * deg,
        length = seat.$4,
        kind = _outline(item);
  final WrappedCategory item;
  final int rank;
  final bool dark;
  final P center;
  final double angle, length;
  final _Outline kind;
  double get beat => 4 - .5 * rank;
  _PaperCut get cut => _cutouts[kind]!;
  P at(double along, [double across = 0]) {
    final v = (cut.axis + along) * length, x = across * length;
    return _offset(center, math.sin(angle) * v + math.cos(angle) * x,
        -math.cos(angle) * v + math.sin(angle) * x);
  }

  Iterable<(P, double)> get circles sync* {
    final a = cut.circles;
    for (var i = 0; i < a.length; i += 3) {
      yield (at(-cut.axis - a[i + 1], a[i]), a[i + 2] * length);
    }
  }
}

class _Collage extends _Order {
  _Collage(_Story s) {
    final items = s.year.categories, seats = _nest(items);
    for (final (rank, item) in s.reel.branches.indexed) {
      final q = _CutLeaf(item, rank, s.reel.leaders.contains(item), seats[items.indexOf(item)]);
      leaves.add(q);
      final bands = q.circles.toList();
      final r = Rng(526 + rank);
      final scale = math.sqrt(q.cut.area / item.paid.length) * q.length;
      for (final (j, day) in item.paid.keys.indexed) {
        final (center, radius) = bands[j * bands.length ~/ item.paid.length];
        final dir = q.angle + 1.7 * (r() - .5);
        final len =
            clamp(scale * (1.8 + .65 * r()), 1.5, math.max(2, math.min(62.0, radius * 1.9)));
        final mid = _polar(center, j * 2.4, radius * .72 * math.sqrt(r()));
        final foot = _polar(mid, dir + math.pi / 2, len * .48);
        blades.add(_Blade(day, foot, dir, len, len * .48, r() * .4 - .2, _pale,
            group: rank, land: q.beat - .024 - (q.beat == 1 ? .035 : .14) * r()));
      }
    }
    for (final b in s.standing.blades) {
      if (!byDay.containsKey(b.day)) left.add(b);
    }
  }
  final leaves = <_CutLeaf>[];
  final left = <_Blade>[];
  @override
  P get origin => leaves.first.at(.84);
}

// Handwriting is measured once the actual fonts are available. Leave a
// break in each side of the vein of precisely the measured length.
class _Inscription {
  _Inscription(_CutLeaf q, _Type type, _Labels margin) {
    final name = q.item.name, L = q.length;
    final room =
        switch (q.kind) { _Outline.pad => .7, _Outline.fan => .52, _Outline.heart => .5, _ => .66 };
    face = q.dark ? _Face.bold : _Face.hand;
    final initial = q.dark ? 46.0 : 33.0;
    final ratio = type.width(name, face, initial) / initial;
    size = clamp(math.min(L * room / ratio, q.cut.width * L / .66).floorToDouble(), 16, initial);
    width = type.width(name, face, size);
    angle = clamp(q.angle % math.pi / deg - 90, -44, 44);
    final here = q.at(q.cut.mid);
    final tall = name.runes.any((r) => r >= 0x1200);
    // The drawing rotates Caveat about the middle of its line box.
    // The baseline sits (.96 - .30) / 2 em below that centre.
    final direction = angle * deg + math.pi / 2;
    final baseline = _polar(here, direction, size * (tall ? .35 : .27));
    pos = tall ? baseline : _polar(_offset(baseline, 0, -.33 * size), direction, .33 * size);
    if (width > L * room * 1.12 || size * (tall ? 1.1 : .64) > q.cut.width * L) {
      final end = margin.place(q, name, here, 4.85 + .13 * q.rank);
      if (end != null) {
        final turn = _lerp(here, end, .58);
        leader = smooth([here, _offset(turn, 3, -6), end], closed: false);
        return;
      }
      size *= math.min(1, L * room / width);
      width = type.width(name, face, size);
    }
    if (q.kind == _Outline.fan) return;
    final pad = q.kind == _Outline.pad;
    final mid = q.cut.mid * L, w = math.min(2.4, .8 + L * .005);
    for (final sign in [-1, 1]) {
      final edge = sign < 0
          ? (pad
              ? .20
              : q.kind == _Outline.heart
                  ? .14
                  : .035)
          : (pad
              ? .92
              : q.kind == _Outline.heart
                  ? .93
                  : .955);
      final a = edge * L, b = mid + sign * (width / 2 + 9);
      if ((a - b) * sign < 12) continue;
      final v = sign < 0 ? w : w * .3;
      veins.moveTo(v, -a);
      veins.lineTo(w * .75, -b);
      veins.lineTo(-w * .75, -b);
      veins.lineTo(-v, -a);
      veins.close();
    }
  }
  late final _Face face;
  late final P pos;
  late double angle, size, width;
  Shape? leader;
  final veins = Path();
}

extension _CollageInk on _Art {
  List<_Inscription> inscriptions() {
    final margin = _Labels(type);
    for (final q in s.collage.leaves) {
      for (final (p, r) in q.circles) {
        margin.dot(q, p, r + 2);
      }
    }
    tags[s.collage] = margin.labels;
    return [for (final q in s.collage.leaves) _Inscription(q, type, margin)];
  }
}

extension _CutPaper on _Frame {
  void categories(_Cut c, double beat) {
    final page = s.collage;
    canvas.drawColor(_paper, BlendMode.src);
    final back = math.min(.9, page.leaves.last.beat * .54);
    if (beat < back) {
      release(s.closeBefore(c), mix(beat / back, s01(beat / back), .51));
      return;
    }
    final sink = s01((beat - 2.7) / 1.33);
    if (sink < 1) {
      canvas.save();
      canvas.clipRect(const Rect.fromLTRB(0, 0, 540, 603));
      for (final stem in s.field.stems) {
        final path = art.cached(('held', stem),
            () => smooth([for (var j = 0; j < 13; j++) stem.at(j / 12)], closed: false));
        put(0, path, _pale, (0, stem.h * sink), 0, 1, 1, 1.5);
      }
      for (final d in s.days) {
        if (d.quiet) waitDot(d.i, _offset(d.stem, 0, s.field.stems[d.month].h * sink), 2.04, _pale);
      }
      for (final b in page.left) {
        blade(b, at: _offset(b.p, 0, s.field.stems[s.days[b.day].month].h * sink), group: -1);
      }
      flush();
      canvas.restore();
    }
    if (beat < 4) {
      for (final b in page.blades) {
        if (beat >= page.leaves[b.group].beat) continue;
        final a = s.standing.byDay[b.day]?.first;
        final u = 1 + (beat - b.land) / math.min(1.46, b.land - back);
        fly(a, b, u, _pale, lift: 39, ease: b.land < 1 ? .42 : 1);
      }
      flush();
    }
    final push = kick((beat - 4) * _beat, 1, .35, .09, .64);
    for (final q in page.leaves.reversed) {
      if (beat < q.beat) continue;
      final shift = _lerp(q.center, page.leaves.first.center, -push * .032);
      final weight = kick((beat - q.beat) * _beat, 1, .38, .08, .53);
      final pen = s01((beat - 4.18 - .11 * q.rank) / .46);
      final green = q.dark && beat >= 4.16;
      final label = art.cutNames[q.rank];
      final size = 1 + .049 * weight;
      final foot = q.at(0);
      probe?.mark('cut', q.rank, q.center, q.angle, q.length, q.length * q.cut.width,
          green ? _green : _pale);
      canvas.save();
      canvas.translate(shift.$1, shift.$2 + 4 * weight);
      canvas.scale(size, 1 - .034 * weight);
      canvas.translate(-q.center.$1, -q.center.$2);
      canvas.save();
      canvas.translate(foot.$1, foot.$2);
      canvas.rotate(q.angle);
      canvas.save();
      canvas.scale(q.length);
      drawPath(art.path(q.cut.outline), green ? _green : _pale);
      if (q.cut.cuts.curves.isNotEmpty) drawPath(art.path(q.cut.cuts), _paper);
      canvas.restore();
      drawPath(label.veins, _paper);
      canvas.restore();
      final leader = label.leader;
      if (leader != null) {
        if (pen > 0) drawPath(_trim(art.path(leader), 0, pen), _ink, 1);
      } else if (pen > 0) {
        canvas.save();
        canvas.translate(label.pos.$1, label.pos.$2);
        canvas.rotate(label.angle * deg);
        canvas.clipRect(Rect.fromLTRB(
            -label.width / 2 - 4, -label.size * 1.6, (pen - .5) * label.width + 4, label.size));
        final paragraph =
            type.layout(q.item.name, label.face, label.size, green ? _paper : _ink, 0);
        canvas.drawParagraph(paragraph, Offset(-label.width / 2, -paragraph.alphabeticBaseline));
        calls++;
        canvas.restore();
      }
      canvas.restore();
    }
    signedHeader(_ink, (1 - s01((beat - 11.45) / .52)) * s01((beat - 1.95) / .48));
    if (beat < 4) return;
    writeLabels(c, art.tags[page]!);
    final copy = s.reel.copy(c.scene, amounts);
    line(copy.first, 706, c.start + _bt(4.27), c.end - .27, _ink);
    line(copy.second, 756, c.start + _bt(4.7), c.end - .27, _ink);
    final start = c.start + _bt(5.32);
    if (amounts) {
      note(copy.note, 35, 802, start, c.end - .27, _ink, max: 460);
    } else {
      hiddenAmount(35, 802, start, c.end - .27, _green);
    }
  }
}
