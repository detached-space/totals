import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/look/growing_line.dart';
import 'package:totals/_redesign/wrapped/look/hopping_paper.dart';
import 'package:totals/_redesign/wrapped/look/paper.dart';
import 'package:totals/_redesign/wrapped/look/paper_marks.dart';

const _page = Size(180, 320);

HoppingPaper _paper(double hops, {int first = 1, double leaving = 0}) =>
    HoppingPaper(
        hops: AlwaysStoppedAnimation(hops),
        size: const AlwaysStoppedAnimation(1),
        leaving: AlwaysStoppedAnimation(leaving),
        unit: _page.width / 540,
        first: first);

Future<Uint8List> _picture(CustomPainter painter) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(Paper.green, BlendMode.src);
  painter.paint(canvas, _page);
  final image = await recorder
      .endRecording()
      .toImage(_page.width.toInt(), _page.height.toInt());
  final bytes = Uint8List.sublistView((await image.toByteData())!);
  image.dispose();
  return bytes;
}

int _changed(Uint8List a, Uint8List b) {
  var n = 0;
  for (var i = 0; i < a.length; i += 4) {
    if ((a[i] - b[i]).abs() > 70) n++;
  }
  return n;
}

void main() {
  test('every mark is made of the same number of pieces and curves', () {
    for (final mark in paperMarks) {
      expect(mark.pieces, hasLength(8));
      expect(mark.ways, hasLength(PaperStem.joints));
      for (final piece in mark.pieces) {
        expect(piece.edge, hasLength(2 + 6 * 16));
        expect(piece.slit, hasLength(2 + 6 * 12));
      }
    }
  });

  test('it lands as the thing it leaves the ground as, whatever comes first',
      () async {
    final empty = await _picture(_paper(0, leaving: 1));
    for (var first = 1; first < HoppingPaper.round; first++) {
      for (var hop = 1; hop <= HoppingPaper.round; hop++) {
        final landing = await _picture(_paper(hop - 1e-7, first: first));
        final next = await _picture(_paper(hop.toDouble(), first: first));
        expect(_changed(landing, next), lessThan(12),
            reason: 'hop $hop after a start with $first');
        expect(_changed(next, empty), greaterThan(80));
      }
      // The dot is where every round begins and ends.
      expect(
          _changed(await _picture(_paper(0, first: first)),
              await _picture(_paper(HoppingPaper.round * 1.0, first: first))),
          0);
    }
  });

  test('the stem only grows, and the paper takes it along', () async {
    Future<int> cream(double progress, [double leaving = 0]) async {
      final picture = await _picture(GrowingLine(
          _paper(.5, leaving: leaving), AlwaysStoppedAnimation(progress)));
      var n = 0;
      for (var i = 0; i < picture.length; i += 4) {
        if (picture[i] > 190) n++;
      }
      return n;
    }

    final grown = [
      for (final progress in [0.0, .25, .5, .75, 1.0]) await cream(progress)
    ];
    expect(grown.first, 0);
    for (var i = 1; i < grown.length; i++) {
      expect(grown[i], greaterThan(grown[i - 1]));
    }
    expect(await cream(1, 1), 0);
  });
}
