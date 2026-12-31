import 'dart:math' as math;
import 'dart:ui';

import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/motion.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

typedef _Mark = ({P p, double size, double turn, int color});

/// Measures transformed primitives before they are batched into canvas paths.
class Probe implements FilmProbe {
  Probe(this.film);
  final WrappedFilm film;
  final messages = <String, String>{};
  final counts = <String, int>{};
  final dots = <P>[], flowers = <(P, double)>[], rings = <(P, double)>[];
  final words = <(String, Rect)>[], ink = <(String, int, P, double)>[];
  final close = <int, ({P p, double scale, double size, String kind})>{};
  final previous = <(String, int), _Mark>{}, current = <(String, int), _Mark>{};
  final older = <(String, int), _Mark>{};
  double lastDt = 0;
  double t = 0, z = 1, dx = 0, dy = 0, turn = 0, dt = 0;
  int frames = 0;
  String scene = '';
  bool still = false, hasPage = false;
  void issue(String kind, String description) {
    counts[kind] = (counts[kind] ?? 0) + 1;
    messages.putIfAbsent(kind, () => '${t.toStringAsFixed(3)} $scene $description');
  }

  @override
  void camera(double scale, double x, double y, double degrees) {
    z = scale;
    dx = x;
    dy = y;
    turn = degrees * deg;
    if (!scale.isFinite || !x.isFinite || !y.isFinite || !degrees.isFinite) {
      issue('camera', 'nonfinite');
    }
  }

  P screen(P p) {
    final a = (p.$1 - 270) * z, b = (p.$2 - 480) * z;
    return (
      270 + dx + a * math.cos(turn) - b * math.sin(turn),
      480 + dy + a * math.sin(turn) + b * math.cos(turn)
    );
  }

  @override
  void mark(String kind, int i, P center, double angle, double length, double width, Color color) {
    if (!center.$1.isFinite ||
        !center.$2.isFinite ||
        !angle.isFinite ||
        !length.isFinite ||
        !width.isFinite) {
      issue('nonfinite', '$kind $i');
      return;
    }
    if (const {'small', 'giant', 'nearLeaf', 'nearDot'}.contains(kind)) {
      close[i] = (p: screen(center), scale: z, size: length * z, kind: kind);
      if (length * z < 1.2) issue('speck', '$kind $i $length at zoom $z');
      if (kind == 'nearLeaf' || kind == 'nearDot') return;
    }
    if (const {'blade', 'bud', 'dayDot', 'cut', 'quiet', 'clover', 'nodule', 'petal', 'root'}
        .contains(kind)) {
      if (length < 1.2) issue('speck', '$kind $i $length');
      if (still && kind == 'bud') issue('unplaced', '$kind $i');
    }
    if (length < .1) return;
    if (kind == 'page') {
      hasPage = length >= 1;
      return;
    }
    if (kind == 'waiting') dots.add(center);
    final groups = kind == 'flower'
        ? flowers
        : kind == 'ring'
            ? rings
            : null;
    if (groups != null) {
      groups.add((center, length));
    }
    final leaf = const {'leaf', 'example', 'blade', 'small', 'giant'}.contains(kind);
    final a = screen(center);
    final p = leaf
        ? (
            a.$1 + math.sin(angle + turn) * length * z * .5,
            a.$2 - math.cos(angle + turn) * length * z * .5
          )
        : a;
    final radius = z *
        (switch (kind) {
          'root' => width * .5,
          'petal' => width * .45,
          'nodule' || 'bud' || 'quiet' => length * .5,
          'cut' => width * .42,
          'clover' => width * .42,
          _ => leaf ? width * .45 : length
        });
    // The loan amounts cross pale stems and leaves in the approved film.
    if (radius > .6 && color.toARGB32() != 0xffdc6a8a) ink.add((kind, i, p, radius));
    if (still &&
        z < 1.12 &&
        (p.$1 - radius < 0 || p.$1 + radius > 540 || p.$2 - radius < 0 || p.$2 + radius > 960)) {
      issue('edge $kind', '$i $p ($radius)');
    }
    if (kind == 'opening' || kind == 'waiting') return;
    final key = (kind, i), old = previous[key];
    final c = color.toARGB32();
    current[key] = (p: center, size: length, turn: angle, color: c);
    if (old == null || dt > .017 || dt <= 0) return;
    final d = hypot(center.$1 - old.p.$1, center.$2 - old.p.$2);
    final prior = lastDt > 0 && lastDt < .017 ? older[key] : null;
    final kick = prior == null
        ? 0
        : hypot(center.$1 - 2 * old.p.$1 + prior.p.$1, center.$2 - 2 * old.p.$2 + prior.p.$2);
    final spin = prior == null
        ? 0
        : ((angle - 2 * old.turn + prior.turn + math.pi) % (math.pi * 2) - math.pi).abs();
    final delta = (length - old.size).abs();
    final aDiff = ((angle - old.turn + math.pi) % (math.pi * 2) - math.pi).abs();
    if ((d > 48 || d > 19 && kick > 17) && length > 1 && old.size > 1 && kind != 'ball') {
      issue('jump $kind', '$i $d');
    }
    // A petal of the clock begins under the eye, 42 from the centre.
    final isHidden = kind == 'petal' && scene == 'hour' && old.size < 42;
    if (delta > math.max(12, old.size * .48) && kind != 'ball' && !isHidden) {
      issue('size $kind', '$i ${old.size} to $length');
    }
    // A small leaf turns with the curl that takes it in or lets it go.
    final rolls = t > 18.9 && t < 23 && length < 15;
    if ((aDiff > 1.35 || aDiff > .56 && spin > (rolls ? .8 : .54)) &&
        length > 6 &&
        old.size > 6 &&
        kind != 'ball') {
      issue('turn $kind', '$i $aDiff');
    }
    if (old.color != c &&
        length > 3 &&
        kind != 'ball' &&
        !film.chapters.any((c) => t > c.start - .1 && t < c.start + .75) &&
        t > 16 &&
        t < 22) {
      issue('colour $kind', '$i ${old.color} to $c');
    }
  }

  @override
  void word(String v, Rect box, Color color) {
    if (!box.isFinite) issue('nonfinite', v);
    if (color.a < .55) return;
    if (box.left < -.1 || box.right > 540.1 || box.top < 0 || box.bottom > 960) {
      issue('word edge', '$v $box');
    }
    if (box.height > 14) words.add((v, box));
  }

  void frame(double time, Size size, {bool isStill = false, bool cover = false}) {
    hasPage = false;
    lastDt = dt;
    dt = time - t;
    t = time;
    still = isStill;
    scene = film.chapters.lastWhere((a) => a.start <= t).scene.name;
    close.clear();
    dots.clear();
    flowers.clear();
    rings.clear();
    ink.clear();
    words.clear();
    older
      ..clear()
      ..addAll(previous);
    previous
      ..clear()
      ..addAll(current);
    current.clear();
    camera(1, 0, 0, 0);
    final rec = PictureRecorder(), c = Canvas(rec);
    if (cover) {
      film.paintCover(c, size);
    } else {
      film.paint(c, size, t);
    }
    rec.endRecording().dispose();
    if (wrappedDrawCalls(film) < 2 ||
        ink.isEmpty && words.isEmpty && wrappedShapeCount(film) < 1 && !hasPage) {
      issue('empty', 'frame');
    }
    for (final (text, r) in words) {
      for (final (kind, i, p, radius) in ink) {
        final x = p.$1, y = p.$2;
        if (x + radius < r.left ||
            x - radius > r.right ||
            y + radius < r.top ||
            y - radius > r.bottom) {
          continue;
        }
        if (hypot(x - clamp(x, r.left, r.right), y - clamp(y, r.top, r.bottom)) < radius * .9) {
          issue('word $scene $kind', '$text $r $i $p $radius');
        }
      }
    }
    if (still &&
        const {
          'smallestDay',
          'categories',
          'places',
          'hour',
          'people',
          'shared',
          'accounts',
          'fees',
          'pay'
        }.contains(scene)) {
      final allowed = switch (scene) {
        'smallestDay' => const {'small', 'giant'},
        'categories' => const {'cut'},
        'shared' => const {'clover'},
        'accounts' => const {'root'},
        'fees' => const {'root', 'nodule'},
        'pay' || 'hour' => const {'petal'},
        _ => const {'blade'}
      };
      for (final mark in current.keys) {
        if (!allowed.contains(mark.$1)) issue('stray', mark.toString());
      }
    }
    if (still) {
      for (final (i, (word, box)) in words.indexed) {
        for (final (other, r) in words.take(i)) {
          // Adjacent pen strokes within one word can share the same
          // bounding box, especially a y and its preceding letter.
          if (word.length == 1 && other.length == 1 && (r.top - box.top).abs() < .1) continue;
          if (box.deflate(3).overlaps(r.deflate(3))) {
            issue('type collision', '$word $box $other $r');
          }
        }
      }
      // Rings can pass through one another as the months wind back up.
      // On paper a bead may touch an adjacent ring, but not hide its centre.
      for (final (i, (p, r)) in rings.indexed) {
        for (final (b, q) in rings.take(i)) {
          final d = hypot(p.$1 - b.$1, p.$2 - b.$2);
          if (d < math.max(q, r)) issue('ring centre', '$d < ${math.max(q, r)}');
        }
      }
    }
    final hero = current[('leaf', film.year.biggestDay!)];
    if (hero != null && hero.size > 25) {
      if (t >= 13 && t < 18.8 || still && scene == 'lastPage') {
        for (final e in current.entries) {
          if (e.key.$1 != 'leaf' && e.key.$1 != 'dot' ||
              e.key.$2 == film.year.biggestDay ||
              e.value.size < 1.3) {
            continue;
          }
          final x = e.value.p.$1 - hero.p.$1, y = e.value.p.$2 - hero.p.$2;
          final k = (x * math.sin(hero.turn) - y * math.cos(hero.turn)) / hero.size;
          final off =
              (x * math.cos(hero.turn) + y * math.sin(hero.turn) - .2 * k * k * hero.size).abs();
          // The original allows a foot 8.37 units inside the tapered blade
          // at rest, and 9.44 while the blade swings at 14.03 seconds.
          if (k <= .23 || k >= .82) continue;
          final cross = x * math.cos(hero.turn) + y * math.sin(hero.turn);
          final covered = e.key.$1 == 'dot'
              ? off < .11 * hero.size
              : const <P>[(.17, .19), (.32, .42), (.5, .5), (.68, .43), (.84, .28)].any((disc) {
                  final (u, w) = disc;
                  final distance = hypot((k - u) * hero.size, cross - .2 * u * u * hero.size);
                  return distance < (.4 * hero.size + 1.1) * w + 1.4 - (still ? 8.8 : 9.9);
                });
          if (covered) {
            issue('foot on peak', '${e.key} $k $off');
          }
        }
      }
      for (final p in dots) {
        final x = p.$1 - hero.p.$1, y = p.$2 - hero.p.$2;
        final k = (x * math.sin(hero.turn) - y * math.cos(hero.turn)) / hero.size;
        final off =
            (x * math.cos(hero.turn) + y * math.sin(hero.turn) - .2 * k * k * hero.size).abs();
        if (k > .22 && k < .84 && off < .13 * hero.size) issue('dot on peak', '$p $k');
      }
    }
    frames++;
  }
}
