import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';

import '../support/odd_years.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Quarter-second poses from Small Marks 03', () async {
    final timer = Stopwatch()..start();
    final plan = await prepareWrappedFilm(sampleYear());
    timer.stop();
    final film = plan.film(const WrappedFilmOptions());
    final bytes = gzip.decode(File('test/wrapped/film/poses.gz').readAsBytesSync());
    // Every row stores thousandths, delta encoded against the previous frame
    // and packed as signed variable-length integers by the JS reference.
    var pos = 0;
    int read() {
      var v = 0, n = 0;
      while (true) {
        final b = bytes[pos++];
        v |= (b & 127) << n;
        if (b < 128) break;
        n += 7;
      }
      return v.isOdd ? -(v + 1) ~/ 2 : v ~/ 2;
    }

    var prev = <int>[];
    var worst = 0.0;
    final diffs = <int, String>{};
    for (var k = 0; k <= 233; k++) {
      final t = k / 4;
      final values = wrappedCoordinates(film, t);
      final row = List.generate(read(), (i) => read() + (i < prev.length ? prev[i] : 0));
      expect(values.length, row.length, reason: '$t');
      prev = row;
      // The way of the months from the circle to the ground is new. See months_test.dart.
      if (t > 18.8 && t < 26.15) continue;
      for (final (i, v) in values.indexed) {
        final diff = (v - row[i] / 1000).abs();
        if (diff > worst) worst = diff;
        if (diff > .01) diffs.putIfAbsent(k * 10000 + i, () => '$i at $t $v vs ${row[i] / 1000}');
      }
    }
    if ((Platform.environment['WRAPPED_SHOTS'] ?? '').isNotEmpty) {
      Directory(Platform.environment['WRAPPED_SHOTS']!).createSync(recursive: true);
      File('${Platform.environment["WRAPPED_SHOTS"]}/numbers.txt').writeAsStringSync(
          '${timer.elapsedMilliseconds} ms max $worst count ${diffs.length}\n${diffs.values.join("\n")}');
    }
    final headlines =
        jsonDecode(File('test/wrapped/film/headlines.json').readAsStringSync()) as List;
    final shown = wrappedHeadlines(film);
    for (final pair in headlines) {
      expect(shown.any((e) => e.$1 == pair[0] && jsonEncode(e.$2) == jsonEncode(pair[1])), isTrue,
          reason: '$pair');
    }
    expect(worst, lessThanOrEqualTo(.01), reason: diffs.values.take(10).join('\n'));
  });
}
