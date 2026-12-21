import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/services/custom_pattern_service.dart';

const _example = 'Dear Customer, your account 1000****5678 has been debited '
    'with ETB 1,250.00 to ABEBE KEBEDE on 27/10/2026. Balance: ETB 8,420.15. '
    'Ref: FT25301XK9\nThank you for banking with us. '
    'https://bank.example.et/receipt/FT25301XK9';

const _sibling = 'Dear Customer, your account 1000****5678 has been debited '
    'with ETB 300.00 to SELAM CAFE PLC on 26/10/2026. Balance: ETB 9,670.15. '
    'Ref: FT25300AB12\nThank you for banking with us. '
    'https://bank.example.et/receipt/FT25300AB12';

const _feesExample =
    'Dear Customer, You have transferred ETB 1,250.00 to ABEBE KEBEDE on '
    '27/10/2026. Your account has been debited with a S.charge of ETB 10.00 '
    'and VAT(15%) of ETB 1.50 and Disaster Recovery (5%) of ETB 0.50 with a '
    'total of ETB 1,262.00. Your Current Balance is ETB 8,408.15.';

const _feesSibling =
    'Dear Customer, You have transferred ETB 300.00 to SELAM CAFE PLC on '
    '26/10/2026. Your account has been debited with a S.charge of ETB 5.00 '
    'and VAT(15%) of ETB 0.75 and Disaster Recovery (5%) of ETB 0.25 with a '
    'total of ETB 306.00. Your Current Balance is ETB 9,670.15.';

TeachMessagePage _page({
  required String example,
  required String sibling,
  List<String> more = const [],
}) {
  final exampleSms = InboxSms(
    address: 'SIINQEE',
    body: example,
    date: DateTime(2026, 10, 27),
  );
  final siblings = [
    for (final (index, body) in [sibling, ...more].indexed)
      InboxSms(
        address: 'SIINQEE',
        body: body,
        date: DateTime(2026, 10, 26 - index),
      ),
  ];
  return TeachMessagePage(
    source: TeachSource(
      key: 'sender:siinqee',
      bank: null,
      address: 'SIINQEE',
      messages: [exampleSms, ...siblings],
      transactionLikeCount: siblings.length + 1,
      patternCount: 0,
    ),
    bank: Bank(
      id: 28,
      name: 'Siinqee Bank',
      shortName: 'Siinqee',
      codes: const ['SIINQEE'],
      image: 'assets/images/siinqee.png',
    ),
    example: exampleSms,
    siblings: siblings,
    stepLabel: 'Siinqee · type 1 of 2',
  );
}

Future<void> _pumpApp(WidgetTester tester, Widget home) async {
  final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
  addTearDown(theme.dispose);
  // A tall phone, so the whole page is built.
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeProvider>.value(
      value: theme,
      child: MaterialApp(home: home),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpTeachPage(
  WidgetTester tester, {
  required String example,
  required String sibling,
}) =>
    _pumpApp(tester, _page(example: example, sibling: sibling));

/// What the teach page closed with.
class _Closed {
  bool done = false;
  TeachMessageOutcome? outcome;
}

/// Opens the teach page from another page, to see what it closes with.
Future<_Closed> _openTeachPage(
  WidgetTester tester, {
  String example = _example,
  String sibling = _sibling,
  List<String> more = const [],
}) async {
  final closed = _Closed();
  await _pumpApp(
    tester,
    Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async {
              closed.outcome = await Navigator.of(context)
                  .push<TeachMessageOutcome>(
                MaterialPageRoute(
                  builder: (_) =>
                      _page(example: example, sibling: sibling, more: more),
                ),
              );
              closed.done = true;
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return closed;
}

/// Answers every question of [_example] the usual way, up to the check.
Future<void> _answerAll(WidgetTester tester) async {
  await tester.tap(find.text('Money out'));
  await _advance(tester);
  await tester.tap(find.text('1000****5678'));
  await _advance(tester);
  await tester.tap(find.text('1,250.00'));
  await _advance(tester);
  await _tapName(tester, ['ABEBE', 'KEBEDE']);
  await tester.tap(find.text('8,420.15'));
  await _advance(tester);
  await tester.tap(find.text('FT25301XK9'));
  await _advance(tester);
  expect(find.text('Does this look right?'), findsOneWidget);
}

/// Waits out the cheer after a right answer and the move to the next question.
Future<void> _advance(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 900));
  await tester.pumpAndSettle();
}

Future<void> _tapName(WidgetTester tester, List<String> words) async {
  for (final word in words) {
    await tester.tap(find.text(word));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('Next'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('asks one question at a time and picks nothing itself',
      (tester) async {
    await _pumpTeachPage(tester, example: _example, sibling: _sibling);

    expect(find.text('Did money come in or go out?'), findsOneWidget);
    for (final label in ['AMOUNT', 'ACCOUNT', 'TO', 'BALANCE', 'REF']) {
      expect(find.text(label), findsNothing, reason: label);
    }

    // "Show me" explains, but doesn't answer.
    await tester.tap(find.text('Show me'));
    await tester.pumpAndSettle();
    expect(find.textContaining('so money went out'), findsOneWidget);

    await tester.tap(find.text('Money out'));
    await _advance(tester);
    expect(find.text('Which account is it?'), findsOneWidget);
    await tester.tap(find.text('1000****5678'));
    await _advance(tester);

    expect(find.text('How much money?'), findsOneWidget);
    expect(find.text('AMOUNT'), findsNothing);
    await tester.tap(find.text('1,250.00'));
    await _advance(tester);

    expect(find.text('Who got the money?'), findsOneWidget);
    await _tapName(tester, ['ABEBE', 'KEBEDE']);

    expect(find.text("What's left?"), findsOneWidget);
    await tester.tap(find.text('8,420.15'));
    await _advance(tester);

    // No number is left for a fee, so that question is skipped.
    expect(find.text('Is there a transaction number?'), findsOneWidget);
    await tester.tap(find.text('FT25301XK9'));
    await _advance(tester);

    expect(find.text('Does this look right?'), findsOneWidget);
    expect(find.text('ABEBE KEBEDE'), findsOneWidget);
    expect(find.text('−300.00'), findsOneWidget, reason: 'reads the sibling');
    expect(find.text('Reads 2 of 2 messages like this one'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);

    await tester.tap(find.text('See every message'));
    await tester.pumpAndSettle();
    expect(find.text('ABEBE KEBEDE'), findsOneWidget);
    expect(find.text('SELAM CAFE PLC'), findsOneWidget);
  });

  testWidgets('nudges a wrong tap, and a second tap takes an answer back',
      (tester) async {
    await _pumpTeachPage(tester, example: _example, sibling: _sibling);
    await tester.tap(find.text('Money out'));
    await _advance(tester);
    await tester.tap(find.text("There's no account number"));
    await tester.pumpAndSettle();

    expect(find.text('How much money?'), findsOneWidget);
    await tester.tap(find.text('debited'));
    await tester.pumpAndSettle();
    expect(find.text("That's not a number"), findsOneWidget);
    expect(find.text('How much money?'), findsOneWidget);

    await tester.tap(find.text('Show me'));
    await tester.pumpAndSettle();
    expect(find.text('AMOUNT'), findsNothing, reason: 'hints never pick');

    await tester.tap(find.text('1,250.00'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('AMOUNT'), findsOneWidget);
    // A change of mind before it moves on.
    await tester.tap(find.text('1,250.00'));
    await _advance(tester);
    expect(find.text('AMOUNT'), findsNothing);
    expect(find.text('How much money?'), findsOneWidget);
  });

  testWidgets('labels each fee, VAT and other charge the user taps',
      (tester) async {
    await _pumpTeachPage(
      tester,
      example: _feesExample,
      sibling: _feesSibling,
    );
    await tester.tap(find.text('Money out'));
    await _advance(tester);

    // No account number in this message, so that question is skipped.
    expect(find.text('How much money?'), findsOneWidget);
    await tester.tap(find.text('1,250.00'));
    await _advance(tester);
    await _tapName(tester, ['ABEBE', 'KEBEDE']);
    await tester.tap(find.text('8,408.15'));
    await _advance(tester);

    expect(find.text('Any fees?'), findsOneWidget);
    await tester.tap(find.text('10.00'));
    await tester.pumpAndSettle();
    expect(find.text('What is 10.00?'), findsOneWidget);
    await tester.tap(find.text('Service fee'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.50'));
    await tester.pumpAndSettle();
    // The message says "VAT" too; the choice comes after it.
    await tester.tap(find.text('VAT').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('0.50'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other charge'));
    await tester.pumpAndSettle();
    expect(find.text('FEE'), findsOneWidget);
    expect(find.text('OTHER FEE'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    // Nothing left that looks like a reference: straight to the check.
    expect(find.text('Does this look right?'), findsOneWidget);
    expect(find.text('10.00'), findsOneWidget);
    expect(find.text('1.50'), findsOneWidget);
    expect(find.text('0.50'), findsOneWidget);
    expect(find.text('Reads 2 of 2 messages like this one'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('teaches an Amharic message, name and all', (tester) async {
    await _pumpTeachPage(
      tester,
      example: _amharicExample,
      sibling: _amharicSibling,
    );
    await tester.tap(find.text('Money out'));
    await _advance(tester);
    await tester.tap(find.text('1000****5678'));
    await _advance(tester);
    await tester.tap(find.text('1,250.00'));
    await _advance(tester);

    // "Show me" finds the name by what changes between the messages.
    expect(find.text('Who got the money?'), findsOneWidget);
    await tester.tap(find.text('Show me'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'These words change from one message to the next, so they are likely '
        'the name.',
      ),
      findsOneWidget,
    );
    await _tapName(tester, ['ለአበበ', 'ከበደ']);

    await tester.tap(find.text('8,420.15'));
    await _advance(tester);
    await tester.tap(find.text('FT25301XK9'));
    await _advance(tester);

    expect(find.text('Does this look right?'), findsOneWidget);
    expect(find.text('ለአበበ ከበደ'), findsOneWidget);
    expect(find.text('Reads 2 of 2 messages like this one'), findsOneWidget);
  });

  testWidgets('back goes to the last question and keeps its answer',
      (tester) async {
    final closed = await _openTeachPage(tester);
    await tester.tap(find.text('Money out'));
    await _advance(tester);
    await tester.tap(find.text('1000****5678'));
    await _advance(tester);
    await tester.tap(find.text('1,250.00'));
    await _advance(tester);
    expect(find.text('Who got the money?'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('How much money?'), findsOneWidget);
    expect(find.text('AMOUNT'), findsOneWidget, reason: 'the answer stays');

    // The phone's back button does the same.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Which account is it?'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Did money come in or go out?'), findsOneWidget);
    expect(closed.done, isFalse);

    // Back from the first question leaves.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(closed.done, isTrue);
    expect(closed.outcome, isNull);
  });

  testWidgets('stopping asks first once something is answered',
      (tester) async {
    final closed = await _openTeachPage(tester);
    await tester.tap(find.text('Money out'));
    await _advance(tester);

    await tester.tap(find.byTooltip('Stop'));
    await tester.pumpAndSettle();
    expect(find.text('Stop teaching this message?'), findsOneWidget);
    await tester.tap(find.text('Keep going'));
    await tester.pumpAndSettle();
    expect(find.text('Which account is it?'), findsOneWidget);
    expect(closed.done, isFalse);

    await tester.tap(find.byTooltip('Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Stop'));
    await tester.pumpAndSettle();
    expect(closed.done, isTrue);
    expect(closed.outcome, isNull, reason: 'nothing saved');
  });

  testWidgets('"not a payment" closes and says so', (tester) async {
    final closed = await _openTeachPage(tester);
    await tester.tap(find.text("It's not a payment or transfer"));
    await tester.pumpAndSettle();
    expect(closed.done, isTrue);
    expect(closed.outcome, TeachMessageOutcome.notTransaction);
  });

  testWidgets('changing an answer from the check goes straight back to it',
      (tester) async {
    await _openTeachPage(tester);
    await _answerAll(tester);
    expect(find.text('Transaction no.'), findsOneWidget);

    // Drop the reference.
    await tester.tap(find.text('Transaction no.'));
    await tester.pumpAndSettle();
    expect(find.text('Is there a transaction number?'), findsOneWidget);
    await tester.tap(find.text('FT25301XK9'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("There's no number"));
    await tester.pumpAndSettle();
    expect(find.text('Does this look right?'), findsOneWidget);
    expect(find.text('Transaction no.'), findsNothing);

    // Money in after all: the other party is now who it came from.
    expect(find.text('To'), findsOneWidget);
    await tester.tap(find.text('Money out'));
    await tester.pumpAndSettle();
    expect(find.text('Did money come in or go out?'), findsOneWidget);
    await tester.tap(find.text('Money in'));
    await _advance(tester);
    expect(find.text('Does this look right?'), findsOneWidget);
    // On the receipt, and on the message it reads.
    expect(find.text('+1,250.00'), findsWidgets);
    expect(find.text('−1,250.00'), findsNothing);
    expect(find.text('From'), findsOneWidget);
    expect(find.text('Reads 2 of 2 messages like this one'), findsOneWidget);
  });

  testWidgets('a name grows and shrinks a word at a time', (tester) async {
    await _openTeachPage(tester);
    await tester.tap(find.text('Money out'));
    await _advance(tester);
    await tester.tap(find.text('1000****5678'));
    await _advance(tester);
    await tester.tap(find.text('1,250.00'));
    await _advance(tester);
    expect(find.text('Who got the money?'), findsOneWidget);

    await tester.tap(find.text('ABEBE'));
    await tester.pumpAndSettle();
    expect(find.text('TO'), findsOneWidget);
    await tester.tap(find.text('KEBEDE'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ABEBE KEBEDE'), findsOneWidget);
    // The last word again takes it off.
    await tester.tap(find.text('KEBEDE'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ABEBE KEBEDE'), findsNothing);
    expect(find.textContaining('To: ABEBE'), findsOneWidget);
    // And the only word takes the name back.
    await tester.tap(find.text('ABEBE'));
    await tester.pumpAndSettle();
    expect(find.text('TO'), findsNothing);
    // Still on the same question: nothing moves on by itself.
    expect(find.text('Who got the money?'), findsOneWidget);
  });

  testWidgets('a number on the fees question can be "not a fee"',
      (tester) async {
    await _openTeachPage(tester, example: _feesExample, sibling: _feesSibling);
    await tester.tap(find.text('Money out'));
    await _advance(tester);
    await tester.tap(find.text('1,250.00'));
    await _advance(tester);
    await _tapName(tester, ['ABEBE', 'KEBEDE']);
    await tester.tap(find.text('8,408.15'));
    await _advance(tester);

    expect(find.text('Any fees?'), findsOneWidget);
    await tester.tap(find.text('10.00'));
    await tester.pumpAndSettle();
    expect(find.text('Not a fee'), findsNothing, reason: 'nothing to undo yet');
    await tester.tap(find.text('Service fee'));
    await tester.pumpAndSettle();
    expect(find.text('FEE'), findsOneWidget);

    // A second look: it isn't a fee after all.
    await tester.tap(find.text('10.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not a fee'));
    await tester.pumpAndSettle();
    expect(find.text('FEE'), findsNothing);
    // A number tapped by mistake is let go with a second tap.
    await tester.tap(find.text('1.50'));
    await tester.pumpAndSettle();
    expect(find.text('What is 1.50?'), findsOneWidget);
    await tester.tap(find.text('1.50'));
    await tester.pumpAndSettle();
    expect(find.text('What is 1.50?'), findsNothing);
    await tester.tap(find.text('There are no fees'));
    await tester.pumpAndSettle();

    expect(find.text('Does this look right?'), findsOneWidget);
    expect(find.text('Fee'), findsNothing);
    expect(find.text('Reads 2 of 2 messages like this one'), findsOneWidget);
  });

  testWidgets(
      "a number that's in the other messages too can't be the transaction "
      'number', (tester) async {
    await _openTeachPage(
      tester,
      example: _agentExample,
      sibling: _agentSibling,
      more: [_agentThird],
    );
    await _answerUpToReference(tester);

    // The agent's number is in every message. Picked as the transaction
    // number, Totals would keep one payment and drop the rest as copies.
    await tester.tap(find.text('771204'));
    await tester.pumpAndSettle();
    expect(find.text("That's in your other messages too"), findsOneWidget);
    expect(find.text('REF'), findsNothing);
    expect(find.text('Is there a transaction number?'), findsOneWidget);

    await tester.tap(find.text('FT25301XK9'));
    await _advance(tester);
    expect(find.text('Does this look right?'), findsOneWidget);
    expect(find.text('Reads 3 of 3 messages like this one'), findsOneWidget);
  });

  testWidgets(
      "the check won't save a transaction number that repeats, and offers "
      'to pick another or leave it out', (tester) async {
    // With one other message there's no telling at the tap.
    await _openTeachPage(
      tester,
      example: _agentExample,
      sibling: _agentSibling,
    );
    await _answerUpToReference(tester);
    await tester.tap(find.text('771204'));
    await _advance(tester);

    expect(find.text('Does this look right?'), findsOneWidget);
    expect(find.text('Check the transaction number'), findsOneWidget);
    expect(find.textContaining('“771204” is in 2 of these'), findsOneWidget);
    ElevatedButton save() => tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Save'),
        );
    expect(save().onPressed, isNull);

    await tester.tap(find.text('Pick another'));
    await tester.pumpAndSettle();
    expect(find.text('Is there a transaction number?'), findsOneWidget);
    await tester.tap(find.text('FT25301XK9'));
    await _advance(tester);
    expect(find.text('Check the transaction number'), findsNothing);
    expect(find.text('Reads 2 of 2 messages like this one'), findsOneWidget);
    expect(save().onPressed, isNotNull);

    // Or without one.
    await tester.tap(find.text('Transaction no.'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('FT25301XK9'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('771204'));
    await _advance(tester);
    expect(find.text('Check the transaction number'), findsOneWidget);
    await tester.tap(find.text('Leave it out'));
    await tester.pumpAndSettle();
    expect(find.text('Transaction no.'), findsNothing);
    expect(find.text('Reads 2 of 2 messages like this one'), findsOneWidget);
    expect(save().onPressed, isNotNull);
  });

  testWidgets('the answers stay under the message, however long it is',
      (tester) async {
    await _pumpTeachPage(tester, example: _longExample, sibling: _longSibling);
    // An ordinary phone: the message doesn't fit above the answers.
    tester.view.physicalSize = const Size(1080, 1900);
    await tester.pumpAndSettle();
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;

    bool inView(Finder finder) {
      final rect = tester.getRect(finder);
      return rect.top >= 0 && rect.bottom <= screen.height;
    }

    // Part of what scrolls with the message, or not.
    Finder scrolling(Finder finder) =>
        find.ancestor(of: finder, matching: find.byType(ListView));

    // Money in or out, with the hint: all in view, none of it scrolling.
    for (final label in [
      'Show me',
      'Money in',
      'Money out',
      "It's not a payment or transfer",
    ]) {
      expect(inView(find.text(label)), isTrue, reason: label);
      expect(scrolling(find.text(label)), findsNothing, reason: label);
    }
    // The end of the message is a scroll away, under them.
    final lastWord = find.text('Lakeside');
    expect(scrolling(lastWord), findsOneWidget);
    expect(
      tester.getRect(lastWord).top,
      greaterThan(tester.getRect(find.text('Show me')).top),
    );

    // Scrolling the message brings it up, and the answers stay where they are.
    final moneyOut = tester.getRect(find.text('Money out'));
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Money out')), moneyOut);
    expect(
      tester.getRect(lastWord).bottom,
      lessThan(tester.getRect(find.text('Show me')).top),
    );

    await tester.tap(find.text('Money out'));
    await _advance(tester);
    await tester.tap(find.text('5107******011'));
    await _advance(tester);
    await tester.tap(find.text('1,300.00'));
    await _advance(tester);
    await _tapName(tester, ['SELAM', 'BEKELE']);
    // The balance is far down the message: that's a scroll, as it should be.
    await tester.ensureVisible(find.text('86.91'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('86.91'));
    await _advance(tester);

    // What kind of fee a number is: asked under the message too.
    expect(find.text('Any fees?'), findsOneWidget);
    await tester.ensureVisible(find.text('5'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5'));
    await tester.pumpAndSettle();
    for (final label in ['What is 5?', 'Service fee', 'Other charge']) {
      expect(inView(find.text(label)), isTrue, reason: label);
      expect(scrolling(find.text(label)), findsNothing, reason: label);
    }
    await tester.tap(find.text('Service fee'));
    await tester.pumpAndSettle();
    expect(find.text('FEE'), findsOneWidget);
    expect(inView(find.text('Next')), isTrue);
  });

  testWidgets(
      "what's already answered goes grey, so only this question's answers "
      'stand out', (tester) async {
    await _pumpTeachPage(tester, example: _example, sibling: _sibling);
    await tester.tap(find.text('Money out'));
    await _advance(tester);
    await tester.tap(find.text('1000****5678'));
    await _advance(tester);
    expect(find.text('How much money?'), findsOneWidget);

    // The page itself: it stays as the questions change.
    final context = tester.element(find.byType(TeachMessagePage));
    Color? colorOf(String word) =>
        tester.widget<Text>(find.text(word)).style?.color;
    // The chip behind a word of the message.
    Color? chipOf(String word) {
      final chip = tester.widget<AnimatedContainer>(
        find
            .ancestor(
              of: find.text(word),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      return (chip.decoration as BoxDecoration?)?.color;
    }

    // The account was a question ago: still labeled, but grey and chipless.
    expect(find.text('ACCOUNT'), findsOneWidget);
    expect(colorOf('1000****5678'), AppColors.textTertiary(context));
    expect(colorOf('ACCOUNT'), AppColors.textTertiary(context));
    expect(chipOf('1000****5678'), Colors.transparent);
    // A number this question can be answered with has a chip and full ink.
    expect(colorOf('1,250.00'), AppColors.textPrimary(context));
    expect(chipOf('1,250.00'), isNot(Colors.transparent));

    // It can't be picked for this question.
    await tester.tap(find.text('1000****5678'));
    await tester.pumpAndSettle();
    expect(find.text('AMOUNT'), findsNothing);
    expect(find.text('How much money?'), findsOneWidget);

    // The answer to this question is the one that stands out...
    await tester.tap(find.text('1,250.00'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(chipOf('1,250.00'), AppColors.accentFill(context));
    await _advance(tester);
    // ...until the next question, where it steps back as well.
    expect(find.text('Who got the money?'), findsOneWidget);
    expect(colorOf('1,250.00'), AppColors.textTertiary(context));
    expect(chipOf('1,250.00'), Colors.transparent);

    // A number that's taken says whose it is, and isn't picked a second time.
    await _tapName(tester, ['ABEBE', 'KEBEDE']);
    expect(find.text("What's left?"), findsOneWidget);
    await tester.tap(find.text('1,250.00'));
    await tester.pumpAndSettle();
    expect(find.text("That's the amount"), findsOneWidget);
    expect(find.text('BALANCE'), findsNothing);
  });
}

/// A long message, like a bank app's transfer receipt: the fees and the
/// balance are far down, and three lines of footer follow.
String _longMessage(
  String amount,
  String name,
  String time,
  String reference,
  String balance,
) =>
    'Dear Abebe, you have successfully transferred ETB $amount from your '
    'account 5107******011 to $name tele birr account +251911000111 on '
    '2026-12-13 at $time with transaction reference $reference. The service '
    'charge is ETB 5, VAT (15%) ETB 0.75 and DRRF (5%) ETB 0.25. Your current '
    'balance is ETB $balance.\n'
    'Download receipt: https://receipts.example.et/receipt/$reference\n'
    'Share us your feedback: https://forms.example.et/feedback\n'
    'Contact us on: 6333\n'
    'Thank you for using Lakeside Super app';

final _longExample = _longMessage(
    '1,300.00', 'SELAM TESFAYE BEKELE', '09:38:18', '107LTWS2634800WQ', '86.91');
final _longSibling = _longMessage(
    '250.00', 'HANA GIRMA DESTA', '17:02:44', '107LTWS2634911ZK', '1,386.91');

/// Answers [_agentExample] up to "Is there a transaction number?".
Future<void> _answerUpToReference(WidgetTester tester) async {
  await tester.tap(find.text('Money out'));
  await _advance(tester);
  await tester.tap(find.text('1000****5678'));
  await _advance(tester);
  await tester.tap(find.text('1,250.00'));
  await _advance(tester);
  await _tapName(tester, ['ABEBE', 'KEBEDE']);
  await tester.tap(find.text('8,420.15'));
  await _advance(tester);
  // The agent's number is a plain number, so it could be a fee.
  expect(find.text('Any fees?'), findsOneWidget);
  await tester.tap(find.text('There are no fees'));
  await tester.pumpAndSettle();
  expect(find.text('Is there a transaction number?'), findsOneWidget);
}

String _agentMessage(
  String amount,
  String name,
  String date,
  String balance,
  String reference,
) =>
    'Dear Customer, your account 1000****5678 has been debited with ETB '
    '$amount to $name on $date at agent 771204. Balance: ETB $balance. Ref: '
    '$reference';

final _agentExample = _agentMessage(
    '1,250.00', 'ABEBE KEBEDE', '27/10/2026', '8,420.15', 'FT25301XK9');
final _agentSibling = _agentMessage(
    '300.00', 'SELAM CAFE PLC', '26/10/2026', '9,670.15', 'FT25300AB12');
final _agentThird = _agentMessage(
    '75.50', 'HANA GIRMA', '25/10/2026', '9,970.15', 'FT25299ZZ7Q');

const _amharicExample = 'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 1,250.00 ለአበበ ከበደ '
    'ተልኳል። ቀሪ ሂሳብዎ ብር 8,420.15 ነው። ማጣቀሻ FT25301XK9';

const _amharicSibling = 'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 300.00 ለሰላም ካፌ '
    'ተልኳል። ቀሪ ሂሳብዎ ብር 9,670.15 ነው። ማጣቀሻ FT25300AB12';
