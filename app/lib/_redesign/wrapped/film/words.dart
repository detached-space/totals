part of 'film.dart';

extension _Caption on _Frame {
  void words() {
    header();
    if (cover) {
      text('My ${s.year.year},', 34, 724, _ink, size: 54, ls: -.012);
      text('leaf by leaf.', 34, 782, _ink, size: 54, ls: -.012);
      return;
    }
    if (t < 3.2) {
      // The title comes in while the year unwinds. When the film begins it is there.
      double? start(double from) =>
          lead == null ? null : -.4 * (lead!.$2 - from) / (1 - from);
      line(script.title, 706, start(.25), 2.96, _paper);
      line('before it happened.', 756, start(.45), 2.96, _paper);
      note('one dot for each day', 176, 612, _bt(1.5) - .04, 2.72, _paper, duration: .3);
      final q = s.opening.dots.first, p = q.c, r = q.r;
      final path = Path()
        ..moveTo(168, 604)
        ..cubicTo(150, 602, p.$1 + r + 15, p.$2 + r + 34, p.$1 + r * .62, p.$2 + r + 8);
      pen(path, _bt(2) - .24, 2.7, _paper);
    }
    if (t < _drop) {
      line('You spent money,', 706, 4.6, 6.85, _ink);
      line('and a leaf grew.', 756, 5.03, 6.85, _ink);
      line('No birr,', 706, 7.26, 9.2, _ink);
      line('no leaf.', 756, 7.66, 9.2, _ink);
      line('More birr,', 706, 9.48, 11.82, _ink);
      line('bigger leaf.', 756, 9.8, 11.82, _ink);
    }
    if (t >= _bt(24) - .06 && t <= 20) runCaption();
    if (t >= _shoot - .15 && t <= _big && script.activeMonths >= 3) monthCaption();
    if (t >= _big && t <= _blue) bigCaption();
    if (script.named && t >= _blue && t < script.raspberry + .05) personCaption();
    if (script.lending &&
        t >= script.raspberry &&
        t < (script.income ? script.green : script.end) + .09) {
      loanCaption();
    }
    if (script.income && t >= script.green && t <= script.end + .08) incomeCaption();
    if (t > script.end) {
      final start = script.end + (script.bars == 12 ? .45 : .16);
      line(script.title, 706, start, null, _ink);
      line(script.ending, 756, start + .2, null, _ink);
      if (t >= script.pressAt(_Key.leaves) - .3) key();
    }
  }

  void pen(Path path, double start, double end, Color color) {
    if (t < start || t > end + .16) return;
    drawPath(_trim(path, 0, bez(.16, 1, .3, 1)((t - start) / .26)),
        _fade(color, 1 - clamp((t - end) / .16)), 1.3);
  }

  double right(String v, double size) => 34 - type.bearing(v, size) + width(v, _Face.bold, size);
  double after(String v, [double size = 57]) =>
      right(v, size) - type.bearing(v, size, right: true) + 13;
  void runCaption() {
    const end = 19.8;
    final y = s.year;
    if (script.allLeaves) {
      line('Every day grew a leaf.', 706, _bt(24) + .02, end, _ink);
    } else {
      final n = s.counters.leaves.at(t).$2.toInt();
      number('$n', right('${y.leaves}', 57), 707, _bt(24) - .03, end, _green, strength: 0);
      line(script.daysLine, 706, _bt(24) + .02, end, _ink, x: after('${y.leaves}'));
    }
    if (y.quietDays == 0) {
      line('Not one stayed quiet.', 756, _quiet + .5, end, _ink);
    } else {
      final (at, v) = s.counters.quiet.at(t);
      final j = v.toInt();
      if (j > 0) {
        number('$j', right('${y.quietDays}', 57), 757, at, end, _ink,
            strength: j == y.quietDays ? .09 : 0);
      }
      line('stayed quiet.', 756, _quiet + .5, end, _ink, x: after('${y.quietDays}'));
    }
    final start = _quiet + .72;
    if (!amounts) hiddenAmount(35, 802, start, end, _green);
    note(script.runNote(amounts), amounts ? 35 : 130, 802, start, end, _green, duration: .34);
  }

  void monthCaption() {
    const end = _big - .32;
    line(script.month, 706, _shoot - .14, end + .04, _ink);
    line(script.monthLine, 756, _shoot + .18, end + .04, _ink);
    final stem = s.field.stems[s.top], p = stem.at(1);
    if (t >= _shoot + .05) {
      final sum = s.year.months[s.top].spent, v = s.tall(t);
      final total = amounts ? _fmt(sum) : '';
      final w = amounts ? width('$total birr spent', _Face.bold, 30) : 84.0;
      final x = clamp(p.$1 - 20 - w / 2, 25, math.max(25, 515 - w)),
          y = math.min(120 + stem.h * (v > 1 ? .6 : 1) * (1 - v), art.amountCeiling);
      if (amounts) {
        final amount = t > _shoot + .36 ? sum : math.min(sum, (v * sum / 100).round() * 100.0);
        if (v > s.low + .03) {
          number(_fmt(amount), x + width(total, _Face.bold, 30), y, _shoot + .05, end, _green,
              size: 30, strength: 0);
        }
        note('birr spent', x + width('$total ', _Face.bold, 30), y, _shoot + .1, end, _green,
            bold: true, size: 30, duration: .2);
      } else {
        hiddenAmount(x, y, _shoot + .05, end, _green);
      }
    }
    for (final (j, d) in s.highlights.indexed) {
      final label = _date(s.year.days[d.i].date),
          e = d.tip(coiled: false, k: .72),
          start = _bt(38 + j * .5) - .1;
      final tag = art.dates[j];
      if (tag == null) continue;
      final x = tag.x, y = tag.y, dy = y - e.$2;
      note(label, x, y, start, end, _ink, align: tag.right ? 0 : 1, size: tag.size);
      final a = tag.right ? 1.0 : -1.0;
      pen(
          Path()
            ..moveTo(x - a * 5, y - 9)
            ..cubicTo(x - a * 16, y - 9, e.$1 + a * 20, e.$2 + dy * .4, e.$1 + a * 10, e.$2 + 2),
          start + .2,
          end,
          _ink);
    }
  }

  void bigCaption() {
    final end = _blue - .26;
    final wait = s.captionDelay;
    line(script.peakLine, 706, _big + .6 + wait, end + .04, _ink);
    line(script.dayLine, 756, _big + .8 + wait, end + .04, _ink);
    note(_date(s.year.days[s.big.i].date), 40, 262, _big + .72, end, _ink, max: 192);
    if (!amounts) {
      hiddenAmount(40, 298, _fill, end, _green, scale: 1.14);
    } else if (t >= _fill) {
      final v = s.big.spent, z = s.counters.biggest.at(t).$2;
      final w = math.min(194.0, width('${_fmt(v)} birr', _Face.bold, 34));
      number('${_fmt(z)} birr', 40 + w, 298, _fill, end, _green, size: 34, max: w);
    }
    note(script.recipient, 40, 332, _bt(44) + .16, end, _ink, max: 186);
  }

  void personCaption() {
    final w = s.writing!, end = script.raspberry - .16, n = script.paid.length;
    final (at, v) = s.counters.person.at(t);
    final j = v.toInt();
    if (j > 0) {
      number('$j', right('$n', 57), 707, at, end, _paper, strength: j == n ? .09 : 0);
    }
    // Do not set a plural beside the first count while the second
    // leaf is still on its way.
    final delay = n == 1
        ? 0.0
        : math.max(0.0, s.counters.person.points.firstWhere((p) => p.$2 > 1).$1 - _lit - .1);
    line(n == 1 ? 'leaf' : 'leaves', 706, _lit + .1 + delay, end, _paper, x: after('$n'));
    final verb = n == 1 ? 'was for' : 'were for';
    line(verb, 756, _lit + .36 + delay, end, _paper);
    final name = script.name;
    final x = 34 +
        width(verb, _Face.fell, 46, -.012) -
        type.bearing(verb, 46, right: true, hand: false) +
        13;
    // The last character is laid out on its own, so a kerned whole word
    // cannot tell us where its ink stops.
    final lastChar = name.substring(name.length - 1);
    final edge = width(name.substring(0, name.length - 1), _Face.bold, 58) +
        width(lastChar, _Face.bold, 58) -
        type.bearing(lastChar, 58, right: true);
    final scale = math.min(1.0, (495 - x) / edge);
    final max = width(name, _Face.bold, 58) * scale;
    line(script.name, 757, _lit + .72 + delay, end, _paper,
        x: x,
        size: 58,
        face: _Face.bold,
        chars: true,
        initial: 1.3,
        duration: .36,
        overlap: .6,
        turn: -14,
        shift: 12,
        max: max);
    if (!name.endsWith('.')) {
      line('.', 756, _lit + 1.08 + delay, end, _paper,
          x: x + edge * scale + 5 - type.bearing('.', 46, hand: false), turn: 0);
    }
    if (!amounts) {
      hiddenAmount(35, 802, w.trips.first.$2, end, _paper);
      return;
    }
    final (last, sum) = s.counters.paid.at(t);
    totalNote(sum, last, script.person!.total, w.trips.first.$2, end);
  }

  void totalNote(double sum, double last, double total, double start, double end) {
    final value = _fmt(total);
    if (last > 0) {
      number(_fmt(sum), 35 + width(value, _Face.hand, 29), 802, last, end, _paper,
          size: 29, face: _Face.hand, strength: .1);
    }
    note('birr in all', 35 + width('$value ', _Face.hand, 29), 802, start + .1, end, _paper,
        duration: .26);
  }

  void loanCaption() {
    final end = (script.income ? script.green : script.end) - .12;
    final all = script.loans.length == s.year.loansBack;
    final repeat = !all || s.busyZoom;
    final reply = s.busyZoom ? script.rest - .16 : script.firstBack - .16;
    line(_times(script.loans.length), 706, script.raspberry + (script.named ? .3 : .44),
        repeat ? script.back - .02 : end, _paper);
    if (repeat) line(_times(s.year.loansBack), 706, reply, end, _paper);
    line('you lent money.', 756, script.raspberry + .52, script.back - .02, _paper);
    line('it came back.', 756, reply, end, _paper, shift: 34, turn: 0);
    if (all) note('you pick good people', 35, 802, script.rest + .5, end, _paper);
    if (!amounts) {
      hiddenAmount(35, 802, s.loans.first.lent, script.back - .14, _paper);
      return;
    }
    var sum = 0.0, last = 0.0, total = 0.0;
    for (final l in s.loans) {
      if (t >= l.lent - .5 / 60) {
        sum += l.loan.birr;
        last = l.lent;
      }
      total += l.loan.birr;
      final p = art.loanLabels[l.k];
      if (p != null) {
        note(_fmt(l.loan.birr), p.x, p.y, p.start, script.back - .14, _paper,
            bold: true, size: 26, duration: .18);
      }
    }
    totalNote(sum, last, total, s.loans.first.lent, script.back - .14);
  }

  void incomeCaption() {
    final split = cut?.after?.scene == WrappedScene.pay;
    final resuming = cut?.scene == WrappedScene.stayed;
    // Before "Half your pay" the paydays stand still for a moment, and [t] with
    // them. The words leave by the film's time, or they'd be cut off.
    final end = split ? t - filmTime + cut!.end - .26 : script.end - .14,
        lift = split
            ? end
            : script.savings
                ? script.lift - .14
                : end;
    if (!resuming) {
      line(script.incomeLine, 706, script.pay - .5, lift, _paper);
      line(script.bloom, 756, script.pay - .08, lift, _paper);
    }
    final y = s.year;
    if (!amounts && !resuming) {
      hiddenAmount(35, 802, script.pay, lift, _paper);
    } else if (amounts && t >= script.pay - .01 && (!resuming || t >= script.lift)) {
      final up = script.savings ? bez(.5, 0, .15, 1)((t - script.lift) / .32) : 0.0;
      final delta =
          (clamp((t + .5 / 60 - script.out) / (script.keep - script.out)) * 17).floor() / 17;
      final total = _fmt(y.cameIn), kept = _fmt(y.stayed);
      final n = s.flowers.where((f) => script.payAt(f.k) <= t + .5 / 60).length;
      // The moving counter counts in rounded steps and lands on the exact total.
      final earned = script.salary
          ? script.flowers.take(n).fold<double>(0, (a, i) => a + y.days[i].cameIn)
          : y.cameIn * n / s.flowers.length;
      final sum = n == s.flowers.length
          ? y.cameIn
          : earned >= 10000
              ? math.min(y.cameIn, (earned / 1000).round() * 1000.0)
              : earned;
      final falling = up == 1 && delta > 0;
      final interval = y.cameIn >= 10000 ? 100.0 : 1.0;
      final amount = falling
          ? (delta == 1
              ? y.stayed
              : ((y.cameIn - (y.cameIn - y.stayed) * delta) / interval).round() * interval)
          : sum;
      final size = mix(30, 57, up), x = mix(35, 34 - type.bearing(kept, 57), up);
      if (n > 0) {
        final value = _fmt(amount),
            w = math.min(344.0, width(falling ? value : total, _Face.bold, size));
        final beat = falling ? script.keep : script.payAt(n - 1);
        number(value, x + w, mix(802, 707, up), math.min(t, beat), end, _blend(_paper, _sun, up),
            size: size, strength: falling && delta < 1 ? 0 : .1, max: 344);
      }
      note(
          'birr came in', 35 + width('$total ', _Face.bold, 30), 802, script.pay + .1, lift, _paper,
          duration: .26);
    }
    if (!script.savings || split) return;
    if (amounts) {
      line('birr', 706, script.keep + .04, end, _paper, x: math.min(394, after(_fmt(y.stayed))));
      note(script.comparison, 35, 802, script.keep + .24, end, _paper, duration: .32);
    } else {
      line('Some of it', 706, script.keep + .04, end, _paper);
      hiddenAmount(35, 802, script.keep + .24, end, _sun);
    }
    line('stayed with you.', 756, script.keep + .04, end, _paper);
  }

  void key() {
    for (final (i, entry) in art.legend.indexed) {
      final (n, v, x, w) = entry;
      final k = script.keys[i], q = script.pressAt(k), u = t - q + .09;
      final color = const [_green, _blueInk, Color(0xff97690a), _rasp, _ink][k.index];
      final size = step(u, 2.6, .5), turn = 1 - step(u, 2, .42);
      if (k == _Key.leaves || k == _Key.name) {
        final path = art.cached('keyLeaf', () => leaf(29, 12.7, .2, 7)..add(slit(29, .2, .5625)));
        put(0, path, color, (x - 8, 848), (24 + (k == _Key.name ? 34 : -34) * turn) * deg, size);
      } else if (k == _Key.quiet) {
        put(0, art.cached('keyDot', () => dot(3.6, 4)), color, (x, 835), 0, size);
      } else if (k == _Key.pay) {
        put(0, petals('keyPay', art.keyFlower), _yellow, (x, 834), -70 * turn * deg, size);
        final eye = step(u - .05, 2.6, .5);
        for (final (dx, dy) in const <P>[
          (0, 0),
          (2.6, -.8),
          (-2.1, -1.6),
          (.4, 2.6),
          (-1.9, 1.7),
          (1.6, -2.8)
        ]) {
          final seed = jsRound(dx * 9).toInt() + 30;
          put(1, art.cached(('keyEye', seed), () => dot(1.1, seed)), _ink,
              (x + dx * eye, 834 + dy * eye), 0, eye);
        }
      } else {
        final push = kick(t - q - .02, 1, .36, .06, .5), p = (x - 1.6 * push, 835 + 2.8 * push);
        put(
            0,
            _trim(art.cached('keyRing', () => openRing(13.5, 5, -.95, 10.4)), 0,
                _close((t - q + .24) / .24)),
            color,
            p,
            0,
            1,
            1,
            2);
        final a = 1 - _fall((t - q + .2) / .2);
        put(
            1,
            art.cached('keyBack', () => bead(4.9, 9)),
            color,
            _offset(p, math.cos(-.95) * 13.5 + 9 * a, math.sin(-.95) * 13.5 - 26 * a),
            0,
            spring(t - q + .3, .1, .12));
      }
      for (final label in [false, true]) {
        final z = bez(.22, 1.32, .36, 1)((u - (label ? .05 : 0)) / .3);
        if (z > 0) {
          text(label ? v : n, label ? x : x - 3, (label ? 908 : 882) + 11 * (1 - z),
              _fade(label ? _ink : color, z),
              face: label ? _Face.italic : _Face.bold,
              size: label ? 23 : 31,
              align: .5,
              max: label ? w : 90);
        }
      }
    }
    flush();
  }
}
