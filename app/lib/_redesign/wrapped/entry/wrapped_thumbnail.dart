import 'dart:math' as math;
import 'dart:ui';

import '../data/wrapped_year.dart';
import '../film/ink.dart';
import '../film/plant.dart';
import '../look/paper.dart';

const thumbnailSize = 432;
const _sliceMicros = 1500;

// Only the resting marks are needed here. Leave the springs, camera, lettering
// and full-size artwork for the introduction.
Future<Image> wrappedThumbnail(WrappedYear year,
    {bool showIncome = true}) async {
  final slice = Stopwatch()..start();
  Future<void> yieldToHome() async {
    await Future<void>.delayed(Duration.zero);
    slice.reset();
  }

  // No camera moves or monthly stems in the thumbnail. At this resolution,
  // 1024 samples put the curve within a fraction of a pixel of the full coil.
  final coil = Coil(count: year.days.length, samples: 1024);
  if (slice.elapsedMicroseconds >= _sliceMicros) await yieldToHome();
  final days = <Day>[
    for (final (i, d) in year.days.indexed)
      Day(i, 0, d.date.day, d.spent ?? 0,
          quiet: (d.spent ?? 0) == 0, big: i == year.biggestDay)
  ];
  final leaves = days.where((d) => !d.quiet).toList()
    ..sort((a, b) => a.spent.compareTo(b.spent));
  // Sample the film's length scale by decile, with a separate upper tail.
  const lengths = [
    3.6,
    9.2,
    11.4,
    13.2,
    14.8,
    16.4,
    18.1,
    19.6,
    20.9,
    23.6,
    30.3
  ];
  for (var i = 0; i < leaves.length;) {
    var end = i + 1;
    while (end < leaves.length && leaves[end].spent == leaves[i].spent) {
      end++;
    }
    final rank = (i + end - 1) * 5 / math.max(1, leaves.length - 1);
    final index = math.min(9, rank.floor());
    final len = rank == 10
        ? maxLeaf
        : lerpDouble(lengths[index], lengths[index + 1], rank - index)!;
    for (; i < end; i++) {
      leaves[i].len = len;
    }
  }
  if (slice.elapsedMicroseconds >= _sliceMicros) await yieldToHome();
  place(days, coil);
  if (slice.elapsedMicroseconds >= _sliceMicros) await yieldToHome();
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(Paper.cream, BlendMode.src)
    ..scale(thumbnailSize / 540)
    ..translate(0, -84);
  final stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.7
    ..color = Paper.green;
  final fill = Paint();
  canvas.drawPath(_path(coil.line), stroke);
  for (final day in days) {
    final at = Offset(day.coil.$1, day.coil.$2);
    if (day.quiet) {
      final known = year.days[day.i].isKnown;
      canvas.drawCircle(at, known ? 2.5 : 1.7,
          fill..color = known ? Paper.ink : const Color(0xffa5bda4));
    }
  }
  for (final day in leaves) {
    if (slice.elapsedMicroseconds >= _sliceMicros) await yieldToHome();
    canvas.save();
    canvas.translate(day.coil.$1, day.coil.$2);
    canvas.rotate(day.rotCoil);
    final shape = _path(day.shape());
    if (day.len > 30) canvas.drawPath(shape, stroke..color = Paper.cream);
    fill.color = year.person?.paid.containsKey(day.i) == true
        ? const Color(0xff2449b8)
        : Paper.green;
    canvas.drawPath(shape, fill);
    canvas.restore();
  }
  if (year.loans.length >= 2 && year.loansBack > 0) {
    const raspberry = Color(0xffc7305c);
    for (final loan in year.loans) {
      if (slice.elapsedMicroseconds >= _sliceMicros) await yieldToHome();
      final day = days[loan.lentOn];
      final (x, y) = day.tip(coiled: true, k: .5);
      final radius = day.len / 2 + 6;
      canvas.drawArc(Rect.fromCircle(center: Offset(x, y), radius: radius), .25,
          2 * math.pi - .5, false, stroke..color = raspberry);
      if (loan.isBack) {
        canvas.drawCircle(Offset(x + radius, y), 3, fill..color = raspberry);
      }
    }
  }
  final peaks = <int, int>{};
  if (showIncome && year.paydays.isEmpty) {
    for (final (i, day) in year.days.indexed) {
      final month = day.date.month;
      final best = peaks[month];
      if (day.cameIn > (best == null ? 0 : year.days[best].cameIn)) {
        peaks[month] = i;
      }
    }
  }
  final flowers = year.paydays.isEmpty ? peaks.values : year.paydays;
  for (final i in showIncome ? flowers : const <int>[]) {
    if (slice.elapsedMicroseconds >= _sliceMicros) await yieldToHome();
    final day = days[i];
    final base = Offset(day.coil.$1, day.coil.$2);
    final center = base +
        Offset.fromDirection(
            coil.angle(day.onCoil) - day.sideCoil * math.pi / 2, 20);
    canvas.drawLine(base, center, stroke..color = Paper.green);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    for (final (petal, angle) in adey(12, i)) {
      canvas.save();
      canvas.rotate(angle * math.pi / 180);
      canvas.drawPath(_path(petal), fill..color = const Color(0xfff2ae00));
      canvas.restore();
    }
    canvas.drawCircle(Offset.zero, 2.8, fill..color = Paper.ink);
    canvas.restore();
  }
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(thumbnailSize, thumbnailSize);
  } finally {
    picture.dispose();
  }
}

Path _path(Shape shape) {
  final path = Path();
  for (final (i, row) in shape.curves.indexed) {
    path.moveTo(row[0], row[1]);
    for (var j = 2; j < row.length; j += 6) {
      path.cubicTo(
          row[j], row[j + 1], row[j + 2], row[j + 3], row[j + 4], row[j + 5]);
    }
    if (shape.closed[i]) path.close();
  }
  return path;
}
