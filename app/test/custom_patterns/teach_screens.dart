import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'made_up_inbox.dart';

/// The payments of the app on screen.
TransactionProvider? _transactions;

/// Puts [home] on a phone's screen, over a page to go back to.
Future<void> openPage(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(1080, 3600),
  String? language,
}) async {
  if (language != null) {
    SharedPreferences.setMockInitialValues(
      <String, Object>{'app_language': language},
    );
  }
  // The asset bundle keeps what it has read. Read by a page, in the clock of
  // one test, it never comes in the next one.
  await tester.runAsync(
    () => SmsConfigService().getPatterns(allowRemoteFetch: false),
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
  final transactions = _transactions = TransactionProvider();
  addTearDown(theme.dispose);
  addTearDown(transactions.dispose);
  await tester.pumpWidget(
    MultiProvider(
      // A new app each time, so the page before this one is gone.
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
        ChangeNotifierProvider<TransactionProvider>.value(value: transactions),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final result = await Navigator.of(context).push<Object?>(
                  MaterialPageRoute<Object?>(builder: (_) => home),
                );
                lastResult = result;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  lastResult = 'still open';
  await tester.tap(find.text('Open'));
}

/// A widget test that lets the work behind the screen finish. Cut short, it
/// would hold up the tests after it: they wait for the same reading of the
/// inbox, or for the same import.
void screenTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    await body(tester);
    ScaffoldMessenger.maybeOf(tester.element(find.byType(Navigator).first))
        ?.clearSnackBars();
    for (var round = 0;
        round < 12 || round < 300 && (_transactions?.isLoading ?? false);
        round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    _transactions = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

/// What the page opened with [openPage] popped with.
Object? lastResult;

/// Lets a page's database work finish. It runs outside the test's fake clock,
/// so real time has to pass, and how much depends on the machine: waits until
/// [shown] is on screen and [gone] isn't, for a while at most.
Future<void> settle(WidgetTester tester, {Finder? shown, Finder? gone}) async {
  final watch = Stopwatch()..start();
  for (var round = 0;; round++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final isReady = (shown == null || shown.evaluate().isNotEmpty) &&
        (gone == null || gone.evaluate().isEmpty);
    if (round >= 5 && isReady) break;
    if (watch.elapsed > const Duration(seconds: 15)) {
      fail('Waited for $shown, or for $gone to go. On screen: '
          '${onScreen(tester)}');
    }
  }
  // Pages come to rest, and buttons fade in after that.
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets work behind the screen go on until [isDone].
Future<void> waitUntil(WidgetTester tester, bool Function() isDone) async {
  final watch = Stopwatch()..start();
  while (!isDone()) {
    if (watch.elapsed > const Duration(seconds: 15)) {
      fail('Waited too long. On screen: ${onScreen(tester)}');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await settle(tester);
}

/// Waits until the payments of the bank are in. A test can't end before that:
/// the next one would wait for them forever.
Future<void> settleImports(WidgetTester tester, int bankId) => waitUntil(
      tester,
      () => !PaymentsImportTracker.instance.isRunning(bankId),
    );

/// What's on screen, for a failure to say.
String onScreen(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(find.byType(Text)))
        text.data ?? text.textSpan?.toPlainText(),
    ].join(' | ');

final Finder question = find.byType(TeachMessagePage);

TeachMessagePage questionPage(WidgetTester tester) =>
    tester.widget<TeachMessagePage>(question);

/// Answers the questions on top the way a person does, and saves.
Future<SavedPattern> answerAndSave(
  WidgetTester tester,
  Map<SmsTemplateField, String> taps, {
  bool isCredit = false,
}) async {
  final page = questionPage(tester);
  final saved = await tester.runAsync(
    () => CustomPatternService.instance.savePattern(
      source: page.source,
      bank: page.bank,
      result: answers(
        page.example.body,
        taps,
        isCredit: isCredit,
        type: page.siblings,
      ),
      isCredit: isCredit,
      exampleBody: page.example.body.trim(),
      typeMessages: [page.example, ...page.siblings],
    ),
  );
  await leaveQuestions(tester, TeachSaved(saved!));
  return saved;
}

/// Leaves the questions: with [result], or by going back.
Future<void> leaveQuestions(
  WidgetTester tester, [
  TeachMessageResult? result,
]) async {
  Navigator.of(tester.element(question)).pop(result);
  await tester.pump();
}

/// The one big button at the bottom.
Finder bigButton(String label) => find.widgetWithText(ElevatedButton, label);
