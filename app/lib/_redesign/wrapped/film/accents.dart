part of 'film.dart';

extension _Accents on _Story {
  void extendScore() {
    if (!reel.extended) return;
    double shift(double at) {
      for (final c in reel.cuts.reversed) {
        if (c.source != null && at >= c.source! - .0005) return r3(at - c.source! + c.start);
      }
      return at;
    }

    for (var i = 0; i < cues.length; i++) {
      final q = cues[i];
      if (q.at < _blue) continue;
      cues[i] = WrappedCue(
          at: shift(q.at),
          kind: q.kind,
          notes: q.notes,
          level: q.level,
          pan: q.pan,
          alone: q.alone);
    }
    for (var i = 0; i < pulses.length; i++) {
      pulses[i] = shift(pulses[i]);
    }
    for (final c in reel.cuts) {
      void land(double beat, int tone, {double pan = 0, bool heavy = false}) {
        final at = _bt(c.beat + beat);
        cues.add(WrappedCue(
            at: at, kind: WrappedCueKind.note, notes: [tone], level: heavy ? -11 : -16, pan: pan));
        if (heavy) pulses.add(at);
      }

      switch (c.scene) {
        case WrappedScene.smallestDay:
          land(3, 72);
          land(4, 84, pan: .2);
        case WrappedScene.categories:
          for (final (i, b) in reel.branches.indexed) {
            land(4 - .5 * i, const [58, 65, 68, 70, 75, 77, 82][i % 7],
                heavy: b == reel.biggest, pan: i.isEven ? -.2 : .2);
          }
        case WrappedScene.places:
          for (final spot in scroll.stops) {
            if (spot.main || spot.index % math.max(1, year.places.length ~/ 9) == 0) {
              land(1 + (spot.open - 1) / scroll.speed, spot.main ? 58 : 72,
                  heavy: spot.main, pan: (spot.x - 270) / 700);
            }
          }
        case WrappedScene.hour:
          land(1, 58);
          final simultaneous = <int, int>{};
          for (final m in year.openedAt.values) {
            simultaneous[m] = (simultaneous[m] ?? 0) + 1;
          }
          for (final b in daylight.blades) {
            final n = simultaneous[year.openedAt[b.day]]!;
            cues.add(WrappedCue(
                at: _bt(c.beat + b.land),
                kind: WrappedCueKind.tick,
                level: -23 - 20 * math.log(n) / math.ln10,
                pan: (b.p.$1 - 270) / 550));
          }
          land(8, 65, heavy: true);
        case WrappedScene.people:
          for (var i = 0; i < year.people.length; i++) {
            land(2.0 + i, i == 0 ? 65 : 70, heavy: i == 0);
          }
        case WrappedScene.shared:
          land(1, 72);
          land(6, 65, heavy: true);
        case WrappedScene.accounts:
          land(2, 58);
          land(6, 65, heavy: true);
        case WrappedScene.fees:
          for (var i = 0; i < 8; i++) {
            land(1 + .5 * i, i.isEven ? 77 : 82);
          }
        case WrappedScene.pay:
          for (var i = 0; i < 4; i++) {
            land(3.0 + i, const [77, 72, 68, 65][i], pan: -.3 + i * .2, heavy: i == 3);
          }
        default:
          break;
      }
    }
    pulses.sort();
    cues.sort((a, b) => a.at.compareTo(b.at));
  }
}
