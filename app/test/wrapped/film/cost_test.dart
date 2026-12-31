import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import '../support/odd_years.dart';
import 'long_year.dart';
import 'shots_test.dart' show loadFonts;

// Set FILM_COST to an existing scratch directory for measurements in microseconds.
// Each sweep records every draw without rasterising or discarding slow samples.
void main() {
  final dest = Platform.environment['FILM_COST'];
  if (dest == null) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Measure film preparation and complete sweeps at 60 Hz', () async {
    await loadFonts();
    final report = File('$dest/cost.txt')..writeAsStringSync('');
    void log(String line) => report.writeAsStringSync('$line\n', mode: FileMode.append);
    for (final (tag, make) in [
      ('long', longYear),
      ('full', fullYear),
      ('large', largeYear),
      ('old', sampleYear)
    ]) {
      final year = make();
      final total = Stopwatch()..start();
      final plan = await prepareWrappedFilm(year);
      final prep = total.elapsedMicroseconds;
      final film = plan.film(const WrappedFilmOptions());
      log('$tag $prep ${total.elapsedMicroseconds - prep}');
      if (tag != 'long' && tag != 'old' || Platform.environment['PREP_ONLY'] != null) continue;
      for (var pass = 0; pass < 3; pass++) {
        final all = StringBuffer();
        final sw = Stopwatch();
        final times = <int>[];
        for (var i = 0; i < film.seconds * 60; i++) {
          final t = i / 60, rec = PictureRecorder(), c = Canvas(rec);
          sw
            ..reset()
            ..start();
          film.paint(c, const Size(540, 960), t);
          sw.stop();
          times.add(sw.elapsedMicroseconds);
          rec.endRecording().dispose();
          all.writeln(
              '$i ${sw.elapsedMicroseconds} ${wrappedDrawCalls(film)} ${wrappedShapeCount(film)}');
        }
        times.sort();
        File('$dest/$tag$pass.txt').writeAsStringSync(all.toString());
        log('$tag $pass ${times[times.length ~/ 2]} ${times[(times.length * .99).floor()]} ${times.last} ${times.where((t) => t > 6000).length} ${times.where((t) => t > 12000).length}');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
