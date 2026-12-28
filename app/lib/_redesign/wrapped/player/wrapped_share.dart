import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../film/wrapped_film.dart';
import '../sound/wrapped_cache.dart';

typedef ShareWrappedPage = Future<void> Function(
    WrappedFilmPlan plan, int chapter, bool Function() current);

/// Render the chapter independently of the phone's insets and privacy switch.
Future<Uint8List> wrappedPagePng(WrappedFilmPlan plan, int chapter) async {
  final film = plan.film(const WrappedFilmOptions(showAmounts: false));
  const size = ui.Size(1080, 1920);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  film.paintPage(canvas, size, film.chapters[chapter]);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(1080, 1920);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return Uint8List.sublistView(data!);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<void> shareWrappedPage(
    WrappedFilmPlan plan, int chapter, bool Function() current) async {
  final png = await wrappedPagePng(plan, chapter);
  if (!current()) return;
  final folder = await getTemporaryDirectory();
  if (!current()) return;
  final file = await WrappedCache.picture.next(folder);
  try {
    await file.writeAsBytes(png);
    if (!current()) return;
    await Share.shareXFiles([XFile(file.path, mimeType: 'image/png')]);
  } finally {
    // Android share_plus hands the receiver a copy in its own share cache.
    file.delete().ignore();
  }
}
