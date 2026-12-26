import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_view.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'teach_questions.dart';

/// How a question looks: easy to read, easy to hit, and nothing moves.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Where every word of the message is.
  List<Rect> places(WidgetTester tester) => [
        for (final text in find
            .descendant(
              of: find.byType(TeachMessageWords),
              matching: find.byType(Text),
            )
            .evaluate())
          if (!const {'ACCOUNT', 'AMOUNT', 'TO', 'BALANCE', 'FEE', 'VAT', 'REF'}
                  .contains((text.widget as Text).data) ||
              (text.widget as Text).data == 'VAT')
            tester.getRect(find.byWidget(text.widget)),
      ];

  testWidgets('nothing in the message moves, whatever is picked',
      (tester) async {
    await openQuestions(tester, [
      for (final message in longType) message.replaceAll('VAT', 'Tax'),
    ]);
    await answer(tester, 'Money out');
    final before = places(tester);
    expect(before.length, greaterThan(50));
    Offset topLeft() => tester.getTopLeft(find.byType(TeachMessageWords));
    final origin = topLeft();

    // The question above can take a line more, so from the message itself.
    void expectSame(String when) {
      final now = places(tester);
      final moved = topLeft() - origin;
      for (var i = 0; i < before.length; i++) {
        expect(now[i], before[i].shift(moved), reason: '$when, word $i');
      }
    }

    await answer(tester, '5107******011');
    expectSame('after the account');
    await answer(tester, '1,300.00');
    expectSame('after the amount');
    await press(tester, 'SELAM');
    await press(tester, 'BEKELE');
    expectSame('with the name marked');
    await press(tester, 'Next');
    await answer(tester, '86.91');
    await press(tester, '5');
    await press(tester, '0.75');
    expectSame('with two fees marked');
    await press(tester, 'Show me');
    expectSame('with a hint');
  });

  testWidgets('spaced like the SMS: a space between words, none before a mark',
      (tester) async {
    await openQuestions(tester, [example, sibling]);
    Rect at(String text) => tester.getRect(word(text).first);
    // One space of this font is as wide as a letter.
    expect(at('Customer').left - at('Dear').right, closeTo(15, 0.5));
    expect(at(',').left, closeTo(at('Customer').right, 0.1));
    expect(at('your').left - at(',').right, closeTo(15, 0.5));
    expect(at('1,250.00').left - at('ETB').right, closeTo(15, 0.5));
  });

  testWidgets('a mark never begins a line, and a link fits on the screen',
      (tester) async {
    await openQuestions(
      tester,
      [
        '$example/a/very/long/link/that/goes/on/and/on/and/on/and/on/and/on',
        sibling,
      ],
      size: const Size(320, 2600),
    );
    final message = tester.getRect(find.byType(TeachMessageWords));
    final marks = find.descendant(
      of: find.byType(TeachMessageWords),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text && const {',', '.', ':'}.contains(widget.data),
      ),
    );
    expect(marks, findsWidgets);
    for (var i = 0; i < marks.evaluate().length; i++) {
      final mark = tester.getRect(marks.at(i));
      expect(mark.left, greaterThan(message.left + 15), reason: 'mark $i');
    }
    for (final place in places(tester)) {
      expect(place.right, lessThanOrEqualTo(message.right + 0.1));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a message with ፡ between its words still fits', (tester) async {
    await openQuestions(
      tester,
      [
        'ውድ፡ደንበኛ፡ከሂሳብዎ፡1000****5678፡ብር፡1,250.00፡ለአበበ፡ከበደ፡ተልኳል።ቀሪ፡ሂሳብዎ፡ብር፡'
            '8,420.15፡ነው።',
      ],
      size: const Size(320, 1600),
    );
    expect(tester.takeException(), isNull);
    final message = tester.getRect(find.byType(TeachMessageWords));
    for (final place in places(tester)) {
      expect(place.right, lessThanOrEqualTo(message.right + 0.1));
    }
    await answer(tester, 'Money out');
    await answer(tester, '1000****5678');
    await answer(tester, '1,250.00');
    expect(find.text('Who got the money?'), findsOneWidget);
  });

  testWidgets('the room above a word and the comma after it belong to it',
      (tester) async {
    await openQuestions(tester, longType);
    await answer(tester, 'Money out');
    await answer(tester, '5107******011');
    await answer(tester, '1,300.00');
    await press(tester, "There's no name");
    await answer(tester, '86.91');
    expect(find.text('Any fees?'), findsOneWidget);

    // Lines are close together, so the room between them is somebody's.
    final five = tester.getRect(word('5'));
    await tester.tapAt(five.topCenter - const Offset(0, 8));
    await pass(tester, 420);
    expect(stateOf(tester, '5'), TeachWordState.picked);
    await tester.tapAt(five.bottomCenter + const Offset(0, 2));
    await pass(tester, 420);
    expect(stateOf(tester, '5'), TeachWordState.lit);
    await tester.tapAt(five.centerRight + const Offset(4, 0));
    await pass(tester, 420);
    expect(stateOf(tester, '5'), TeachWordState.picked);

    // A mark beside a word that's been dealt with does nothing.
    final balance = tester.getRect(word('86.91'));
    await tester.tapAt(balance.centerRight + const Offset(4, 0));
    await pass(tester, 420);
    expect(find.textContaining('You tapped'), findsNothing);
  });

  testWidgets('the question stays on top as one line when the message scrolls',
      (tester) async {
    await openQuestions(tester, longType, size: const Size(360, 640));
    await answer(tester, 'Money out');
    const question = 'Which account number is yours?';
    expect(find.text(question), findsOneWidget);
    final bar = tester.getRect(find.byType(LinearProgressIndicator));

    await tester.dragFrom(const Offset(180, 300), const Offset(0, -260));
    await tester.pumpAndSettle();
    final short = find.text(question).last;
    final line = tester.getRect(short);
    expect(line.top, greaterThan(bar.bottom));
    expect(line.top, lessThan(bar.bottom + 40));
    expect(line.height, lessThan(24), reason: 'one line');
    // It's the only one that can be seen.
    final large = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.text(question).first,
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(large.opacity, 0);

    await tester.dragFrom(const Offset(180, 200), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text(question), findsOneWidget);
  });

  testWidgets(
      'what a question is answered with stays in reach, however long '
      'the message is', (tester) async {
    // An ordinary phone: the message doesn't fit above the answers.
    await openQuestions(tester, longType, size: const Size(411, 700));
    bool inView(Finder finder) {
      final rect = tester.getRect(finder);
      return rect.top >= 0 && rect.bottom <= 700;
    }

    Finder scrolling(Finder finder) => find.ancestor(
          of: finder,
          matching: find.ancestor(
            of: find.byType(TeachMessageWords),
            matching: find.byType(SingleChildScrollView),
          ),
        );
    for (final label in [
      'Show me',
      'Money in',
      'Money out',
      'No money came in or went out',
    ]) {
      expect(inView(find.text(label)), isTrue, reason: label);
      expect(scrolling(find.text(label)), findsNothing, reason: label);
    }
    // The end of the message is a scroll away, under them.
    expect(scrolling(word('Lakeside')), findsOneWidget);
    expect(
      tester.getRect(word('Lakeside')).top,
      greaterThan(tester.getRect(find.text('Show me')).top),
    );
    final moneyOut = tester.getRect(find.text('Money out'));
    for (var i = 0; i < 4; i++) {
      await tester.dragFrom(const Offset(200, 300), const Offset(0, -280));
      await tester.pumpAndSettle();
    }
    expect(tester.getRect(find.text('Money out')), moneyOut);
    expect(
      tester.getRect(word('Lakeside')).bottom,
      lessThan(tester.getRect(find.text('Show me')).top),
    );
  });

  testWidgets('a word that a hint or a note covers is scrolled into view',
      (tester) async {
    // A small phone with large text.
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    // One where the marked word isn't in view.
    await openQuestions(
      tester,
      [
        for (final message in longType)
          message.replaceFirst(
            'from your account',
            'with the app of our bank on this day, as you asked us to do, '
                'from your account',
          ),
      ],
      size: const Size(360, 640),
    );
    bool isSeen(String text) {
      final rect = tester.getRect(word(text).first);
      final top = tester.getRect(find.byType(LinearProgressIndicator)).bottom;
      final panel = tester.getRect(find.byIcon(_bulb(tester))).top;
      return rect.top > top && rect.bottom < panel;
    }

    expect(isSeen('from'), isFalse);
    await press(tester, 'Show me');
    await pass(tester, 800);
    expect(isSeen('from'), isTrue);

    await answer(tester, 'Money out');
    await press(tester, 'Show me');
    await pass(tester, 800);
    expect(isSeen('5107******011'), isTrue);
    await tester.tap(word('5107******011'));
    await moveOn(tester);

    // A word near the edge that the note opens over.
    await tester.ensureVisible(word('5107******011'));
    await tester.pumpAndSettle();
    await press(tester, '5107******011');
    await pass(tester, 800);
    expect(find.textContaining('You tapped'), findsOneWidget);
    expect(isSeen('5107******011'), isTrue);
  });

  testWidgets(
      'an old answer further down is scrolled to when its question is '
      'opened again', (tester) async {
    await openQuestions(tester, longType, size: const Size(360, 640));
    await answer(tester, 'Money out');
    await press(tester, "Mine isn't here");
    await answer(tester, '1,300.00');
    await press(tester, "There's no name");
    await tester.ensureVisible(word('86.91'));
    await tester.pumpAndSettle();
    await answer(tester, '86.91');
    expect(find.text('Any fees?'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await pass(tester, 1000);
    expect(find.text('What was your balance?'), findsWidgets);
    expect(
      tester.getRect(word('86.91')).bottom,
      lessThan(tester.getRect(find.text('Show me')).top),
    );
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
        "only this question's answers stand out, and all of it can be read, "
        '${mode.name}', (tester) async {
      await openQuestions(tester, [example, sibling], mode: mode);
      await answer(tester, 'Money out');
      await answer(tester, '1000****5678');
      expect(find.text('How much was the payment?'), findsOneWidget);
      final context = tester.element(find.byType(TeachMessagePage));
      final card = AppColors.cardColor(context);

      // The account was a question ago: named, but grey and with nothing
      // behind it.
      final answered = inkOf(tester, '1000****5678')!;
      expect(answered, AppColors.textAnswered(context));
      expect(inkOf(tester, 'ACCOUNT'), answered);
      expect(fillOf(tester, '1000****5678'), Colors.transparent);
      expect(_contrast(answered, card), greaterThanOrEqualTo(4.5));
      expect(
        _contrast(answered, card),
        lessThan(_contrast(inkOf(tester, 'debited')!, card) / 2),
      );

      // A number this question can be answered with has a line under it.
      final fill = Color.alphaBlend(fillOf(tester, '1,250.00')!, card);
      expect(fill, isNot(card));
      final line = tester
          .widget<ColoredBox>(
            find.descendant(
              of: find
                  .ancestor(
                    of: word('1,250.00'),
                    matching: find.byType(Stack),
                  )
                  .first,
              matching: find.byType(ColoredBox),
            ),
          )
          .color;
      expect(
        _contrast(Color.alphaBlend(line, card), card),
        greaterThanOrEqualTo(3),
      );
      expect(
        _contrast(Color.alphaBlend(line, fill), fill),
        greaterThanOrEqualTo(3),
      );
      expect(
        find.descendant(
          of: find
              .ancestor(of: word('debited'), matching: find.byType(Stack))
              .first,
          matching: find.byType(ColoredBox),
        ),
        findsNothing,
      );

      // The ring of "Show me".
      await press(tester, 'Show me');
      await pass(tester, 2000);
      final ring = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find
                  .ancestor(
                    of: word('1,250.00'),
                    matching: find.byType(Stack),
                  )
                  .first,
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => (box.decoration as BoxDecoration).border)
          .nonNulls
          .single as Border;
      expect(
        _contrast(Color.alphaBlend(ring.top.color, card), card),
        greaterThanOrEqualTo(3),
      );

      // The answer is the one that stands out...
      await tester.tap(word('1,250.00'));
      await pass(tester, 300);
      expect(fillOf(tester, '1,250.00'), AppColors.accentFill(context));
      expect(inkOf(tester, 'AMOUNT'), AppColors.accentFill(context));
      expect(
        _contrast(inkOf(tester, 'AMOUNT')!, card),
        greaterThanOrEqualTo(4.5),
      );
      await moveOn(tester);
      // ...until the next question, where it steps back as well.
      expect(find.text('Who got the money?'), findsOneWidget);
      expect(stateOf(tester, '1,250.00'), TeachWordState.answered);
    });
  }

  test('tokens are never lost between the lines', () {
    // What the view shows is what the SMS says.
    final tokens = SmsTokenizer.tokenize(example);
    expect(tokens.map((token) => token.text).join(), example);
  });
}

IconData _bulb(WidgetTester tester) => tester
    .widget<Icon>(
      find.descendant(
        of: find.ancestor(
          of: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data == 'Show me' || widget.data == 'Hide hint'),
          ),
          matching: find.byWidgetPredicate((widget) => widget is TextButton),
        ),
        matching: find.byType(Icon),
      ),
    )
    .icon!;

double _contrast(Color a, Color b) {
  final (one, other) = (a.computeLuminance(), b.computeLuminance());
  return (math.max(one, other) + 0.05) / (math.min(one, other) + 0.05);
}
