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
  _Labels(this.type);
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
  final paper = <(_CutLeaf, P, double)>[];
  void dot(_CutLeaf owner, P p, double r) {
    reserve(Rect.fromCircle(center: Offset(p.$1, p.$2), radius: r));
    paper.add((owner, p, r));
  }

  // A note must point to this leaf, even with two much larger neighbours.
  bool clear(_CutLeaf owner, P a, P b) {
    final dx = b.$1 - a.$1, dy = b.$2 - a.$2, d = math.max(1, dx * dx + dy * dy);
    for (final (leaf, p, r) in paper) {
      if (leaf == owner) continue;
      final u = clamp(((p.$1 - a.$1) * dx + (p.$2 - a.$2) * dy) / d);
      if (_dist(p, _lerp(a, b, u)) < r + 3) return false;
    }
    return true;
  }

  // Search outward from the leaf, using the width of the actual label.
  // Even a very small leaf wedged between two large ones gets a margin note.
  P? place(_CutLeaf owner, String value, P here, double at) {
    P? fallback;
    (Rect, _Label)? nearest;
    for (final (em, maxWidth, reach) in const [
      (24.0, 176.0, 120),
      (21.0, 145.0, 164),
      (19.0, 121.0, 226),
      (18.0, 92.0, 360),
      (17.0, 70.0, 680)
    ]) {
      var label = value;
      var w = type.width(label, _Face.hand, em);
      final chars = value.runes.take(28).toList();
      while (w > maxWidth && chars.length > 1) {
        chars.removeLast();
        label = '${String.fromCharCodes(chars)}…';
        w = type.width(label, _Face.hand, em);
      }
      for (var radius = 6; radius <= reach; radius += 6) {
        for (var j = 0; j < radius; j++) {
          final (x, y) = _polar(here, _tau * j / radius, radius.toDouble());
          final box = Rect.fromCenter(center: Offset(x, y), width: w + 6, height: em + 3);
          if (box.left < 22 ||
              box.right > 518 ||
              box.top < 84 ||
              box.bottom > 636 ||
              blocked(box)) {
            continue;
          }
          final end = (clamp(here.$1, box.left, box.right), clamp(here.$2, box.top, box.bottom));
          final note = _Label(label, (box.left + 3, y + em * .28), em, false, _ink, at);
          if (!clear(owner, here, end)) {
            if (fallback == null || _dist(here, end) < _dist(here, fallback)) {
              fallback = end;
              nearest = (box, note);
            }
            continue;
          }
          labels.add(note);
          reserve(box.inflate(5));
          return end;
        }
      }
    }
    if (nearest != null) {
      labels.add(nearest.$2);
      reserve(nearest.$1.inflate(5));
    }
    return fallback;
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
