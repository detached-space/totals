import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/widgets.dart' show EdgeInsets;
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import '../support/odd_years.dart';
import 'shots_test.dart' show loadFonts;
import 'households.dart';
import 'audit_sizes.dart';

class _Local extends HttpOverrides {}

final dir = Platform.environment['FILM_REVIEW'];
Future<void> save(WrappedFilm film, String file, double t,
    {bool cover = false, Size size = const Size(540, 960)}) async {
  final rec = PictureRecorder(), canvas = Canvas(rec);
  if (cover) {
    film.paintCover(canvas, size);
  } else {
    film.paint(canvas, size, t);
  }
  final p = rec.endRecording();
  final image = await p.toImage(size.width.round(), size.height.round());
  final bytes = await image.toByteData(format: ImageByteFormat.png);
  File('$dir/$file.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  image.dispose();
  p.dispose();
}

Future<void> timing(WrappedFilm f) async {
  void frame(double t, List<int>? times) {
    final rec = PictureRecorder(), c = Canvas(rec);
    final tick = Stopwatch()..start();
    f.paint(c, const Size(540, 960), t);
    tick.stop();
    times?.add(tick.elapsedMicroseconds);
    rec.endRecording().dispose();
  }

  final log = StringBuffer();
  for (var i = 0; i < 3498; i += 4) {
    frame(i / 60, null);
  }
  for (var trial = 0; trial < 3; trial++) {
    final times = <int>[], shapes = <int>[], calls = <int>[];
    for (var i = 0; i < 3498; i++) {
      frame(i / 60, times);
      shapes.add(wrappedShapeCount(f));
      calls.add(wrappedDrawCalls(f));
    }
    String report(List<int> a) {
      final b = [...a]..sort();
      return '${b[b.length ~/ 2]} / ${b[(b.length * .99).floor()]} / ${b.last} @ ${a.indexOf(b.last) / 60}';
    }

    log.writeln('us ${report(times)}, shapes ${report(shapes)}, draws ${report(calls)}');
  }
  final info = await dev.Service.getInfo();
  if (info.serverUri != null) {
    final client = _Local().createHttpClient(null);
    Future<Map<String, dynamic>> sample(bool reset) async {
      final uri = info.serverUri!.resolve(
          'getAllocationProfile?isolateId=${dev.Service.getIsolateId(Isolate.current)}${reset ? '&reset=true' : ''}');
      final res = await (await client.getUrl(uri)).close();
      if (reset) {
        await res.drain<void>();
        return {};
      }
      final data = jsonDecode(await res.transform(utf8.decoder).join());
      if (data['error'] != null) throw StateError(data['error'].toString());
      return data['result'];
    }

    File('$dir/timing.txt').writeAsStringSync(log.toString());
    for (final t in [-1.0, 1.5, 13.1, 24.9, 30.45, 35.6, 41.4, 49.6, 53.0, 58.0]) {
      await sample(true);
      for (var j = 0; j < 240; j++) {
        if (t >= 0) frame(t, null);
      }
      final profile = await sample(false);
      final list = List<Map<String, dynamic>>.from(profile['members']);
      var count = 0, bytes = 0;
      for (final entry in list) {
        count += entry['instancesAccumulated'] as int;
        bytes += entry['accumulatedSize'] as int;
      }
      list.sort((a, b) => b['instancesAccumulated'].compareTo(a['instancesAccumulated']));
      log.writeln(
          '$t s, ${count ~/ 240} allocations, ${bytes ~/ 240} B, ${wrappedShapeCount(f)} shapes. ${list.take(6).map((x) => "${x['class']['name']} ${x['instancesAccumulated'] ~/ 240}").join(", ")}');
    }
    client.close();
  }
  File('$dir/timing.txt').writeAsStringSync(log.toString());
}

Future<WrappedFilm> make(WrappedYear y) async =>
    (await prepareWrappedFilm(y)).film(const WrappedFilmOptions());

void main() {
  if (dir == null) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Review', () async {
    await loadFonts();
    Directory(dir!).createSync(recursive: true);
    final year = sampleYear(), odd = oddYears();
    switch (Platform.environment['FILM_PAGES']) {
      case 'sample':
        final film = await make(year);
        for (var i = 0; i < 117; i++) {
          await save(film, 'sample-$i', i / 2);
        }
        await save(film, 'cover-full', film.seconds, cover: true);
        for (final (key, y) in [('sparse', odd['20 leaves']!), ('short', household(39))]) {
          final film = await make(y);
          await save(film, 'cover-$key', film.seconds, cover: true);
        }
        return;
      case 'people':
        for (var i = 0; i < 6; i++) {
          final film = await make(household(i * 8 + 7));
          for (final (j, t) in <double>[24.9, 28.6, 35.6, 41, 46, 49.8, 52, 58].indexed) {
            await save(film, 'family-$i-$j', t);
          }
        }
        return;
      case 'names':
        final report = StringBuffer();
        Future<void> photo(WrappedYear y, String file) async {
          final f = await make(y), layout = wrappedLayout(f), vine = layout.nameVine!;
          final leaves = layout.nameLeaves, name = y.person!.name;
          final sizes = leaves.map((b) => b.len * 114 / vine.xHeight).toList()..sort();
          final counts = List.filled(name == 'Hana' ? 5 : name.length, 0);
          for (final b in leaves) {
            counts[vine.letters[vine.on(b.l)]]++;
          }
          report.writeln('$file h ${vine.xHeight.toStringAsFixed(1)} '
              'normal lengths ${sizes.first.toStringAsFixed(1)} ${sizes[sizes.length ~/ 2].toStringAsFixed(1)} '
              '${sizes.last.toStringAsFixed(1)} $counts sides ${leaves.where((b) => b.side < 0).length}');
          File('$dir/names.txt').writeAsStringSync(report.toString());
          await save(f, file, 35.8);
        }
        for (final name in [
          'Hana',
          'Abebe',
          'Eyob',
          'Tigist',
          'Kidus',
          'Bethlehem',
          'Yordanos',
          'Bekele',
          'Meron',
          'Selam',
          'Wondemagegnehu'
        ]) {
          final y = WrappedYear(
              year: year.year,
              days: year.days,
              person: WrappedPerson(name: name, paid: year.person!.paid));
          await photo(y, name);
        }
        for (final n in [8, 90]) {
          final y = odd['$n days']!;
          await photo(
              WrappedYear(
                  year: y.year,
                  days: y.days,
                  person: WrappedPerson(name: 'Dawit', paid: y.person!.paid)),
              'Dawit-$n');
        }
        return;
    }
    final f = await make(year);
    if (Platform.environment.containsKey('FILM_TIMING')) {
      await timing(f);
      return;
    }
    final january = await make(odd['quiet January 1']!);
    final giant = await make(odd['600000']!);
    final two = await make(odd['2 loans']!);
    final first = await make(odd['biggest in first week']!);
    final plain = await make(odd['none']!);
    final name = await make(WrappedYear(
        year: year.year,
        days: year.days,
        person: WrappedPerson(name: 'Tigist', paid: year.person!.paid)));
    for (final (i, (film, t)) in [
      (name, 35.8),
      (f, 35.8),
      (january, 24.9),
      (giant, 24.9),
      (january, 13.08),
      (first, 13.08),
      (january, 52.1),
      (two, 41.4),
      (plain, plain.seconds),
      (giant, 41.4)
    ].indexed) {
      await save(film, 'fix-$i', t);
    }
    await save(f, 'sample-dates', 24.9);
    await save(f, 'sample-loans', 41.4);
    await save(f, 'full', f.seconds, cover: true);
    final sparse = await make(odd['20 leaves']!);
    await save(sparse, 'sparse', sparse.seconds, cover: true);
    for (final n in [...people, 'Hana', 'Wondemagegnehu']) {
      final y = WrappedYear(
          year: year.year,
          days: year.days,
          person: WrappedPerson(name: n, paid: year.person!.paid));
      await save(await make(y), n, 35.8);
    }
    for (var i = 753; i < 816; i += 2) {
      await save(january, 'drop-$i', i / 60, size: const Size(306, 544));
    }
    await save(january, 'drop-816', 13.6, size: const Size(306, 544));
    final plan = await prepareWrappedFilm(household(31));
    for (final (i, size) in sizes.indexed) {
      final film = plan.film(WrappedFilmOptions(
          showAmounts: i.isEven, insets: EdgeInsets.only(top: 60 + 10.0 * (i % 4))));
      for (final c in film.chapters) {
        await save(film, 'still-$i-${c.scene.index}', c.stillAt, size: size);
      }
    }
    for (final i in [21, 37, 51, 7]) {
      final film = await make(household(i));
      final ch = film.chapters
          .firstWhere((c) => c.scene == (i == 51 ? WrappedScene.loans : WrappedScene.income));
      for (var j = 0; j < 12; j++) {
        await save(film, 'cut-$i-$j', ch.start + (i == 51 ? 5 : 1) + j * .09,
            size: const Size(252, 448));
      }
    }
  }, timeout: const Timeout(Duration(minutes: 6)));
}
