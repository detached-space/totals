part of 'film.dart';

// Fit the writing against the actual cut paper, including the tip and
// both shoulders of a leaf. Font measurements happen on the UI isolate.
class _Label {
  const _Label(this.text, this.p, this.size, this.bold, this.ink, this.at);
  final String text;
  final P p;
  final double size, at;
  final bool bold;
  final Color ink;
}

class _Labels {
  _Labels(this.type, _Order order) {
    for (final b in order.blades) {
      for (final (u, w) in _profile) {
        dot(b.point(u), b.width * w + 2.2);
      }
    }
  }
  final _Type type;
  // Only test obstacles in the strips that the proposed label touches.
  final strips = List.generate(21, (_) => <Rect>[]);
  int strip(double y) => (y ~/ 32).clamp(0, strips.length - 1);
  void reserve(Rect box) {
    final end = strip(box.bottom);
    for (var i = strip(box.top); i <= end; i++) {
      strips[i].add(box);
    }
  }

  bool blocked(Rect box) {
    final end = strip(box.bottom);
    for (var i = strip(box.top); i <= end; i++) {
      for (final obstacle in strips[i]) {
        if (box.overlaps(obstacle)) return true;
      }
    }
    return false;
  }

  final labels = <_Label>[];
  void dot(P p, double r) => reserve(Rect.fromCircle(center: Offset(p.$1, p.$2), radius: r));

  bool place(String value, P preferred, Color ink, double at,
      {bool bold = false,
      double size = 29,
      double max = 202,
      double reach = 92,
      bool required = true}) {
    final face = bold ? _Face.bold : _Face.hand;
    final w = type.width(value, face, size);
    for (final factor in [1.0, .92, .8, .7]) {
      final em = size * factor;
      var label = value;
      var width = w * factor;
      if (width > max) {
        if (factor > .8) continue;
        var letters = value.runes.toList();
        while (letters.length > 1 && width > max) {
          letters.removeLast();
          label = '${String.fromCharCodes(letters)}…';
          width = type.width(label, face, em);
        }
      }
      final x0 = clamp(preferred.$1, 27, 512 - width), y0 = clamp(preferred.$2, 93 + em * .7, 616);
      for (var radius = 0; radius <= reach; radius += 6) {
        final samples = math.max(1, radius);
        for (var i = 0; i < samples; i++) {
          final (x, y) = _polar((x0, y0), i * 2 * math.pi / samples, radius.toDouble());
          final box = Rect.fromLTRB(x - 2, y - .77 * em, x + width + 2, y + .21 * em);
          if (box.left < 22 || box.right > 518 || box.top < 84 || box.bottom > 629) continue;
          if (blocked(box)) continue;
          labels.add(_Label(label, (x, y), em, bold, ink, at));
          reserve(box.inflate(5));
          return true;
        }
      }
    }
    if (required && reach < 180) {
      return place(value, preferred, ink, at,
          bold: bold, size: size * .84, max: math.min(max, 126), reach: 186, required: false);
    }
    return false;
  }
}

extension _WriteLabels on _Frame {
  // Align the ink edges of a handwritten count with the two lines of type.
  void withCount(
      String before, String count, String after, double y, double start, double end, Color ink,
      {double? changed, bool handwritten = true, Color? accent}) {
    final font = handwritten ? _Face.bold : _Face.fell;
    final em = handwritten ? 57.0 : 46.0;
    final ls = handwritten ? 0.0 : -.012;
    double right(String v) =>
        width(v, _Face.fell, 46, -.012) - type.bearing(v, 46, right: true, hand: false);
    final x = 34 + right(before) + 13 - type.bearing(count, em, hand: handwritten);
    final w = width(count, font, em, ls);
    final z = x +
        w -
        type.bearing(count, em, right: true, hand: handwritten) +
        13 -
        type.bearing(after, 46, hand: false);
    final k = math.min(1.0, 475 / (z - 34 + right(after)));
    line(before, y, start, end, ink, size: 46 * k);
    final offset = 34 + (x - 34) * k;
    if (changed != null) {
      number(count, offset, y + (handwritten ? 1 : 0), changed, end, accent ?? ink,
          face: font, size: em * k, align: 0);
    } else {
      line(count, y + (handwritten ? 1 : 0), start + .05, end, accent ?? ink,
          x: offset, size: em * k, face: font);
    }
    line(after, y, start + .1, end, ink, x: 34 + (z - 34) * k, size: 46 * k);
  }

  void writeLabels(_Cut c, List<_Label> labels) {
    for (final l in labels) {
      note(l.text, l.p.$1, l.p.$2, c.start + _bt(l.at), c.end - .26, l.ink,
          size: l.size, bold: l.bold, max: 490, duration: .31);
    }
  }
}
