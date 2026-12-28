import 'dart:io';

/// Only files created by Wrapped may be evicted from the shared app cache.
enum WrappedCache {
  audio(r'^wrapped-\d+\.wav$'),
  picture(r'^Totals-(?:Wrapped|\d{4}-\d+)\.png$');

  const WrappedCache(this.pattern);
  final String pattern;

  Future<File> next(Directory folder) async {
    final matches = RegExp(pattern);
    await for (final item in folder.list(followLinks: false)) {
      if (item is File && matches.hasMatch(item.uri.pathSegments.last)) {
        try {
          await item.delete();
        } on FileSystemException {
          // The OS or the previous route may already have removed it.
        }
      }
    }
    final name = this == audio
        ? 'wrapped-${DateTime.now().microsecondsSinceEpoch}.wav'
        : 'Totals-Wrapped.png';
    return File('${folder.path}/$name');
  }
}
