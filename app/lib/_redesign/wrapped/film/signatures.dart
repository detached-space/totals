part of 'film.dart';

class _Signature extends _Order {
  _Signature(this.person, this.row, this.size, this.baseline, this.lines, this.textEnd,
      List<_Sprout> leaves) {
    var pen = textEnd == null ? 0.0 : lines.last.work.last * 1.48;
    for (final q in lines) {
      q.from = pen;
      pen = q.to;
    }
    final days = person.paid.keys.toList();
    for (final (i, o) in leaves.indexed) {
      final length = o.length;
      blades.add(_SignatureLeaf(days[i], o.foot, o.turn + math.pi / 2, length, -o.side * .2,
          i * 7 + row + 7, row, 1 + row + (o.line.from + o.line.work[o.index]) / pen));
    }
  }
  late final ink = () {
    final shape = Shape();
    for (final q in lines) {
      shape.add(q.path);
    }
    return shape;
  }();
  final WrappedPerson person;
  final int row;
  final double size, baseline;
  final List<_PenLine> lines;
  final double? textEnd;
  double get width => 3.05 * math.sqrt(size / 102);
  P get start => textEnd != null ? (34, baseline) : lines.first.points.first;
  P get end => lines.last.points.last;
}

class _SignatureLeaf extends _Blade {
  _SignatureLeaf(int day, P p, double turn, double len, double bend, int seed, int row, double land)
      : super(day, p, turn, len, len * .41 + 1, bend, _paper, seed: seed, group: row, land: land);
  @override
  Shape shape() => length > 9 ? super.shape() : leaf(length, width, bend, seed);
}

List<_Signature> _signatures(List<WrappedPerson> people) {
  final rows = <_Signature>[];
  var y = 190.0;
  for (final (k, p) in people.indexed) {
    y += const [0, 97, 96, 95, 94][k] + (k == 0 ? 0 : (5 - people.length) * 26);
    final size =
        math.min(const [108.0, 97, 89, 82, 77][k].toDouble(), rows.lastOrNull?.size ?? 108.0);
    rows.add(_sign(p, k, y, size));
  }
  return rows;
}

_Signature _sign(WrappedPerson p, int row, double y, double size) {
  final x = row == 0 ? 35.0 : 34.0;
  final letters = p.name.runes.toList(), count = p.paid.length;
  final script =
      letters.isNotEmpty && letters.every(_decorous.containsKey) && p.name.trim().isNotEmpty;
  final knots = <List<P>>[];
  var width = 0.0;
  if (script) {
    for (final rune in letters) {
      final (advance, data) = _decorous[rune]!;
      if (data.isNotEmpty) {
        for (final stroke in data.split('|')) {
          final a = _numbers(stroke);
          knots.add([for (var j = 0; j < a.length; j += 2) (width + a[j], -a[j + 1])]);
        }
      }
      width += advance;
    }
  }
  final cap = ((row == 0 ? 11.6 : 9.6) * width / 1000).round();
  final want = count <= cap + 2 ? count : cap;
  final co = math.cos(-1.6 * deg), si = math.sin(-1.6 * deg);
  final maxX = knots.expand((v) => v).fold<double>(0, (w, p) => math.max(w, p.$1 * co - p.$2 * si));
  double need(int n) => n <= 2 ? 0 : n * (n > 34 ? 5.2 : 6.1) * size / 102;
  while (true) {
    final limit = size < 46, t = size / 102;
    final r = Rng(11 + row), lines = <_PenLine>[], leaves = <_Sprout>[];
    final reserve = math.min(256.0, need(count - want));
    final maxLetter = 498 - x - 46 * t;
    if (!limit && maxX * size / 1000 > maxLetter + 7) {
      size *= .975;
      continue;
    }
    final sx = limit ? math.min(1.0, (maxLetter - reserve) / math.max(1, maxX * size / 1000)) : 1.0;
    P map(P a) => (
          x + (a.$1 * co - a.$2 * si) * size * sx / 1000,
          y + (a.$1 * si * sx + a.$2 * co) * size / 1000
        );
    P end;
    double? textEnd;
    if (knots.isNotEmpty) {
      end = knots.map((v) => map(v.last)).reduce((a, b) => a.$1 > b.$1 ? a : b);
      if (!limit && (end.$1 + 47 * t > 512 || need(count - want) > 498 - end.$1 - 40 * t)) {
        size *= .975;
        continue;
      }
      for (final stroke in knots) {
        lines.add(_PenLine(stroke.map(map).toList()));
      }
      leaves.addAll(_onLetters(lines, want, size, r, (x, y)));
    } else {
      // The app font owns non-Latin scripts. Its measured ink is fitted
      // to this slot, with the vine extending from the last character.
      final w = letters.length * size * .56;
      if (!limit && w > maxLetter - reserve) {
        size *= .975;
        continue;
      }
      textEnd = x + math.min(w, maxLetter - reserve);
      end = (textEnd - 3, y - 4);
    }
    final left = count - leaves.length, room = 498 - end.$1 - 46 * t;
    if (!limit && left > 2 && need(left) > room + 6 * t) {
      size *= .975;
      continue;
    }
    final length = math.min(need(left), math.max(0.0, room));
    lines.add(_flourish(end, left, size, length, leaves, r));
    return _Signature(p, row, size, y, lines, textEnd, leaves);
  }
}
