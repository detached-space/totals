import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'wrapped_thumbnail.dart';

/// One private thumbnail per profile and year. The live calendar takes
/// precedence over a saved image when deciding whether to show the entry.
class WrappedCovers {
  WrappedCovers({this.directory});
  static final shared =
      WrappedCovers(directory: getApplicationSupportDirectory);
  final Future<Directory> Function()? directory;
  final _slots = <(int, int), WrappedCoverSlot>{};

  WrappedCoverSlot slot(int profile, int year) => _slots.putIfAbsent(
      (profile, year), () => WrappedCoverSlot._(this, profile, year));

  Future<Directory> _folder(int? profile) async {
    final root = await directory!();
    return Directory(
        '${root.path}/wrapped-covers${profile == null ? '' : '/$profile'}');
  }

  Future<void> clear([int? profile]) async {
    final removed = _slots.keys
        .where((key) => profile == null || key.$1 == profile)
        .toList();
    for (final key in removed) {
      _slots.remove(key)!.invalidate();
    }
    if (directory == null) return;
    try {
      final folder = await _folder(profile);
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (_) {
      // A missing or unavailable app directory must not block a data reset.
    }
  }
}

/// Shared by the two tabs for the lifetime of this profile and edition.
class WrappedCoverSlot extends ValueNotifier<ui.Image?> {
  WrappedCoverSlot._(this._store, this.profile, this.year) : super(null);
  final WrappedCovers _store;
  final int profile, year;
  Future<void>? _restore;
  Future<void>? checking;
  int? stamp, refreshedDay;
  (int, int)? checked;
  bool valid = true;
  int _revision = 0;

  Future<File> get _file async =>
      File('${(await _store._folder(profile)).path}/$year.v1');

  Future<void> restore() async {
    if (value == null) await (_restore ??= _read());
  }

  Future<void> _read() async {
    if (_store.directory == null) return;
    try {
      final file = await _file;
      final length = await file.length();
      if (length < 32 || length > 1024 * 1024) return;
      final data = await file.readAsBytes();
      final header = ByteData.sublistView(data);
      // Reject a damaged header before asking the decoder for a pixel buffer.
      if (header.getUint32(8) != 0x89504e47 ||
          header.getUint32(data.length - 8) != 0x49454e44 ||
          header.getUint32(24) != thumbnailSize ||
          header.getUint32(28) != thumbnailSize) {
        return;
      }
      final codec =
          await ui.instantiateImageCodec(Uint8List.sublistView(data, 8));
      try {
        final image = (await codec.getNextFrame()).image;
        if (!valid || _revision != 0) {
          image.dispose();
          return;
        }
        stamp = header.getInt64(0);
        value = image;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      // Missing and undecodable pictures are both ordinary cache misses.
    }
  }

  void invalidate() {
    valid = false;
    _revision++;
    final old = value;
    value = null;
    if (old == null) notifyListeners();
    old?.dispose();
  }

  Future<void> replace(ui.Image? image, int payments) async {
    if (!valid) {
      image?.dispose();
      return;
    }
    final revision = ++_revision;
    stamp = payments;
    final old = value;
    value = image;
    old?.dispose();
    if (_store.directory == null) return;
    File? temporary;
    try {
      final file = await _file;
      if (revision != _revision) return;
      if (image == null) {
        await file.delete();
        return;
      }
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (revision != _revision || png == null) return;
      final bytes = Uint8List(8 + png.lengthInBytes);
      ByteData.sublistView(bytes).setInt64(0, payments);
      bytes.setRange(8, bytes.length, Uint8List.sublistView(png));
      await file.parent.create(recursive: true);
      if (revision != _revision) return;
      temporary = File('${file.path}.tmp');
      await temporary.writeAsBytes(bytes, flush: true);
      if (revision == _revision) {
        await temporary.rename(file.path);
        temporary = null;
      }
    } catch (_) {
      // The in-memory picture remains usable even on a full disk.
    } finally {
      if (temporary != null) {
        try {
          await temporary.delete();
        } on FileSystemException {
          // It may have been removed by a profile reset.
        }
      }
    }
  }
}
