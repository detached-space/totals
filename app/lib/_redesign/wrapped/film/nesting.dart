part of 'film.dart';

_Outline _outline(WrappedCategory item) {
  if (item.isRest) return _Outline.pad;
  final name = item.name.toLowerCase().trim();
  return switch (name) {
    'groceries' || 'ሸቀጣሸቀጥ' || 'pets' || 'የቤት እንስሳት' => _Outline.lobed,
    'rent' || 'ኪራይ' || 'education' || 'ትምህርት' || 'savings' || 'ቁጠባ' => _Outline.ovate,
    'eating outside' ||
    'eating out' ||
    'ውጭ መመገብ' ||
    'food & dining' ||
    'fitness' ||
    'እንቅስቃሴ' =>
      _Outline.wavy,
    'transport' || 'ትራንስፖርት' || 'travel' || 'ጉዞ' => _Outline.lance,
    'clothing' || 'ልብስ' || 'gifts given' || 'የተሰጡ ስጦታዎች' || 'beauty' || 'ውበት' => _Outline.heart,
    'other' || 'misc' || 'ሌላ' || 'gaming' || 'ጨዋታ' => _Outline.pad,
    'airtime' || 'የስልክ ካርድ' || 'entertainment' || 'መዝናኛ' || 'celebration' || 'በዓል' => _Outline.fan,
    'health' || 'ጤና' || 'medical' || 'ሕክምና' || 'subscriptions' || 'ምዝገባዎች' => _Outline.split,
    'fuel' || 'ነዳጅ' || 'utilities' || 'አገልግሎቶች' => _Outline.drop,
    _ => _Outline.values[
        name.runes.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff) % _Outline.values.length],
  };
}

Float64List _numbers(String data) =>
    Float64List.fromList(data.split(' ').map(double.parse).toList());

class _PaperCut {
  _PaperCut(this.width, this.mid, this.axis, this.area, String border, String slits, String circles)
      : circles = _numbers(circles) {
    void read(Shape shape, String data) {
      shape.curves.add(_numbers(data));
      shape.closed.add(true);
    }

    read(outline, border);
    if (slits.isNotEmpty) {
      for (final path in slits.split('|')) {
        read(cuts, path);
      }
    }
  }
  final double width, mid, axis, area;
  final Shape outline = Shape(), cuts = Shape();
  final Float64List circles;
}

typedef _SeatOfCut = (double, double, double, double);

// During a shake every collision uses the positions at the start of the
// step. Reject whole bounding boxes before visiting individual circles.
class _Tile {
  _Tile(this.cut, this.fraction) : world = Float64List(cut.circles.length);
  final _PaperCut cut;
  final Float64List world;
  final double fraction;
  double x = 0, y = 0, a = 0, l = 0, fx = 0, fy = 0, ft = 0;
  double left = 0, right = 0, top = 0, bottom = 0;

  double project() {
    final co = math.cos(a * deg) * l, si = math.sin(a * deg) * l;
    fx = (270 - x) * .0025;
    fy = (353 - y) * .0025;
    ft = 0;
    var worst = 0.0, x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
    final src = cut.circles, w = world, mass = l * l;
    for (var i = 0; i < src.length; i += 3) {
      final dx = src[i], dy = src[i + 1], r = src[i + 2] * l;
      final px = x + dx * co - dy * si, py = y + dx * si + dy * co;
      w[i] = px;
      w[i + 1] = py;
      w[i + 2] = r;
      x0 = math.min(x0, px - r);
      y0 = math.min(y0, py - r);
      x1 = math.max(x1, px + r);
      y1 = math.max(y1, py + r);
      if (px - r >= 24 && px + r <= 516 && py - r >= 96 && py + r <= 610) continue;
      final ox = math.max(0.0, 24 + r - px) - math.max(0.0, px + r - 516);
      final oy = math.max(0.0, 96 + r - py) - math.max(0.0, py + r - 610);
      fx += ox * .3;
      fy += oy * .3;
      ft += ((px - x) * oy - (py - y) * ox) / mass * 18;
      worst = math.max(worst, math.max(ox.abs(), oy.abs()));
    }
    left = x0;
    right = x1;
    top = y0;
    bottom = y1;
    return worst;
  }

  double clear(_Tile other) {
    if (left > other.right + 6 ||
        top > other.bottom + 6 ||
        right + 6 < other.left ||
        bottom + 6 < other.top) {
      return 0;
    }
    final u = world,
        v = other.world,
        ma = l * l,
        mb = other.l * other.l,
        wa = mb / (ma + mb),
        wb = ma / (ma + mb);
    var worst = 0.0;
    for (var i = 0; i < u.length; i += 3) {
      final ax = u[i], ay = u[i + 1], rr = u[i + 2] + 6;
      if (ax + rr < other.left ||
          ax - rr > other.right ||
          ay + rr < other.top ||
          ay - rr > other.bottom) {
        continue;
      }
      for (var j = 0; j < v.length; j += 3) {
        final bx = v[j], by = v[j + 1], dx = bx - ax, dy = by - ay, z = u[i + 2] + v[j + 2] + 6;
        final d2 = dx * dx + dy * dy;
        if (d2 >= z * z) continue;
        final d = d2 == 0 ? 1.0 : math.sqrt(d2),
            o = z - d,
            px = dx / d * o * .24,
            py = dy / d * o * .24;
        worst = math.max(worst, o);
        fx -= px * wa * 1.6;
        fy -= py * wa * 1.6;
        other.fx += px * wb * 1.6;
        other.fy += py * wb * 1.6;
        ft -= ((ax - x) * py - (ay - y) * px) / ma * 34;
        other.ft += ((bx - other.x) * py - (by - other.y) * px) / mb * 34;
      }
    }
    return worst;
  }

  void move() {
    final d = hypot(fx, fy), k = d > 10 ? 10 / d : 1.0;
    x += fx * k;
    y += fy * k;
    a += clamp(ft, -3.5, 3.5);
    final z = a >= -180 && a < 180 ? a : (a + 180) % 360 - 180, off = z.abs() - 90;
    if (off.abs() > 44) {
      a -= (z == 0 ? 1 : z.sign) * off.sign * math.min(2.5, (off.abs() - 44) * .3);
    }
  }
}

List<_SeatOfCut> _nest(List<WrappedCategory> items, {double initial = .2}) {
  final r = Rng(5), total = items.fold<double>(0, (s, q) => s + q.total);
  final tiles = [
    for (final item in items)
      _Tile(_cutouts[_outline(item)]!, math.max(.00004, item.total / math.max(.01, total)))
  ];
  var best = 0.0;
  List<_SeatOfCut> result = [];
  for (var t = 0; t < 90; t++) {
    for (var i = 0; i < tiles.length; i++) {
      final w = i / tiles.length * 2 * math.pi + t, q = tiles[i];
      q.x = 270 + (i == 0 ? (r() - .5) * 90 : math.cos(w) * (90 + r() * 110));
      q.y = 353 + (i == 0 ? (r() - .5) * 90 : math.sin(w) * (90 + r() * 120));
      q.a = (r() < .5 ? 90 : -90) + (r() - .5) * 80;
    }
    var fill = initial, stuck = 0;
    for (var g = 0; g < 80 && stuck < 4; g++) {
      for (final q in tiles) {
        q.l = math.sqrt(fill * 252888 * q.fraction / q.cut.area);
      }
      var worst = 9.0;
      for (var step = 0; step < 50 && worst > .55; step++) {
        worst = 0;
        for (var i = 0; i < tiles.length; i++) {
          worst = math.max(worst, tiles[i].project());
        }
        for (var i = 0; i < tiles.length; i++) {
          for (var j = i + 1; j < tiles.length; j++) {
            worst = math.max(worst, tiles[i].clear(tiles[j]));
          }
        }
        for (var i = 0; i < tiles.length; i++) {
          tiles[i].move();
        }
      }
      if (worst <= 1.6) {
        if (fill > best) {
          best = fill;
          result = [for (final q in tiles) (q.x, q.y, q.a, q.l)];
        }
        fill *= 1.035;
        stuck = 0;
      } else {
        stuck++;
        for (final q in tiles) {
          q.x += (r() - .5) * 10;
          q.y += (r() - .5) * 10;
          q.a += (r() - .5) * 8;
        }
      }
    }
  }
  // A single narrow blade can already exceed the page at 20% fill.
  if (result.isEmpty && initial > .04) return _nest(items, initial: .035);
  return result;
}

@visibleForTesting
List<(double, double, double, double)> wrappedNesting(List<WrappedCategory> categories) =>
    _nest(categories);
