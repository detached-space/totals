import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart' show EdgeInsets;
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import 'audit_sizes.dart';
import 'households.dart';
import 'probe.dart';
import 'review_test.dart' show save;
import 'shots_test.dart' show loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = Platform.environment['FILM_REVIEW'];
  if (dir == null) return;
  test('Paint the 64 households', () async {
    await loadFonts();
    Directory(dir).createSync(recursive: true);
    final file = File('$dir/audit.txt')..writeAsStringSync('');
    final start = int.parse(Platform.environment['FIRST'] ?? '0'),
        end = int.parse(Platform.environment['LAST'] ?? '64');
    final failures = <String>[];
    final stride = int.parse(Platform.environment['FILM_FRAME_STEP'] ?? '1');
    expect(stride, greaterThan(0));
    for (var i = start; i < end; i++) {
      final y = household(i);
      final plan = await prepareWrappedFilm(y);
      final film = plan.film(WrappedFilmOptions(
          showAmounts: i % 5 != 2, insets: EdgeInsets.only(top: 60 + 10.0 * (i % 4))));
      final probe = Probe(film);
      wrappedObserve(film, probe);
      for (var j = 0; j / 60 < film.seconds; j += stride) {
        final t = j / 60;
        probe.frame(t, sizes[i % sizes.length]);
      }
      for (final ch in film.chapters) {
        probe.frame(ch.stillAt, sizes[i % sizes.length], isStill: true);
      }
      probe.frame(film.seconds, sizes[i % sizes.length], isStill: true, cover: true);
      file.writeAsStringSync('$i ${probe.frames} ${probe.counts} ${probe.messages}\n',
          mode: FileMode.append);
      if (probe.counts.isNotEmpty) failures.add('$i ${probe.messages}');
      wrappedObserve(film, null);
      final clean = plan.film(WrappedFilmOptions(showAmounts: i % 5 != 2));
      final choices = [
        13.08,
        18.8,
        24.9,
        28.6,
        for (final c in clean.chapters.skip(5))
          if (c.scene != WrappedScene.lastPage) c.stillAt
      ];
      for (final t in [15.55, 21.2, clean.chapters.last.start + .68]) {
        if (choices.length < 7) choices.add(t);
      }
      choices.sort();
      choices.add(clean.seconds - .1);
      File('$dir/$i.txt')
          .writeAsStringSync('${profiles[i ~/ 8]} · ${y.leaves} leaves\n${choices.join(" ")}');
      for (final (j, t) in choices.indexed) {
        await save(clean, '$i-$j', t, size: const Size(252, 448));
      }
    }
    expect(failures, isEmpty, reason: failures.take(4).join('\n'));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
