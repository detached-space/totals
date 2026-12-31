part of 'film.dart';

final _fall = bez(.62, 0, .86, .5), _close = bez(.45, .05, .45, 1);

typedef _Seat = ({P at, double scale});

// A ring belongs to the middle of its leaf. Only a second ring or the edge
// of the page can move it, and then by less than one radius.
List<_Seat> _seats(_Story s, bool coil) {
  final loans = s.script.loans;
  final order = List<int>.generate(loans.length, (i) => i)
    ..sort((a, b) => loans[b].birr.compareTo(loans[a].birr));
  final spots = List<_Seat>.filled(loans.length, (at: (0, 0), scale: 1));
  final used = <(P, double)>[];
  for (final i in order) {
    final d = s.days[loans[i].lentOn];
    final origin = d.tip(coiled: coil, k: coil ? .5 : .75);
    final radius = (d.len / 2 + 6.2) * (coil ? 1 : 1.42);
    final aim = coil ? d.coilSize : d.stemSize;
    var best = double.infinity;
    for (var j = 0; j <= 60; j++) {
      final distance = radius * aim * .14 * ((j + 11) ~/ 12);
      if (distance >= best) break;
      final p = _offset(
          origin, distance * math.cos(j * math.pi / 6), distance * math.sin(j * math.pi / 6));
      var room =
          math.min(math.min(p.$1, 540 - p.$1) - 5, math.min(p.$2 - 82, (coil ? 650 : 601) - p.$2));
      for (final (other, r) in used) {
        room = math.min(room, _dist(other, p) - r - 1);
      }
      final size = clamp(room / radius, aim * .45, aim);
      final cost = distance + (aim - size) * radius * 1.6 + math.max(0, size * radius - room) * 3;
      if (cost < best) {
        best = cost;
        spots[i] = (at: p, scale: size);
      }
    }
    final seat = spots[i];
    used.add((seat.at, radius * seat.scale));
  }
  // A run of adjacent loans can put a small ring under the rim of a large
  // one. Share the remaining overlap, without moving either leaf.
  double radius(int i) => (s.days[loans[i].lentOn].len / 2 + 6.2) * (coil ? 1 : 1.42);
  P center(int i) {
    final d = s.days[loans[i].lentOn];
    if (coil) return spots[i].at;
    final natural = _lerp(d.stem, d.tip(coiled: false, k: .5), 1.5);
    final base = d.tip(coiled: false, k: .75);
    return _offset(spots[i].at, natural.$1 - base.$1, natural.$2 - base.$2);
  }

  for (var i = 1; i < spots.length; i++) {
    for (var j = 0; j < i; j++) {
      final a = radius(i) * spots[i].scale, b = radius(j) * spots[j].scale;
      final p = center(i), q = center(j);
      final distance = _dist(p, q);
      if (a + b <= distance - 1) continue;
      final factor = math.max(.6, (distance - 1) / (a + b));
      for (final k in [i, j]) {
        final seat = spots[k];
        final size = math.min(seat.scale, math.max(.45, seat.scale * factor));
        spots[k] = (at: seat.at, scale: size);
      }
      final widest = math.max(radius(i) * spots[i].scale, radius(j) * spots[j].scale);
      if (distance < widest + 1) {
        final shift = (widest + 1 - distance) / 2;
        final angle = math.atan2(p.$2 - q.$2, p.$1 - q.$1);
        for (final k in [i, j]) {
          final seat = spots[k], v = k == i ? shift : -shift;
          spots[k] =
              (at: _offset(seat.at, math.cos(angle) * v, math.sin(angle) * v), scale: seat.scale);
        }
      }
    }
  }
  return spots;
}

class _Ring {
  _Ring(this.s, this.k, this.loan) : day = s.days[loan.lentOn] {
    final script = s.script;
    radius = r3(day.len / 2 + 6.2);
    lent = script.lentAt(k);
    back = script.beadAt(k);
    first = back == script.firstBack;
    last = loan.isBack && loan == script.loans.lastWhere((l) => l.isBack);
    key = script.pressAt(_Key.loan) + k * .014;
    home = s.home(day.month);
    gap = (math.cos(-.95) * radius, math.sin(-.95) * radius);
    standing = mid(script.back - .1);
    final end = _offset(standing, gap.$1 * 1.42 * startSeat.scale, gap.$2 * 1.42 * startSeat.scale);
    final start = first
        ? _offset(end, -52, -118)
        : s.days[loan.backOn ?? loan.lentOn].tip(coiled: false, k: .8);
    final dx = end.$1 - start.$1,
        top = math.min(start.$2, end.$2) - math.max(34, dx.abs() * .5 + 30);
    var a = first
        ? _offset(start, -3, 50)
        : dx.abs() < 24
            ? _offset(start, 44, -8)
            : (start.$1 + dx * .1, top);
    var b = first
        ? _offset(end, -38, -44)
        : dx.abs() < 24
            ? _offset(end, 44, -8)
            : (end.$1 - dx * .1, top);
    if (!first && k == 2) {
      a = _offset(a, 100, 0);
      b = _offset(b, 66, 0);
    }
    if (!first && k == 6) {
      a = _offset(a, -74, 0);
      b = _offset(b, -50, 0);
    }
    final samples = <P>[], lengths = [0.0];
    for (var i = 0; i <= 40; i++) {
      final t = i / 40, u = 1 - t;
      double at(double x, double y, double z, double w) =>
          u * u * u * x + 3 * u * u * t * y + 3 * u * t * t * z + t * t * t * w;
      final p = (at(start.$1, a.$1, b.$1, end.$1), at(start.$2, a.$2, b.$2, end.$2));
      if (i > 0) lengths.add(lengths.last + _dist(p, samples.last));
      samples.add(p);
    }
    final path = Shape()
      ..curves.add([start.$1, start.$2, a.$1, a.$2, b.$1, b.$2, end.$1, end.$2])
      ..closed.add(false);
    thread = Stroke(path, samples, lengths);
    final prev = thread.at(.95 * thread.length), len = math.max(.001, _dist(end, prev));
    vx = (end.$1 - prev.$1) / len;
    vy = (end.$2 - prev.$2) / len;
    spinSign = (math.cos(-.95) * vy - math.sin(-.95) * vx) < 0 ? -1 : 1;
    edge = s.crossing(_Page.last, day.tip(coiled: true, k: .5));
    change = script.income
        ? s.crossing(_Page.green, _offset(standing, radius * 1.42 * .7, 0))
        : double.infinity;
    shape = openRing(radius, k * 17 + 3, -.95, 10.4);
    final (x0, y0, x1, y1) = shape.tightBounds();
    pivot = ((x0 + x1) / 2, (y0 + y1) / 2);
    pearl = bead(5, k + 40);
    // A later loan on the same stem can make this ring swing again.
    for (var j = ((lent - .25) * 60).ceil(); j / 60 < script.back - .05; j++) {
      final t = j / 60;
      arrival.add((t, mid(t), size(t) * tight(t) * radius));
    }
  }
  final _Story s;
  final int k;
  final WrappedLoan loan;
  final arrival = <(double, P, double)>[];
  final Day day;
  late final double radius, lent, back, home, edge, change, key, vx, vy, spinSign;
  late final bool first, last;
  late final P standing, gap, pivot;
  late final Stroke thread;
  late final Shape shape, pearl;
  double get duration => first ? .42 : .5;
  double get go => r3(back - duration);
  _Seat get startSeat => s.standingLoans[k];
  _Seat get endSeat => s.woundLoans[k];
  P mid(double t) {
    final u = s01((t - home) / Month.db);
    final size = mix(day.stemSize, day.coilSize, u);
    final p = s.tip(day, t, .5, mix(1.5, 1, u) * size);
    final natural = _lerp(day.tip(coiled: false, k: .75), day.tip(coiled: true, k: .5), u);
    final seat = _lerp(startSeat.at, endSeat.at, u);
    return _offset(p, seat.$1 - natural.$1, seat.$2 - natural.$2);
  }

  double size(double t) => mix(1.42 * startSeat.scale, endSeat.scale, s01((t - home) / Month.db));
  double spin(double t) =>
      kick(t - back, spinSign * (first ? 14 : 13), .42, .07, .75) +
      kick(t - edge, k.isOdd ? -12 : 12, .38, .09, .75);
  double tight(double t) =>
      1 +
      kick(t - lent - .01, .08, .42, .06, .5) -
      kick(t - back, .09, .5, .05, .6) +
      .16 * bump(t - edge + .03, .1, .4) +
      .36 * bump(t - key + .04, .09, .34);
  double thick(double t) =>
      1.9 +
      1.6 * bump(t - back, .05, .4) +
      .7 * bump(t - lent, .05, .3) +
      bump(t - key + .04, .09, .34);
  P center(double t) {
    final push = kick(t - back, first ? 4 : 3.4, .36, .055, .7);
    return _offset(mid(t), vx * push, vy * push);
  }

  // The painted circle comes to rest as its stem lands. Its leaf can
  // still nod inside it when a mark in the legend is pressed.
  late final double landed = ((s.months[day.month].homeEnd + .02) * 60).ceil() / 60;
  late final P settled = center(landed);
  P inkCenter(double t) => t < landed ? center(t) : settled;

  P where(double t) {
    if (t < back) return thread.at(thread.length * _fall((t - go) / duration));
    final a = spin(t) * deg, r = size(t) * tight(t) * radius;
    return _offset(center(t), math.cos(a - .95) * r, math.sin(a - .95) * r);
  }

  P squash(double t) {
    final swell = last && s.script.income
        ? .8 * s01((t - s.script.green + .24) / .2) * (1 - s01((t - s.script.green - .03) / .2))
        : 0.0;
    final v = t < go + .1
        ? startSeat.scale * (first ? 1.42 : 1.42 * math.max(.001, spring(t - go + .12, .14, .14)))
        : size(t) * (1 + swell) * (1 + .5 * bump(t - key + .04, .09, .34));
    final st = t < back ? .26 * s01((t - go - duration * .3) / (duration * .7)) : 0.0;
    final sq = t >= back ? kick(t - back + .012, .4, .45, .035, .46) : 0.0;
    return (v * (1 + st - sq), v * (1 - st * .55 + sq * .85));
  }
}
