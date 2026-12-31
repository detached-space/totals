import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Waits for something on screen that comes from the database. That answers
/// in real time, and the screen lives in the test's own.
Future<void> waitUntil(
  WidgetTester tester,
  bool Function() isReady, {
  String reason = 'It never came',
}) async {
  final watch = Stopwatch()..start();
  while (!isReady()) {
    if (watch.elapsed > const Duration(seconds: 12)) fail(reason);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
  await tester.pump(const Duration(milliseconds: 400));
}

/// Takes everything off the screen at the end of a test. What is still being
/// read has to end in this test: the next one would wait for it forever.
Future<void> letGo(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}
