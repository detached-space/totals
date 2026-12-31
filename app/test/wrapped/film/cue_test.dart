import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/film/film.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import '../support/odd_years.dart';

void main() {
  test('The short film keeps every cue and pulse', () async {
    final f = (await prepareWrappedFilm(sampleYear())).film(const WrappedFilmOptions());
    final sequence = jsonEncode([
      for (final q in f.cues) [q.at, q.kind.name, q.notes, q.level, q.pan, q.alone],
      f.pulses
    ]);
    final fingerprint = sequence.codeUnits.fold(0, (int a, int b) => (a * 31 + b) & 0xffffffff);
    expect(fingerprint, 3354958904);
  });
}
