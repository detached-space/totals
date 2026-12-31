part of 'film.dart';

enum _Face { fell, italic, hand, bold }

class _Type {
  final cache = <(String, _Face, double, Color, double), Paragraph>{};
  Paragraph layout(String text, _Face face, double size, Color color, double spacing) {
    final key = (text, face, size, color, spacing);
    return cache.putIfAbsent(key, () {
      if (cache.length >= 512) cache.remove(cache.keys.first)?.dispose();
      final family = face.index < 2 ? 'WrappedFell' : 'WrappedCaveat';
      final b = ParagraphBuilder(ParagraphStyle(fontFamily: family, fontSize: size, maxLines: 1))
        ..pushStyle(TextStyle(
            fontFamily: family,
            fontFamilyFallback: const ['Noto Sans Ethiopic'],
            fontSize: size,
            color: color,
            letterSpacing: spacing * size,
            fontStyle: face == _Face.italic ? FontStyle.italic : FontStyle.normal,
            fontWeight: face == _Face.bold ? FontWeight.bold : FontWeight.normal))
        ..addText(text);
      return b.build()..layout(const ParagraphConstraints(width: 100000));
    });
  }

  final _written = <(String, _Face, double, Color, double), Picture>{};
  // Keep the pen's individual letter spacing when the writing has stopped.
  Picture written(String value, _Face face, double size, Color ink, double spacing,
      List<(String, double)> parts) {
    final key = (value, face, size, ink, spacing);
    return _written.putIfAbsent(key, () {
      if (_written.length >= 96) _written.remove(_written.keys.first)?.dispose();
      final record = PictureRecorder(), canvas = Canvas(record);
      for (final (letter, dx) in parts) {
        final p = layout(letter, face, size, ink, spacing);
        canvas.drawParagraph(p, Offset(dx, -p.alphabeticBaseline));
      }
      return record.endRecording();
    });
  }

  final _widths = <(String, _Face, double, double), double>{};
  double width(String text, _Face face, double size, [double ls = 0]) =>
      _widths.putIfAbsent((text, face, size, ls), () {
        if (_widths.length >= 1024) _widths.remove(_widths.keys.first);
        return layout(text, face, size, _ink, ls).maxIntrinsicWidth;
      });

  static final _letters = RegExp(r'\S'), _words = RegExp(r'\S+');
  final _pieces = <(String, _Face, double, double, bool), List<(String, double)>>{};
  List<(String, double)> pieces(String v, _Face face, double size, double ls, bool chars) =>
      _pieces.putIfAbsent(
          (v, face, size, ls, chars),
          () => [
                for (final m in (chars ? _letters : _words).allMatches(v))
                  (m[0]!, m.start == 0 ? 0.0 : width(v.substring(0, m.start), face, size, ls))
              ]);

  double bearing(String text, double size, {bool right = false, bool hand = true}) {
    final code = text.codeUnitAt(right ? text.length - 1 : 0);
    if (code < 32 || code > 126) return 0;
    return _bearings[hand ? 1 : 0][(code - 32) * 2 + (right ? 1 : 0)] * size / 1000;
  }
}

extension _Letters on _Frame {
  _Type get type => art.type;
  double width(String text, _Face face, double size, [double ls = 0]) =>
      type.width(text, face, size, ls);
  void text(String text, double x, double y, Color color,
      {_Face face = _Face.fell,
      double size = 46,
      double align = 0,
      double ls = 0,
      double max = 500,
      double angle = 0,
      double scale = 1}) {
    if (text.isEmpty || color.a == 0) return;
    final p = type.layout(text, face, size, color, ls);
    final w = p.maxIntrinsicWidth;
    scale *= math.min(1, max / math.max(.01, w));
    if (scale <= .001) return;
    canvas.save();
    canvas.translate(x, y);
    if (angle != 0) canvas.rotate(angle * deg);
    if (scale != 1) canvas.scale(scale);
    if (probe != null) {
      final hand = face == _Face.bold || face == _Face.hand;
      final left = type.bearing(text, size, hand: hand);
      final right = type.bearing(text, size, hand: hand, right: true);
      // Caveat Bold digits at 26 run from 15.31 above the baseline to
      // 1.30 below it. The comma reaches 2.24 below.
      final amount = face == _Face.bold && size == 26;
      final ascent = amount ? 15.35 : size * .74;
      final descent = amount ? (text == ',' ? 2.25 : 1.31) : size * .16;
      probe!.word(
          text,
          Rect.fromLTWH(x + (left - align * w) * scale, y - ascent * scale,
              (w - left - right) * scale, (ascent + descent) * scale),
          color);
    }
    canvas.drawParagraph(p, Offset(-align * w, -p.alphabeticBaseline));
    canvas.restore();
    calls++;
  }

  double exit(double? end, [double duration = .2]) =>
      end == null ? 0 : bez(.45, 0, .7, .75)((t - end) / duration);
  void line(String v, double y, double? start, double? end, Color color,
      {double x = 34,
      double size = 46,
      _Face face = _Face.fell,
      bool chars = false,
      double? duration,
      double? max,
      double? shift,
      double turn = 4,
      double? overlap,
      double align = 0,
      double? spacing,
      double initial = 1}) {
    if (v.isEmpty || start != null && t < start || end != null && t >= end + .2) return;
    if (!chars || initial > 1) {
      onHeadline?.call(v, [if (start != null) r3(start), if (end != null) r3(end)]);
    }
    final ls = spacing ?? (face == _Face.fell ? -.012 : 0.0);
    final w = width(v, face, size, ls), limit = max ?? (align == 1 ? x - 22 : 514 - x);
    final scale = math.min(1.0, limit / math.max(.01, w));
    final out = exit(end);
    final parts = type.pieces(v, face, size, ls, chars);
    final dur = duration ?? (chars ? math.max(.24, v.length * .018) : .4),
        ov = overlap ?? (chars ? .3 : .8);
    final startX = x - align * scale * w;
    if (chars &&
        probe == null &&
        parts.length > 1 &&
        out == 0 &&
        (start == null || t >= start + dur)) {
      final picture = type.written(v, face, size, color, ls, parts);
      canvas.save();
      canvas.translate(startX, y);
      canvas.scale(scale);
      canvas.drawPicture(picture);
      canvas.restore();
      calls++;
      return;
    }
    final ease = initial > 1 ? bez(.2, 1.4, .4, 1) : bez(.22, 1.32, .36, 1);
    for (final (i, m) in parts.indexed) {
      final time = (start ?? 0) + (parts.length == 1 ? 0 : dur * (1 - ov) * i / (parts.length - 1));
      final u = start == null ? 1.0 : clamp((t - time) / (dur * ov));
      if (u <= 0) continue;
      final k = chars && initial == 1 ? u : ease(u);
      text(m.$1, startX + m.$2 * scale, y + (shift ?? (chars ? 0 : size * .5)) * (1 - k) - 6 * out,
          _fade(color, k * (1 - out)),
          face: face,
          size: size,
          ls: ls,
          angle: chars && initial == 1 ? 0 : turn * (1 - k),
          scale: scale * mix(initial, 1, k),
          max: 10000);
    }
  }

  void note(String v, double x, double y, double start, double end, Color color,
      {double size = 29, bool bold = false, double align = 0, double? duration, double? max}) {
    line(v, y, start, end, color,
        x: x,
        chars: true,
        face: bold ? _Face.bold : _Face.hand,
        size: size,
        align: align,
        duration: duration,
        max: max);
  }

  void number(String value, double x, double y, double at, double? end, Color color,
      {double size = 57,
      _Face face = _Face.bold,
      double max = 470,
      double strength = .09,
      double align = 1}) {
    if (t < at - .01 || end != null && t > end + .2) return;
    final out = exit(end);
    text(value, x, y - 6 * out, _fade(color, 1 - out),
        face: face, size: size, align: align, max: max, scale: press(t - at, strength));
  }

  void header() {
    var alpha = t < _bt(25) - .1
        ? clamp((t - _bt(1) + .06) / .22) * (1 - clamp((t - 2.96) / .2))
        : clamp((t - _bt(25) + .1) / .32);
    alpha *= 1 - clamp((t - _big + .05) / .25) + clamp((t - _blue - 1.05) / .25);
    if (script.lending) {
      alpha *= 1 - clamp((t - script.back + .05) / .25) + clamp((t - script.rest + .35) / .25);
    }
    if (!signed && cut?.after?.scene == WrappedScene.pay) {
      alpha *= 1 - s01((t - script.green - _bt(4.84)) / .27);
    }
    // A shared page always says where it is from. Only the year makes room for the tall stem.
    final name = signed ? 1.0 : alpha;
    if (signed && t < _big - .05) alpha = 1;
    Color at(P p, double a) => _fade(s.pageAt(p, t).color == _paper ? _ink : _paper, a);
    if (name > 0) drawPath(_logo, at((90, 58), name));
    if (alpha > 0) {
      text('Wrapped ${s.year.year}', 506, 69, at((440, 60), alpha), size: 23, align: 1);
    }
  }

  void ground() {
    if (t < s.landing(0) - .25 || t > script.wrap + .25) return;
    var alpha = 1 - clamp((t - _big + .05) / .25) + clamp((t - _blue - .95) / .25);
    if (script.lending) {
      alpha *= 1 - clamp((t - script.back + .05) / .25) + clamp((t - script.rest + .35) / .25);
    }
    alpha *= 1 - clamp((t - script.wrap) / .25);
    final ink = t < _blue + .3 ? _ink : _paper;
    final w = s.writing;
    if (w != null && t > w.sunk.last + .02) alpha *= clamp((t - script.raspberry - .5) / .25);
    if (alpha <= 0) return;
    var start = 0.0, end = 0.0, prev = s.landing(0) - .25;
    final ease = bez(.3, 0, .3, 1);
    for (final (i, stem) in s.field.stems.indexed) {
      final q = s.landing(i), p = (stem.x + 17 - 24) / 492;
      end = mix(end, p, ease((t - prev) / (q - prev)));
      prev = q;
      var v = clamp((t - q + .02) / .06);
      if (w != null && t < script.raspberry + .5) {
        final a = i == 0 ? w.sunk.first - .3 : w.sunk[i - 1];
        start = mix(start, i == s.field.stems.length - 1 ? 1 : p, clamp((t - a) / (w.sunk[i] - a)));
        v *= 1 - clamp((t - w.sunk[i] + .24) / .2);
      }
      if (v <= 0) continue;
      final u = t - q;
      final dy = u < .09
          ? mix(-18, 6, bez(.2, .7, .4, 1)((u + .02) / .11))
          : u < .24
              ? mix(6, -2.2, bez(.65, 0, .25, 1)((u - .09) / .15))
              : mix(-2.2, 0, bez(.65, 0, .25, 1)((u - .24) / .16));
      text(_months[s.year.months[i].month - 1][0], stem.x, 624 + dy, _fade(ink, alpha * v),
          size: 15, align: .5);
    }
    end = mix(end, 1, ease((t - prev) / .14));
    if (end > start + .001) drawPath(_trim(art.ground, start, end), _fade(ink, alpha), 1.1);
  }
}

typedef _Amount = ({double x, double y, double start});

List<_Amount?> _labels(_Art art) {
  final s = art.s;
  // More amounts than this crowd each other, and the total stands below them anyway.
  if (s.loans.length > 12) return List.filled(s.loans.length, null);
  final placed = <Rect>[];
  final labels = <_Amount?>[];
  // The pale stems are under the writing. Only the bright ink competes with it.
  final bright = [
    for (final l in s.loans)
      for (final (k, w) in _profile)
        (
          _lerp(l.day.stem, l.day.tip(coiled: false, k: k), 1.5),
          l.day.width * l.day.stemSize * w * 1.5
        )
  ];
  for (final l in s.loans) {
    final w = art.type.width(_fmt(l.loan.birr), _Face.bold, 26);
    final r = l.radius * 1.42 * l.startSeat.scale, m = l.standing;
    var best = double.negativeInfinity;
    Rect? chosen;
    var start = l.lent + .04;
    // The order, gaps and 18-unit ink height are those of the original pen.
    for (final (x, y, penalty) in <(double, double, double)>[
      (r + 6, 0, 0),
      (-r - w - 11, 0, 1.5),
      (r + 3, -13, 2),
      (r + 3, 13, 2),
      (-r - w - 3, -13, 3),
      (-r - w - 3, 13, 3),
      (-w / 2, -r - 14, 3.5),
      (-w / 2, r + 15, 3.5),
      for (final side in [-1, 1])
        for (final above in [-1, 1]) (side < 0 ? -r * .66 - w : r * .66, above * (r * .8 + 12), 10)
    ]) {
      final box = Rect.fromLTWH(m.$1 + x, m.$2 + y - 9, w, 18);
      if (box.left < 16 || box.right > 524 || box.bottom > 598 || box.top < 94) continue;
      double away(P p) =>
          hypot(p.$1 - clamp(p.$1, box.left, box.right), p.$2 - clamp(p.$2, box.top, box.bottom));
      var clearance = 5.0;
      for (final z in s.loans) {
        if (z == l) continue;
        final edge = (z.radius + 1.6) * 1.42 * z.startSeat.scale;
        clearance = math.min(clearance, away(z.standing) - edge);
      }
      for (final b in placed) {
        clearance = math.min(
            clearance,
            math.max(math.max(b.left - box.right, box.left - b.right),
                math.max(b.top - box.bottom, box.top - b.bottom)));
      }
      final edge = math.max(0.0, math.max(24 - box.left, box.right - 514));
      final score = 2 * clearance - penalty - 3 * edge;
      if (clearance < 0 || score <= best || bright.any((z) => away(z.$1) < z.$2)) continue;
      // Let just this amount wait if a newly drawn ring swings through its ink.
      var at = l.lent + .04;
      for (final z in s.loans) {
        if (_dist(z.standing, m) > w + r + z.radius * 1.42 + 55) continue;
        for (final (t, p, radius) in z.arrival) {
          if (t >= at && away(p) < radius + (z == l ? 0 : 1.6)) at = t + 1 / 60;
        }
      }
      if (at > s.script.back - .32) continue;
      final merit = score - math.max(0, at - l.lent - .04) * 10;
      if (merit <= best) continue;
      start = at;
      best = merit;
      chosen = box;
    }
    if (chosen != null) placed.add(chosen);
    labels.add(chosen == null ? null : (x: chosen.left, y: chosen.center.dy + 8.5, start: start));
  }
  return labels;
}

List<(String, String, double, double)> _legend(_Art art) {
  final s = art.s.script, y = s.year;
  final labels = [
    ('${y.leaves}', _plural(y.leaves, 'leaf', 'leaves')),
    if (s.named) ('${s.paid.length}', 'for ${s.name}'),
    if (s.income)
      (
        '${s.flowers.length}',
        s.salary
            ? _plural(s.flowers.length, 'payday', 'paydays')
            : _plural(s.flowers.length, 'flower', 'flowers')
      ),
    if (s.lending) ('${y.loansBack}', 'paid back'),
    if (y.quietDays > 0) ('${y.quietDays}', _plural(y.quietDays, 'quiet day', 'quiet days'))
  ];
  final widths = labels.map((e) => art.type.width(e.$2, _Face.italic, 23)).toList();
  final n = widths.length, total = widths.reduce((a, b) => a + b);
  final factor = math.min(1.0, (472 - 10 * (n - 1)) / total);
  // The five original labels leave 30.4 units between their ink boxes.
  final natural = (472 - factor * total) / math.max(1, n - 1);
  final gap = n < 5 ? math.min(30.4, natural) : natural;
  var x = 34.0;
  return [
    for (final (i, label) in labels.indexed)
      () {
        final w = widths[i] * factor, center = x + w / 2;
        x += w + gap;
        return (label.$1, label.$2, center, w);
      }()
  ];
}

typedef _DateTag = ({double x, double y, double size, bool right});

List<_DateTag?> _dates(_Art art) {
  final s = art.s;
  final occupied = <Rect>[
    for (final m in s.field.stems) Rect.fromLTRB(m.x - 10, m.base - m.h - 7, m.x + 10, m.base),
    for (final d in s.days)
      if (!d.quiet)
        Rect.fromPoints(Offset(d.stem.$1, d.stem.$2),
                Offset(d.tip(coiled: false).$1, d.tip(coiled: false).$2))
            .inflate(d.width * d.stemSize * .48 + 5)
  ];
  final order = [...s.highlights]..sort((a, b) => b.spent.compareTo(a.spent));
  var best = List<_DateTag?>.filled(order.length, null);
  var bestScore = -1.0;
  // Try a single pen size for both dates. A leader may reach down the
  // channel beside a stem but never cross the stem to find its leaf.
  for (final size in const [29.0, 26.0, 24.0, 22.0]) {
    final taken = <Rect>[], tags = List<_DateTag?>.filled(order.length, null);
    var score = 0.0;
    for (final (j, d) in order.indexed) {
      final stem = s.field.stems[d.month];
      final label = _date(s.year.days[d.i].date), e = d.tip(coiled: false, k: .72);
      final width = art.type.width(label, _Face.hand, size);
      final right = d.side > 0;
      final x = right ? math.max(stem.x + 31, e.$1 + 29) : math.min(stem.x - 31, e.$1 - 29);
      final left = right ? x : x - width;
      if (left < 24 || left + width > 515) continue;
      for (var n = 0; n <= 34; n++) {
        final dy = (n.isEven ? -1 : 1) * (n ~/ 2) * 9.0;
        final y = e.$2 + dy + 7;
        if (y < 164 || y > 580) continue;
        final box = Rect.fromLTWH(left - 3, y - size * .88, width + 7, size * 1.21);
        if (occupied.any((r) => r.overlaps(box)) || taken.any((r) => r.overlaps(box))) continue;
        final leader = Rect.fromPoints(Offset(x, y - 9), Offset(e.$1, e.$2));
        if (taken.any((r) => r.overlaps(leader))) continue;
        tags[s.highlights.indexOf(d)] = (x: x, y: y, size: size, right: right);
        taken.add(box.inflate(6));
        score += (j == 0 ? 10 : 4) + size * .04 - dy.abs() * .003;
        break;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      best = tags;
    }
    if (taken.length == order.length) break;
  }
  return best;
}
