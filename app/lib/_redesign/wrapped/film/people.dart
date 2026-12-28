part of 'film.dart';

extension _WritingNames on _Frame {
  void unwindName(double beat, P first) {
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
    if (beat < .56) return;
    final join = art.cache.putIfAbsent(writing, () {
      final a = vine.strokes.first.at(0);
      return Path()
        ..moveTo(a.$1, a.$2)
        ..cubicTo(a.$1 - 32, a.$2 - 34, first.$1 + 29, first.$2 + 82, first.$1, first.$2);
    });
    final start = s01((beat - .9) / .26), end = s01((beat - .56) / .44);
    drawPath(_trim(join, start, end), _paper, width);
  }

  void people(_Cut c, double beat) {
    final name = c.before?.scene == WrappedScene.person;
    final start = s.signatures.first.start;
    if (name) {
      canvas.drawColor(_blueInk, BlendMode.src);
      unwindName(beat, start);
    } else {
      behind(c, beat);
      growPage(c, beat, _blueInk);
      if (beat > .4 && beat < 1.16) {
        final enter = art.cache.putIfAbsent(
            ('entry', c),
            () => Path()
              ..moveTo(-10, start.$2 + 19)
              ..quadraticBezierTo(28, start.$2 + 42, start.$1, start.$2));
        drawPath(_trim(enter, s01((beat - .91) / .25), s01((beat - .4) / .6)), _paper, 2.8);
      }
    }
    for (final row in s.signatures) {
      final u = clamp(beat - 1 - row.row);
      if (u > 0) _writeName(row, u);
      if (u == 0 && row.row != 0) break;
      final carry = name && row.row == 0;
      if (probe == null && beat >= row.row + 2.68) {
        restingBlades(row, row.blades, _paper);
        continue;
      }
      for (final b in row.blades) {
        final dt = (beat - b.land) * _beat;
        if (dt < 0) {
          if (carry) {
            final a = s.handLeaves.byDay[b.day]?.first;
            if (a != null) {
              // Let go in the wake of the retreating pen, right to left.
              final from = .05 + .42 * clamp((490 - a.p.$1) / 450) + (b.day % 11) * .008;
              fly(a, b, (beat - from) / (b.land - from), _paper, lift: 36);
            }
          }
          continue;
        }
        final k = carry && s.handLeaves.byDay.containsKey(b.day) ? 1.0 : s01(dt / .081);
        final tap = kick(dt, .32, .37, .075, .42);
        blade(b, turn: b.angle + ((1 - k) * .63 + tap) * b.bend.sign, scale: k * (1 + tap));
      }
      flush();
    }
    signedHeader(_paper, (name ? 1 : s01((beat - .75) / .48)) * (1 - s01((beat - 11.48) / .48)));
    final copy = s.reel.copy(c.scene, amounts);
    final end = c.end - .28;
    line(copy.first, 706, c.start + _bt(3.75), end, _paper);
    line(copy.second, 756, c.start + _bt(4.22), end, _paper);
    final at = c.start + _bt(s.signatures.length + 1.36);
    if (amounts) {
      note(copy.note, 35, 802, at, end, _paper, max: 468);
    } else {
      hiddenAmount(35, 802, at, end, _paper);
    }
  }

  void _writeName(_Signature row, double u) {
    final effort = u * row.lines.last.to;
    if (row.textEnd != null) {
      final em = row.size * .69, word = row.person.name, w = row.textEnd! - 34;
      final advance = width(word, _Face.hand, em);
      canvas.save();
      canvas.translate(34, row.baseline);
      canvas
          .clipRect(Rect.fromLTRB(0, -em * 1.4, w * clamp(effort / row.lines.first.from), em * .4));
      canvas.scale(w / math.max(1, advance), 1);
      final p = type.layout(word, _Face.hand, em, _paper, 0);
      canvas.drawParagraph(p, Offset(0, -p.alphabeticBaseline));
      canvas.restore();
      calls++;
    }
    if (u >= 1) {
      drawPath(art.path(row.ink), _paper, row.width);
      return;
    }
    for (final line in row.lines) {
      if (effort <= line.from) break;
      final path = art.path(line.path);
      if (effort >= line.to) {
        drawPath(path, _paper, row.width);
        continue;
      }
      final metric = path.computeMetrics().first;
      final length = metric.length * line.progress(effort);
      drawPath(metric.extractPath(0, length), _paper, row.width);
      final nib = metric.getTangentForOffset(length);
      if (nib != null) {
        canvas.drawCircle(
            nib.position,
            row.width * .71,
            paint
              ..style = PaintingStyle.fill
              ..color = _paper);
        calls++;
      }
      break;
    }
  }
}
