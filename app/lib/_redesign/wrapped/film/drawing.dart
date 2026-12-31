part of 'film.dart';

Path _path(Shape shape) {
  final p = Path();
  for (final (i, row) in shape.curves.indexed) {
    p.moveTo(row[0], row[1]);
    for (var j = 2; j < row.length; j += 6) {
      p.cubicTo(row[j], row[j + 1], row[j + 2], row[j + 3], row[j + 4], row[j + 5]);
    }
    if (shape.closed[i]) p.close();
  }
  return p;
}

Color _blend(Color a, Color b, double t) => t <= 0
    ? a
    : t >= 1
        ? b
        : Color.lerp(a, b, t)!;
Color _fade(Color a, double v) => v >= 1 ? a : a.withAlpha((255 * clamp(v)).round());

class _Art {
  _Art(this.s);
  final _Story s;
  final cache = <Object, Path>{};
  Object? behindKey;
  final crowns = <_Clover, Picture>{};
  final cloverWaves = <_CloverWave>[];
  Picture? backdrop;
  int backdropShapes = 0;
  final type = _Type();
  final tags = <_Order, List<_Label>>{};
  late final cutNames = inscriptions();
  Path path(Shape shape) => cache[shape] ??= _path(shape);
  Path cached(Object key, Shape Function() make) => cache[key] ??= _path(make());
  late final coil = path(s.coil.line);
  late final metric = coil.computeMetrics().first;
  late final dots = _Paths(s.opening.dots.length, (i) => _path(dot(s.opening.dots[i].r, i + 7)));
  late final leaves = _Paths(s.days.length, (i) {
    final d = s.days[i];
    return _path(d.quiet ? dot(2.46, i + 7) : d.shape());
  });
  late final examples = [
    for (final d in s.examples) _path(d.quiet ? dot(2.46, d.i + 7) : d.shape())
  ];
  late final waiting = _Paths(s.days.length, (i) => _path(dot(2.05, i + 7)));
  late final ground = () {
    final r = Rng(4);
    return _path(smooth([for (var i = 0; i <= 8; i++) (24 + i * 61.5, 600.9 + (r() - .5) * .9)],
        closed: false));
  }();
  late final amountCeiling = () {
    var limit = 600.0;
    for (final m in s.field.stems) {
      if (m.month == s.top) continue;
      limit = math.min(limit, m.base - m.h - 17);
    }
    return limit;
  }();
  late final dates = _dates(this);
  late final loanLabels = _labels(this);
  late final legend = _legend(this);
  late final keyFlower = adey(15, 3);
  late final badges = [
    for (final f in s.flowers)
      () {
        final p = Path();
        for (final (shape, o) in f.eye) {
          p.addPath(path(shape), Offset(o.$1, o.$2));
        }
        return p;
      }()
  ];
}

Path _trim(Path p, double from, double to, [PathMetric? metric]) {
  if (from <= 0 && to >= 1) return p;
  if (to - from <= .0005) return Path();
  final m = metric ?? p.computeMetrics().first;
  return m.extractPath(m.length * clamp(from), m.length * clamp(to));
}

// Native paths can be assembled during preloading as well as on each frame.
mixin _PathTransform {
  final matrix = Float64List(16)
    ..[10] = 1
    ..[15] = 1;

  void add(Path batch, Path path, P p, double angle, double x, double y, [P origin = (0, 0)]) {
    final co = math.cos(angle), si = math.sin(angle);
    matrix[0] = x * co;
    matrix[1] = x * si;
    matrix[4] = -y * si;
    matrix[5] = y * co;
    matrix[12] = p.$1 - matrix[0] * origin.$1 - matrix[4] * origin.$2;
    matrix[13] = p.$2 - matrix[1] * origin.$1 - matrix[5] * origin.$2;
    batch.addPath(path, Offset.zero, matrix4: matrix);
  }
}

class _Frame with _PathTransform {
  _Frame(this.art, this.canvas, this.t, this.amounts, this.cover, this.bounds,
      {this.signed = false});
  final _Art art;
  final Canvas canvas;
  final double t;
  final bool amounts, cover, signed;
  final Rect bounds;
  _Story get s => art.s;
  _Script get script => s.script;
  final paint = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  _Cut? cut;

  /// The film's own time: [t] can stand still while a page waits for the next.
  late double filmTime = t;
  (P, double)? lead;
  bool foreground = false, illustrationOnly = false;
  int calls = 0, shapes = 0;
  FilmProbe? probe;
  _Silhouette? largest;

  /// The months that are rolled up now. The curls are drawn on top, one after the other. A
  /// long end that is still being drawn in lies under all of them.
  Map<int, Curl> curls = const {};
  int? alone;
  static bool trails(Curl c) => c.stalk * c.length > 90 && c.k < 1;
  bool elsewhere(Day d) {
    if (curls.isEmpty) return false;
    final c = curls[d.month];
    final on = c != null && (!trails(c) || s.months[d.month].where(d, c.k) > c.stalk);
    return alone == null ? on : !on || d.month != alone;
  }

  void Function()? splitLeaf;
  void Function(String, List<double>)? onHeadline;
  final batches = List.generate(9, (_) => <(Color, double), Path>{});
  late final page = () {
    for (final k in s.pages.keys.toList().reversed) {
      if (s.pages[k]!.t0 <= t) return k;
    }
    return _Page.start;
  }();
  late final turning = !foreground && page != _Page.start && t < s.pages[page]!.t1;
  late final previous =
      page == _Page.start ? _Page.start : s.pageAt((270, 0), s.pages[page]!.t0 - .01);
  bool get newMonths =>
      cut?.scene == WrappedScene.loans && s.freshLoans && t < script.raspberry + 1.9;
  late final offsets = [for (final m in s.months) newMonths ? 0.0 : s.slide(m.m, t)];
  // The close camera looks down one month. Other stems have already
  // slid away and are standing still until the page turns.
  late final outside = probe == null && t >= _big && t < _blue && view.$1 > 1.1
      ? [
          for (final stem in s.field.stems)
            stem.month != s.focus &&
                ((stem.x + offsets[stem.month] - 270) * view.$1 + view.$2).abs() >
                    270 +
                        (stem.reach + 14) * view.$1 +
                        math.max(0.0, math.max(-bounds.left, bounds.right - 540))
        ]
      : null;
  late final view = newMonths ? (1.0, 0.0, 0.0, 0.0) : s.camera.state(t);
  late final cosine = math.cos(view.$4 * deg) * view.$1;
  late final sine = math.sin(view.$4 * deg) * view.$1;
  late final pageCenter = s.pages[page]!.mid(t);
  double pageRadius = 0;
  late final edge = () {
    final p = s.pages[page]!;
    final center = pageCenter, k = p.size(t);
    final limit = hypot(math.max((center.$1 - bounds.left).abs(), (center.$1 - bounds.right).abs()),
        math.max((center.$2 - bounds.top).abs(), (center.$2 - bounds.bottom).abs()));
    final scale = k + math.max(0.0, limit / 980 - 1) * _pow(k, 4);
    final path = Path();
    pageRadius = scale * p.radius;
    add(path, art.cached(page, p.blob), center, p.angle(t), scale, scale, p.origin);
    return path;
  }();
  _Page under(P p) {
    if (!turning) return page;
    final x = 270 + view.$2 + cosine * (p.$1 - 270) - sine * (p.$2 - 480);
    final y = 480 + view.$3 + sine * (p.$1 - 270) + cosine * (p.$2 - 480);
    final dx = x - pageCenter.$1, dy = y - pageCenter.$2, d = dx * dx + dy * dy;
    if (d < pageRadius * pageRadius * .83) return page;
    if (d > pageRadius * pageRadius * 1.21) return previous;
    return edge.contains(Offset(x, y)) ? page : previous;
  }

  bool onePage(List<P> points) {
    final inner = pageRadius * .89, outer = pageRadius * 1.12;
    var inside = true, outside = true;
    for (final p in points) {
      final x = 270 + view.$2 + cosine * (p.$1 - 270) - sine * (p.$2 - 480) - pageCenter.$1;
      final y = 480 + view.$3 + sine * (p.$1 - 270) + cosine * (p.$2 - 480) - pageCenter.$2;
      final d = x * x + y * y;
      if (d >= inner * inner) inside = false;
      if (d <= outer * outer) outside = false;
      if (!inside && !outside) return false;
    }
    return true;
  }

  void draw() {
    if (!foreground) canvas.drawColor((turning ? previous : page).color, BlendMode.src);
    calls++;
    if (turning) {
      drawPath(edge, page.color);
      final g = s.pages[page]!;
      probe?.mark(
          'page', page.index, g.mid(t), 0, g.size(t) * g.radius, g.size(t) * g.radius, page.color);
    }
    if (t < ((_hit * 60).floor() + .5) / 60) {
      before();
    } else {
      canvas.save();
      final (z, x, y, a) = view;
      // A landscape player can reveal neighbouring months that have
      // already slid off camera. Keep the close-ups on the intended stem.
      if (t >= _big && t < _blue + 1.25 && z > 1.01) {
        final room =
            math.max(0.0, math.max(-bounds.left, bounds.right - 540)) * (1 - s01((z - 1) / 2.9));
        canvas.clipRect(Rect.fromLTRB(-room, bounds.top, 540 + room, bounds.bottom));
      }
      probe?.camera(z, x, y, a);
      canvas.translate(270 + x, 480 + y);
      canvas.rotate(a * deg);
      canvas.scale(z);
      canvas.translate(-270, -480);
      ground();
      if (!foreground) name();
      if (t > _rolls && t < _big) {
        curls = {
          for (final m in s.months)
            if (m.pose(t) case final Curl curl) m.m: curl
        };
      }
      marks();
      stems();
      flush();
      for (final MapEntry(key: month, value: curl) in curls.entries) {
        alone = month;
        // Like a round piece of paper, so that a curl can pass in front of another one.
        put(0, art.cached('curl', () => dot(1, 4)), page.color, curl.middle, 0,
            (curl.radius + 5) * s01((.75 - curl.stalk) / .2));
        marks();
        stems();
        flush();
      }
      alone = null;
      rings();
      blooms();
      drops();
      flush();
      canvas.restore();
    }
    if (!illustrationOnly) words();
  }

  void drawPath(Path p, Color c, [double width = 0]) {
    if (c.a == 0) return;
    paint
      ..color = c
      ..style = width == 0 ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = width;
    canvas.drawPath(p, paint);
    calls++;
  }

  int lastLayer = -1;
  Color? lastColor;
  double lastWidth = 0;
  late Path lastPath;

  Path batch(int layer, Color color, [double width = 0]) {
    if (layer == lastLayer && color == lastColor && width == lastWidth) return lastPath;
    lastLayer = layer;
    lastColor = color;
    lastWidth = width;
    return lastPath = batches[layer].putIfAbsent((color, width), Path.new);
  }

  void put(int layer, Path path, Color color, P p,
      [double angle = 0, double x = 1, double? y, double width = 0]) {
    if (x < .003 || (y ?? x) < .003) return;
    shapes++;
    add(batch(layer, color, width), path, p, angle, x, y ?? x);
  }

  void flush() {
    lastLayer = -1;
    for (final layer in batches) {
      for (final entry in layer.entries) {
        drawPath(entry.value, entry.key.$1, entry.key.$2);
      }
      if (splitLeaf != null && identical(layer, batches[4])) {
        splitLeaf!();
        splitLeaf = null;
      }
      layer.clear();
    }
  }

  void before() {
    final o = s.opening;
    final at = o.position(math.min(t, o.stop));
    for (final q in o.dots) {
      if (t > o.start && q.p > at) break;
      final pose = o.pose(q, t, at);
      final (p, x, y) = lead == null ? pose : o.unwind(q, pose, lead!);
      probe?.mark('opening', q.i, p, 0, q.r * x, q.r * y, _paper);
      put(0, art.dots[q.i], _paper, p, 0, x, y);
    }
    if (t >= o.start) {
      final (p, a, x, y) = o.drop(t);
      probe?.mark('ball', 0, p, a, x, y, _paper);
      final ball = art.cached('ball', () => bead(1, 5));
      final path = Path();
      add(path, ball, (0, 0), t < o.stop ? (o.end - o.position(t)) * 2.2 : 0, 1, 1);
      put(0, path, _paper, p, a, x, y);
    }
    flush();
  }

  void name() {
    final w = s.writing;
    if (w == null || t < 33.3 || t >= script.raspberry + .46) return;
    if (t >= script.raspberry) {
      canvas.save();
      canvas.clipPath(Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(bounds)
        ..addPath(edge, Offset.zero));
    }
    for (final (i, stroke) in w.vine.strokes.indexed) {
      final (a, b) = w.pen[i];
      if (t <= a) break;
      put(0, _trim(art.path(stroke.shape), 0, w.ease((t - a) / (b - a))), _paper,
          (0, w.give(w.group(i), t)), 0, 1, 1, w.vine.penWidth);
    }
    flush();
    if (t >= script.raspberry) canvas.restore();
  }

  void drops() {
    if (s.reel.extended &&
        (cut == null
            ? s.reel.cuts.first.source == null
            : cut!.after != null && cut!.after!.source == null)) {
      return;
    }
    for (final e in s.pages.entries) {
      final p = e.key, g = e.value;
      if (p == _Page.paper || t < g.t0 - .34 || t >= g.t0) continue;
      final k = spring(t - g.t0 + .34, .22, .16) * (1 + .5 * s01((t - g.t0 + .12) / .12));
      P point;
      var radius = 8.0;
      if ((g.t0 - _blue).abs() < .05) {
        point = s.tip(s.big, t, .985, s.heroSize);
        radius = 3.2;
      } else if (s.writing != null && (g.t0 - script.raspberry).abs() < .05) {
        final i = script.paid[s.writing!.anchor],
            d = s.days[i],
            v = s.marks[i]!.pose(t),
            a = v.$2 * deg;
        final x = d.bend * d.len * v.$3, y = -d.len * v.$4;
        point = _offset(v.$1, x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a));
        radius = 10;
      } else if (script.lending && g.t0 == script.green) {
        continue;
      } else {
        point = s.camera.back(g.mid(t), t);
      }
      put(8, art.cached(('drop', p), () => bead(radius, p == _Page.rose ? 20 : 15)), p.color, point,
          0, k);
    }
  }

  void rings() {
    if (s.loans.isEmpty || t < s.loans.first.lent - .24) return;
    for (final l in s.loans) {
      if (t < l.lent - .24) continue;
      final hue = t >= l.edge - .5 / 60
          ? _rasp
          : t >= l.change - .5 / 60
              ? _Page.green.dim
              : _paper;
      final center = l.inkCenter(t), scale = l.size(t) * l.tight(t);
      final progress = _close((t - l.lent + .25) / .25);
      final ring = _trim(art.path(l.shape), 0, progress);
      final a = l.spin(t) * deg;
      final radius = scale * l.radius;
      if (progress > .03) probe?.mark('ring', l.k, center, a, radius, radius, hue);
      // The ring is a stroke over the day, including its moving leaf and stem.
      final pivot = l.pivot;
      add(batch(2, hue, l.thick(t) * scale), ring, _offset(center, pivot.$1, pivot.$2), a, scale,
          scale, pivot);
      shapes++;
      if (!l.loan.isBack || t < l.go - (l.first ? 0 : .12)) continue;
      if (t > l.go && t < l.back + .15) {
        final start = _fall((t - l.go - .15) / l.duration), end = _fall((t - l.go) / l.duration);
        put(3, _trim(art.path(l.thread.shape), start, end), _paper, (0, 0), 0, 1, 1, 2);
      }
      final (x, y) = l.squash(t);
      var color = hue;
      if (script.income && l.last && t < l.edge - .5 / 60) {
        final z = t - script.green;
        color = z < .05
            ? _blend(_paper, _green, (z + .22) / .16)
            : _blend(_green, _Page.green.dim, (z - .05) / .11);
      }
      put(4, art.path(l.pearl), color, l.where(t),
          math.atan2(l.vy, l.vx) * (1 - clamp(t - script.wrap)), x, y);
    }
    flush();
  }

  List<double> bloomSizes() {
    final flowers = s.flowers;
    final centers = [for (final f in flowers) f.point(t)];
    final sizes = [for (final f in flowers) f.size(t)];
    final radii = [for (final f in flowers) f.isOpen(t) ? sizes[f.k] * f.radius : 0.0];
    final factors = List<double>.filled(flowers.length, 1);
    for (var i = 1; i < flowers.length; i++) {
      if (radii[i] == 0) continue;
      for (var j = 0; j < i; j++) {
        if (radii[j] == 0) continue;
        // The nearest open petals in Small Marks have only 1.3 units to spare.
        final ratio = _dist(centers[i], centers[j]) / (radii[i] + radii[j]);
        if (ratio >= 1) continue;
        final limit = math.max(.6, ratio);
        factors[i] = math.min(factors[i], limit);
        factors[j] = math.min(factors[j], limit);
      }
    }
    return [for (final f in flowers) sizes[f.k] * factors[f.k]];
  }

  Path petals(Object key, List<(Shape, double)> parts, [double fan = 1]) =>
      art.cache.putIfAbsent(key, () {
        final path = Path();
        for (final (shape, angle) in parts) {
          add(path, art.path(shape), (0, 0), angle * deg * fan, 1, 1);
        }
        return path;
      });

  void blooms() {
    if (s.flowers.isEmpty || t < s.flowers.first.open) return;
    final sizes = bloomSizes();
    for (final f in s.flowers) {
      if (t < f.open) continue;
      final center = f.point(t),
          scale = sizes[f.k],
          turn = f.turn(t),
          finalPage = t >= f.edge - .5 / 60;
      final rim = finalPage ? _paper : _green;
      final closed = f.stay ? 0.0 : clamp((t - f.shut - .12) / .1);
      final hue = finalPage ? _yellow : _blend(_sun, _Page.green.dim, closed);
      probe?.mark('flower', f.k, center, turn * deg, scale * f.radius, scale * f.radius, hue);
      // Once the petals have settled the whole flower turns as one path.
      final isShut = !f.stay && t >= f.shut + .25 && t < f.edge;
      final isOpen = (t > f.open + 1.8 && (f.stay || t < f.shut)) || t > f.edge + 1.8;
      if (isShut || isOpen) {
        final p = petals((f, isShut), f.petals, isShut ? .34 : 1);
        put(1, p, hue, center, turn * deg, scale);
        put(2, p, rim, center, turn * deg, scale, scale,
            math.max(.025, (.8 * scale * 40).round() / 40));
      } else {
        for (final (path, a) in f.petals) {
          final k = scale * step(t - f.open - a.abs() / 180 * .045, 3, .5);
          if (k < .003) continue;
          final p = art.path(path), angle = (turn + f.angle(t, a)) * deg;
          put(1, p, hue, center, angle, k);
          put(2, p, rim, center, angle, k, k, math.max(.025, (.8 * k * 40).round() / 40));
        }
      }
      put(3, art.badges[f.k], finalPage ? _ink : _blend(_ink, _green, closed), center, turn * deg,
          scale * math.min(1, f.radius / 10) * step(t - f.open - .11, 2.8, .5));
    }
    flush();
  }
}
