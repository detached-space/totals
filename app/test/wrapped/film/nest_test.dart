import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'long_year.dart';
import 'plates.dart';

void main() {
  test('The largest arrangement has the proportions of the paper drawings', () {
    final dest = Platform.environment['FILM_COST'];
    final sample = longYear().categories;
    final giant = [
      for (final (name, v) in giantValues) WrappedCategory(name: name, paid: {0: v.toDouble()})
    ];
    List<(double, double, double, double)>? first;
    for (final year in [sample, giant, roughYear(3).categories, roughYear(1).categories, sample]) {
      final sw = Stopwatch()..start();
      final layout = wrappedNesting(year);
      sw.stop();
      if (dest != null) {
        File('$dest/nest.txt')
            .writeAsStringSync('${sw.elapsedMicroseconds} $layout\n', mode: FileMode.append);
      }
      expect(layout, hasLength(year.length));
      (int, int, int, int) seat((double, double, double, double) q) => (
            (q.$1 * 1000).round(),
            (q.$2 * 1000).round(),
            (q.$3 * 1000).round(),
            (q.$4 * 1000).round()
          );
      if (year == sample) {
        expect(seat(layout.first), (354608, 413331, -60995, 273089));
        expect(seat(layout.last), (434933, 303277, 70107, 94524));
        first ??= layout;
        expect(layout, first);
      }
      if (year == giant) {
        expect(seat(layout.first), (258289, 368815, -54936, 524247));
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
