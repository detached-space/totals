import 'dart:math' as math;
import 'dart:typed_data';

import '../film/wrapped_film.dart';
import 'qoa.dart';

const barSeconds = 240 / 95.4;
const approvedFrames = sampleRate * 583 ~/ 10;
const _lead = sampleRate ~/ 20;
const _fade = sampleRate ~/ 50;

int _bar(int index) => (index * barSeconds * sampleRate).round();

/// Place two quiet bars on the personal page, or the closest whole-bar scene.
int? breathBar(WrappedFilm film) {
  final bars = film.barsToLastPage;
  if (bars < 26) return null;
  int? nearest;
  for (final chapter in film.chapters) {
    final bar = (chapter.start / barSeconds).round();
    // Film timestamps are rounded to milliseconds.
    if (bar <= 5 ||
        bar + 2 >= bars ||
        (chapter.start - bar * barSeconds).abs() > .001) {
      continue;
    }
    if (chapter.scene == WrappedScene.person) return bar;
    if (nearest == null ||
        (bar * 2 - bars).abs() < (nearest * 2 - bars).abs()) {
      nearest = bar;
    }
  }
  return nearest ?? bars ~/ 2;
}

typedef _Passage = ({int start, int shift});

/// A small edit list over the recording, in stereo frames on the film clock.
class SongCut {
  SongCut(this.song, int bars, this.frames, {int? breath}) {
    if (bars < 5 ||
        bars > 50 ||
        frames < _bar(bars) ||
        frames > _bar(bars + 3)) {
      throw const FormatException('Invalid Wrapped duration');
    }
    if (song.length < approvedFrames * 2) {
      throw const FormatException('Missing Wrapped song');
    }
    if (bars <= 21) {
      // Keep the original join, including the first kick on very short cuts.
      if (bars < 21) {
        _parts.add((
          start: bars >= 12 ? _bar(12) : _bar(5) + _fade,
          shift: _bar(21) - _bar(bars),
        ));
      }
      return;
    }

    if (song.length ~/ 2 < approvedFrames + _lead + _bar(16)) {
      throw const FormatException('Missing Wrapped extension');
    }
    _fadeOut = frames - sampleRate * 85 ~/ 100;
    final quiet = bars < 26 ? null : breath ?? bars ~/ 2;
    if (quiet != null && (quiet <= 5 || quiet + 2 >= bars)) {
      throw const FormatException('Invalid Wrapped breath');
    }
    // Slots 0..20 belong to the approved cut. Slots 21..24 are quiet and
    // 25..36 have drums. Every passage follows the phase of film bar five.
    var previous = 4;
    for (var bar = 5; _bar(bar) < frames; bar++) {
      final rest =
          bar >= bars || (quiet != null && bar >= quiet && bar < quiet + 2);
      final slot = rest
          ? 21 + (bar - 5) % 4
          : bar < 21
              ? bar
              : bar < 33
                  ? 25 + bar - 21
                  : 5 + (bar - 5) % 16;
      if (slot != previous + 1 || slot == 21) {
        final source =
            slot < 21 ? _bar(slot) : approvedFrames + _lead + _bar(slot - 21);
        // Bar five has a deliberate pause up to 22 ms before its kick.
        final lead = slot == 5 ? sampleRate ~/ 250 : sampleRate ~/ 40;
        _parts.add((start: _bar(bar) - lead, shift: source - _bar(bar)));
      }
      previous = slot;
    }
  }

  final Int16List song;
  final int frames;
  final _parts = <_Passage>[(start: 0, shift: 0)];
  int? _fadeOut;

  /// Fill just the requested window, including joins straddling two writes.
  void read(Float32List out, int first, int count) {
    final end = first + count;
    for (var p = 0; p < _parts.length; p++) {
      final part = _parts[p];
      final next = p + 1 < _parts.length ? _parts[p + 1] : null;
      final from = math.max(first, part.start);
      final to = math.min(end, next?.start ?? frames);
      if (from >= to) continue;
      final length = _fadeOut == null ? approvedFrames : song.length ~/ 2;
      final stop = math.min(to, length - part.shift);
      var src = (from + part.shift) * 2;
      var dest = (from - first) * 2;
      // The packer halves the recording to leave headroom for its peaks.
      final limit = (stop - first) * 2;
      while (dest < limit) {
        out[dest++] = song[src++] / 16384;
      }
      if (stop < to) out.fillRange(dest, (to - first) * 2, 0);
      if (next == null || to <= next.start - _fade) continue;
      for (var i = math.max(from, next.start - _fade); i < to; i++) {
        final w =
            .5 - .5 * math.cos(math.pi * (i - next.start + _fade) / _fade);
        for (var ch = 0; ch < 2; ch++) {
          final at = (i - first) * 2 + ch;
          out[at] += (song[(i + next.shift) * 2 + ch] / 16384 - out[at]) * w;
        }
      }
    }
    final fade = _fadeOut;
    if (fade == null || end <= fade) return;
    for (var i = math.max(fade, first); i < end; i++) {
      final gain = math.cos(math.pi / 2 * (i - fade) / (frames - fade));
      final at = (i - first) * 2;
      out[at] *= gain;
      out[at + 1] *= gain;
    }
  }
}
