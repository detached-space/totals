import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_intro.dart';

import '../entry/fixture.dart';
import '../player/fixture.dart';
import '../support/odd_years.dart';

void main() {
  testWidgets(
      'opening uses fresh local pages even with the same cover and version',
      (tester) async {
    phone(tester);
    await preferences();
    final source = TestSource(year: minimalYear())..hasQuestion = false;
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
    await tester.pumpAndSettle();
    expect(source.loads, 2);
    final intro = tester.widget<WrappedIntro>(find.byType(WrappedIntro));
    expect(intro.year, same(changed));
    expect(source.prepared.last, same(changed));
    expect(intro.initialPlan, isNull);
  });
}
