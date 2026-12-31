import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/player/wrapped_player.dart';

import '../entry/fixture.dart';
import '../player/fixture.dart';
import '../support/odd_years.dart';

void main() {
  testWidgets(
      'opening uses fresh local pages even with the same cover and version',
      (tester) async {
    phone(tester);
    await preferences();
    final source = TestSource(year: minimalYear());
    final fixture = source.library();
    final library = WrappedLibrary(
      source: source,
      refreshOnOpen: true,
      profile: fixture.profile,
      season: fixture.season,
      prepare: fixture.prepare,
      soundtrack: fixture.soundtrack,
    );
    await tester.pumpWidget(host(
        Scaffold(body: WrappedDoor(library: library, home: true, year: 2026))));
    await tester.pumpAndSettle();
    expect(source.loads, 1);
    final changed = fullYear();
    source.year = changed;
    await tester.tap(find.text('Your 2026 is ready'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(source.loads, 2);
    expect(source.prepared.last, same(changed));
    final film = tester.widget<WrappedPlayer>(find.byType(WrappedPlayer));
    expect((film.plan as TestPlan).year, same(changed));
    await tester.pumpWidget(const SizedBox());
  });
}
