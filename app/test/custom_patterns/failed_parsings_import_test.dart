import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/screens/failed_parses_page.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _sender = 'COOPayEBIRR';

/// Without a transaction number: only the SMS tells that two payments are one.
InboxSms _sms(int hour) => sms(
      _sender,
      'Dear Customer, ETB ${100 + hour}.50 debited from 1000****5678 at '
      'branch. Balance: ETB ${9000 - hour}.15.',
      DateTime(2026, 11, 3).add(Duration(hours: hour)),
    );

/// Lets a page's database work finish. It runs outside the test's fake clock,
/// so real time has to pass: waits until [until] is true, for a while at most.
Future<void> _settle(WidgetTester tester, bool Function() until) async {
  final watch = Stopwatch()..start();
  while (!until() && watch.elapsed < const Duration(seconds: 15)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump(const Duration(milliseconds: 400));
}

bool _isShown(Finder finder) => finder.evaluate().isNotEmpty;

/// What's on screen, for a failure to say.
String _onScreen(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(find.byType(Text))) text.data,
    ].join(' | ');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_failed_parsings_import_test'));

  final type = [for (var hour = 40; hour >= 1; hour--) _sms(hour)];

  /// A bank with an account and forty payments nothing reads. The newest
  /// three wait in Failed Parsings, with the time the network gave them.
  Future<MadeUpInbox> begin() async {
    final inbox = await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    for (final sms in type.take(3)) {
      await FailedParseRepository().add(
        FailedParse(
          address: _sender,
          body: sms.body,
          reason: FailedParse.noMatchingPatternReason,
          timestamp:
              sms.date!.subtract(const Duration(seconds: 3)).toIso8601String(),
        ),
      );
    }
    return inbox;
  }

  Future<SavedPattern> save() async {
    final bank = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);
    return CustomPatternService.instance.savePattern(
      source: sourceOf(type, bank: bank),
      bank: bank,
      result: const SmsTemplateBuildResult(
        regex: r'ETB (?<amount>[\d.]+) debited from (?<account>[\d*]+) at '
            r'branch\. Balance: ETB (?<balance>[\d.]*\d)',
        skeleton: '',
        values: {},
      ),
      isCredit: false,
      exampleBody: type.first.body,
      typeMessages: type,
    );
  }

  Future<void> openPage(WidgetTester tester) async {
    final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
    addTearDown(theme.dispose);
    tester.view.physicalSize = const Size(1080, 3600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: const MaterialApp(home: FailedParsesPage()),
      ),
    );
    await _settle(
      tester,
      () => _isShown(find.textContaining('3 unmatched transactions')),
    );
  }

  testWidgets('Retry waits while the payments of a save come in',
      (tester) async {
    final gate = Completer<void>();
    final coming = await tester.runAsync(() async {
      final inbox = await begin();
      final saved = await save();
      inbox.gate = gate.future;
      return (
        TaughtHistoryService.instance
            .bringIn(bankId: listedBankId, saved: [saved.pattern]),
      );
    });
    await openPage(tester);
    await tester.tap(find.byTooltip('Retry all banks'));
    final watch = Stopwatch()..start();
    await _settle(tester, () => watch.elapsedMilliseconds > 600);
    expect(await tester.runAsync(payments), isEmpty);

    gate.complete();
    final result = await tester.runAsync(() => coming!.$1);
    expect(result!.added, 40);
    await _settle(tester, () => _isShown(find.textContaining('Retried 3')));
    expect(await tester.runAsync(payments), hasLength(40));
    expect(find.textContaining('unmatched transaction'), findsNothing);
  });

  testWidgets('two taps while the messages are being read open one page',
      (tester) async {
    final inbox = (await tester.runAsync(begin))!;
    await openPage(tester);
    await tester.tap(find.textContaining('3 unmatched transactions'));
    await _settle(tester, () => _isShown(find.text('Teach Totals')));
    final gate = Completer<void>();
    inbox.allGate = gate.future;
    for (var tap = 0; tap < 2; tap++) {
      await tester.tap(find.text('Teach Totals').first);
      await tester.pump(const Duration(milliseconds: 600));
    }
    gate.complete();
    await _settle(tester, () => _isShown(find.byType(TeachMessagePage)));
    final page = find.byType(TeachMessagePage, skipOffstage: false);
    expect(page, findsOneWidget);
    Navigator.of(tester.element(page)).popUntil((route) => route.isFirst);
    final watch = Stopwatch()..start();
    await _settle(tester, () => watch.elapsedMilliseconds > 600);
  });

  testWidgets('taught from here: the old payments come in, each one once',
      (tester) async {
    await tester.runAsync(begin);
    await openPage(tester);
    await tester.tap(find.textContaining('3 unmatched transactions'));
    await _settle(tester, () => _isShown(find.text('Teach Totals')));
    await tester.tap(find.text('Teach Totals').first);
    // The bank's page, with the first question on top.
    await _settle(tester, () => _isShown(find.byType(TeachMessagePage)));

    // What the questions do on Save, and when the bank's page is left.
    await tester.runAsync(save);
    final page = tester.element(
      find.byType(TeachKindsPage, skipOffstage: false),
    );
    final route = ModalRoute.of(page);
    Navigator.of(page)
      ..popUntil((other) => other == route)
      ..pop(listedBankId);
    // With nothing left of the bank, the page is back at all banks.
    final allBanks = find.byTooltip('Retry all banks');
    await _settle(tester, () => _isShown(allBanks));
    expect(allBanks, findsOneWidget, reason: _onScreen(tester));
    expect(find.textContaining('unmatched transaction'), findsNothing);
    expect(await tester.runAsync(payments), hasLength(40));
    expect(await tester.runAsync(FailedParseRepository().getAll), isEmpty);
  });
}
