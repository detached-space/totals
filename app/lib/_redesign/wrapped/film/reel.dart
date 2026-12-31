part of 'film.dart';

// Keep the old springs, pans and sound accents on their original clock.
// Each cut maps its part of the longer film back onto that clock.
class _Cut {
  _Cut(this.scene, this.beat, this.length, this.still, this.source);
  final WrappedScene scene;
  final int beat;
  int length;
  final double still;
  final double? source;
  _Cut? before, after;
  double get start => _bt(beat);
  double get end => _bt(beat + length);
  double local(double t) => (t - start) / _beat;
  double get sample => source == null ? _bt(beat + still) : start + still - source!;
}

class _Reel {
  _Reel(this.script) {
    final y = script.year;
    if (y.categories.isEmpty &&
        y.places.isEmpty &&
        y.openedAt.isEmpty &&
        y.people.isEmpty &&
        y.bills.isEmpty &&
        y.accounts.isEmpty &&
        y.payGone.isEmpty) {
      return;
    }
    var beat = 48;
    void add(WrappedScene scene, int length, double still, [double? source]) {
      final c = _Cut(scene, beat, length, still, source);
      if (cuts.isNotEmpty) {
        c.before = cuts.last;
        cuts.last.after = c;
      }
      cuts.add(c);
      beat += length;
    }

    final small = y.smallestDay;
    if (small != null && y.days[small].spent! * 25 <= y.days[y.biggestDay!].spent!) {
      add(WrappedScene.smallestDay, 8, 6.7);
    }
    if (y.categories.isNotEmpty) add(WrappedScene.categories, 12, 9.5);
    if (y.places.isNotEmpty) add(WrappedScene.places, 16, 14);
    if (y.openedAt.isNotEmpty) add(WrappedScene.hour, 8, 6.8);
    if (script.named) add(WrappedScene.person, 12, 35.6, _blue);
    if (y.people.isNotEmpty) add(WrappedScene.people, 12, 9);
    if (y.bills.isNotEmpty) add(WrappedScene.shared, 12, 10);
    if (script.lending) add(WrappedScene.loans, 14, script.rest + 1.8, script.raspberry);
    if (y.accounts.isNotEmpty) {
      add(WrappedScene.accounts, 10, 8);
      if (y.fees > 0) add(WrappedScene.fees, 8, 6.5);
    }
    if (script.income) {
      if (y.payGone.isEmpty) {
        add(WrappedScene.income, 10, script.savings ? script.keep + 1 : script.lift - .28,
            script.green);
      } else {
        // The two five-beat phrases get a breath each so cuts stay on even beats.
        add(WrappedScene.income, 6, script.green + _bt(5.25), script.green);
        add(WrappedScene.pay, 8, 7.25);
        if (script.savings) add(WrappedScene.stayed, 6, script.keep + 1, script.green + _bt(5));
      }
    }
    if (beat % 4 != 0) {
      cuts.last.length += 2;
      beat += 2;
    }
    add(WrappedScene.lastPage, 0, script.duration - .1, script.end);
  }

  final _Script script;
  final _captions = <(WrappedScene, bool), _Copy>{};
  WrappedYear get year => script.year;
  final cuts = <_Cut>[];
  bool get extended => cuts.isNotEmpty;
  bool get endInterrupted => extended && cuts.last.before?.source == null;
  int get bars => extended ? cuts.last.beat ~/ 4 : script.bars;
  double get seconds =>
      extended ? cuts.last.start + (script.duration - script.end) : script.duration;
  _Cut? at(double time) {
    for (var i = cuts.length - 1; i >= 0; i--) {
      if (time >= cuts[i].start) return cuts[i];
    }
    return null;
  }

  double sourceTime(_Cut? cut, double time) {
    if (cut == null || cut.source == null) return time;
    final old = cut.source! + (time - cut.start);
    if (cut.after?.scene == WrappedScene.pay) return math.min(old, cut.source! + _bt(5.36));
    if (cut.after?.scene != WrappedScene.lastPage) {
      if (cut.after?.source == null && cut.after != null) {
        return math.min(old, cut.source! + _bt(cut.length) - .001);
      }
      return old;
    }
    // Only a bar rest can differ between otherwise identical final phrases.
    final closing = script.end - (cut.end - time);
    if ((closing - old).abs() < .002) return old;
    final start = cut.source! +
        _bt(switch (cut.scene) {
          WrappedScene.income => 8,
          WrappedScene.stayed => 3,
          WrappedScene.loans => 12,
          _ => 10
        });
    final rest = cut.end - cut.start - (script.end - cut.source!);
    return rest > 0
        ? old - clamp(old - start, 0, rest)
        : mix(old, closing, s01((old - start) / math.max(.1, cut.end - time + old - start - .36)));
  }

  List<WrappedChapter> chapters(bool amounts) {
    final old = script.chapters(amounts);
    if (!extended) return old;
    String sentence(_Cut c) {
      // Speak the exact interval, including am/pm across noon or midnight.
      if (c.scene == WrappedScene.hour) {
        final answer = copy(c.scene, amounts);
        return '${answer.first} ${answer.second} '
            '${year.peakLeaves} of ${year.openedAt.length} days, from ${_clockHour(year.peakFromHour)} to ${_clockHour(year.peakToHour)}.';
      }
      if (c.source != null &&
          c.scene != WrappedScene.stayed &&
          !(c.scene == WrappedScene.income && year.payGone.isNotEmpty)) {
        return old.singleWhere((a) => a.scene == c.scene).sentence;
      }
      return copy(c.scene, amounts).sentence;
    }

    return List.unmodifiable([
      ...old.take(5),
      for (final c in cuts)
        WrappedChapter(
            scene: c.scene,
            start: c.start,
            end: c.after == null ? seconds : c.end,
            stillAt: c.sample,
            sentence: sentence(c))
    ]);
  }

  late final branches = year.categories.toList()..sort((a, b) => b.total.compareTo(a.total));
  late final biggest = branches.where((b) => !b.isRest).firstOrNull ?? branches.first;
  late final leaders =
      branches.where((b) => !b.isRest && (b.total - biggest.total).abs() < .005).toList();
  late final frequented = year.places.reduce((a, b) => a.paid.length >= b.paid.length ? a : b);
  late final hour = (year.peakFromHour + 1) % 24;
}

@visibleForTesting
List<WrappedChapter> wrappedChapters(WrappedYear year, {bool amounts = true}) =>
    _Reel(_Script(year)).chapters(amounts);
