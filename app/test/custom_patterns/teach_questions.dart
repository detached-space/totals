import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_message_view.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/services/custom_pattern_service.dart';

/// Opens the questions on made-up messages and answers them, for the tests of
/// the question page.

const example = 'Dear Customer, your account 1000****5678 has been debited '
    'with ETB 1,250.00 to ABEBE KEBEDE on 27/10/2026. Balance: ETB 8,420.15. '
    'Ref: FT25301XK9\nThank you for banking with us. '
    'https://bank.example.et/receipt/FT25301XK9';

const sibling = 'Dear Customer, your account 1000****5678 has been debited '
    'with ETB 300.00 to SELAM CAFE PLC on 26/10/2026. Balance: ETB 9,670.15. '
    'Ref: FT25300AB12\nThank you for banking with us. '
    'https://bank.example.et/receipt/FT25300AB12';

/// A long message, like a bank app's transfer receipt: the fees and the
/// balance are far down, and four lines of footer follow.
String longMessage(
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

final longType = [
  longMessage('1,300.00', 'SELAM TESFAYE BEKELE', '09:38:18',
      '107LTWS2634800WQ', '86.91'),
  longMessage(
      '250.00', 'HANA GIRMA DESTA', '17:02:44', '107LTWS2634911ZK', '1,386.91'),
  longMessage(
      '75.50', 'DAWIT ALEMU KASSA', '11:20:05', '107LTWS2634702AB', '1,642.91'),
];

/// A transfer with three charges and a total.
String feesMessage(
  String amount,
  String name,
  String fee,
  String vat,
  String other,
  String total,
  String balance,
) =>
    'Dear Customer, You have transferred ETB $amount to $name on 27/10/2026. '
    'Your account has been debited with a S.charge of ETB $fee and VAT(15%) '
    'of ETB $vat and Disaster Recovery (5%) of ETB $other with a total of '
    'ETB $total. Your Current Balance is ETB $balance.';

final feesType = [
  feesMessage('1,250.00', 'ABEBE KEBEDE', '10.00', '1.50', '0.50', '1,262.00',
      '8,408.15'),
  feesMessage(
      '300.00', 'SELAM CAFE PLC', '5.00', '0.75', '0.25', '306.00', '9,670.15'),
];

final amharicType = [
  'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 1,250.00 ለአበበ ከበደ ተልኳል። ቀሪ ሂሳብዎ ብር '
      '8,420.15 ነው። ማጣቀሻ FT25301XK9',
  'ውድ ደንበኛ ከሂሳብዎ 1000****5678 ብር 300.00 ለሰላም ካፌ ተልኳል። ቀሪ ሂሳብዎ ብር '
      '9,670.15 ነው። ማጣቀሻ FT25300AB12',
];

final siinqee = Bank(
  id: 28,
  name: 'Siinqee Bank',
  shortName: 'Siinqee',
  codes: const ['SIINQEE'],
  image: 'assets/images/siinqee.png',
);

/// The questions about the first message of [type]. Each is a day older than
/// the one before it, from 27 October 2026 on.
TeachMessagePage questionPage(
  List<String> type, {
  List<String> elsewhere = const [],
  bool leftOver = false,
}) {
  InboxSms sms(String body, int daysAgo) => InboxSms(
        address: 'SIINQEE',
        body: body,
        date: DateTime(2026, 10, 27 - daysAgo),
      );
  final messages = [
    for (final (index, body) in type.indexed) sms(body, index),
  ];
  final others = [for (final body in elsewhere) sms(body, 0)];
  return TeachMessagePage(
    source: TeachSource(
      key: 'sender:siinqee',
      bank: null,
      address: 'SIINQEE',
      messages: [...messages, ...others],
      transactionLikeCount: messages.length,
      patternCount: 0,
    ),
    bank: siinqee,
    example: messages.first,
    siblings: messages.skip(1).toList(),
    leftOver: leftOver,
    unreadElsewhere: others,
  );
}

/// What the questions closed with.
class Closed {
  bool done = false;
  TeachMessageResult? result;
}

/// A page whose "Start", at the bottom like on the bank's page, opens the
/// questions. By default on a phone so tall that nothing has to scroll.
Future<Closed> showStart(
  WidgetTester tester,
  TeachMessagePage page, {
  Size size = const Size(415, 1385),
  ThemeMode mode = ThemeMode.light,
}) async {
  final closed = Closed();
  final theme = ThemeProvider(initialThemeMode: mode);
  addTearDown(theme.dispose);
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeProvider>.value(
      key: UniqueKey(),
      value: theme,
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        themeMode: mode,
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: ElevatedButton(
                    style: teachPrimaryButtonStyle(context),
                    onPressed: () async {
                      closed.result = await Navigator.of(context).push(
                        MaterialPageRoute<TeachMessageResult>(
                          builder: (_) => page,
                        ),
                      );
                      closed.done = true;
                    },
                    child: const Text('Start'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return closed;
}

Future<Closed> openQuestions(
  WidgetTester tester,
  List<String> type, {
  List<String> elsewhere = const [],
  bool leftOver = false,
  Size size = const Size(415, 1385),
  ThemeMode mode = ThemeMode.light,
}) async {
  final closed = await showStart(
    tester,
    questionPage(type, elsewhere: elsewhere, leftOver: leftOver),
    size: size,
    mode: mode,
  );
  await tester.tap(find.text('Start'));
  await tester.pumpAndSettle();
  return closed;
}

/// A word of the message on the question.
Finder word(String text) => find.descendant(
      of: find.byType(TeachMessageWords),
      matching: find.text(text),
    );

/// The ink of a word, or of the small name above one.
Color? inkOf(WidgetTester tester, String text) =>
    tester.widget<Text>(word(text).first).style?.color;

/// What is behind a word.
Color? fillOf(WidgetTester tester, String text) {
  final behind = tester.widget<AnimatedContainer>(
    find
        .descendant(
          of: find
              .ancestor(of: word(text).first, matching: find.byType(Stack))
              .first,
          matching: find.byType(AnimatedContainer),
        )
        .first,
  );
  return (behind.decoration as BoxDecoration?)?.color;
}

/// Whether [text] is just a word, can be the answer to this question, is it,
/// or is the answer to another one.
TeachWordState stateOf(WidgetTester tester, String text) {
  final context = tester.element(find.byType(TeachMessagePage));
  if (fillOf(tester, text) == AppColors.accentFill(context)) {
    return TeachWordState.picked;
  }
  if (inkOf(tester, text) == AppColors.textAnswered(context)) {
    return TeachWordState.answered;
  }
  return fillOf(tester, text) == Colors.transparent
      ? TeachWordState.plain
      : TeachWordState.lit;
}

/// Lets [milliseconds] pass, frame by frame.
Future<void> pass(WidgetTester tester, int milliseconds) async {
  for (var left = milliseconds; left > 0; left -= 20) {
    await tester.pump(Duration(milliseconds: left < 20 ? left : 20));
  }
}

/// Waits until the next question has come by itself.
Future<void> moveOn(WidgetTester tester) async {
  await pass(tester, 900);
  await tester.pumpAndSettle();
}

/// Answers a question with one tap on [text], a word or a card.
Future<void> answer(WidgetTester tester, String text) async {
  final inMessage = word(text);
  await tester.tap(
    inMessage.evaluate().isEmpty ? find.text(text) : inMessage.first,
  );
  await moveOn(tester);
}

/// Taps a button, or a word of a question that waits for more.
Future<void> press(WidgetTester tester, String text) async {
  final inMessage = word(text);
  await tester.tap(
    inMessage.evaluate().isEmpty ? find.text(text) : inMessage.first,
  );
  // Two quick taps on one thing count as one.
  await pass(tester, 420);
  await tester.pumpAndSettle();
}

/// The first and the last word of the name, and Next.
Future<void> answerName(WidgetTester tester, String first, String last) async {
  await press(tester, first);
  if (last != first) await press(tester, last);
  await press(tester, 'Next');
}

/// Answers every question about [example] the usual way, up to the last page.
Future<void> answerAll(WidgetTester tester) async {
  await answer(tester, 'Money out');
  await answer(tester, '1000****5678');
  await answer(tester, '1,250.00');
  await answerName(tester, 'ABEBE', 'KEBEDE');
  await answer(tester, '8,420.15');
  await answer(tester, 'FT25301XK9');
  expect(find.text('Is this right?'), findsOneWidget);
}
