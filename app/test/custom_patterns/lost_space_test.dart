import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// When a long SMS arrives, a space can get lost where two of its parts meet.
/// That copy is on Failed Parsings and under a payment; the one in the phone's
/// inbox is whole. The questions have to be about the whole one, or what is
/// taught reads nothing else.

const _names = ['HANA TOLA', 'ABEL KASA', 'SARA ALEM', 'EDEN GIRM'];

String _body(int i) =>
    'Dear Abebe, you have transferred ETB ${120 + i}.00 from your account '
    '1000****5678 to ${_names[i % 4]} using the Riverside Bank app. The '
    'service charge is ETB 5.00. Now your balance is ETB ${900 - i}.50. Ref: '
    'FT2611${20 + i}AB. Thank you for banking with Riverside Bank.';

final String _arrived = _body(0).replaceFirst('Now your', 'Nowyour');

final _inbox = [
  for (var i = 0; i < 6; i++) sms('CBO', _body(i), DateTime(2026, 12, 20 - i, 9)),
];

const _taps = {
  SmsTemplateField.account: '1000****5678',
  SmsTemplateField.amount: '120.00',
  SmsTemplateField.counterparty: 'HANA TOLA',
  SmsTemplateField.fee: '5.00',
  SmsTemplateField.balance: '900.50',
  SmsTemplateField.reference: 'FT261120AB',
};

Future<TeachSource> _source() => CustomPatternService.instance
    .sourceForMessage(address: 'CBO', body: _arrived);

Future<void> _phone() async {
  await freshPhone(_inbox);
  await seedListedBank();
  await addAccount(listedBankId, '1000123455678');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_lost_space_test'));

  screenTest('"Teach Totals" on Failed Parsings teaches the whole type',
      (tester) async {
    final source = (await tester.runAsync(() async {
      await _phone();
      await FailedParseRepository().add(
        FailedParse(
          address: 'CBO',
          body: _arrived,
          reason: FailedParse.noMatchingPatternReason,
          timestamp: _inbox.first.date!.toIso8601String(),
        ),
      );
      return _source();
    }))!;
    await openPage(
      tester,
      TeachKindsPage(
        source: source,
        bank: source.bank!,
        initialExampleBody: _arrived,
      ),
      size: const Size(1080, 2340),
    );
    await settle(tester, shown: question);
    expect(questionPage(tester).example.body, _body(0));
    expect(find.text('CBO · 6 messages like this one'), findsOneWidget);

    await answerAndSave(tester, _taps);
    await settle(
      tester,
      gone: question,
      shown: find.text('Saved. 6 payments added.'),
    );
    expect(
      find.text('Totals can read all 6 payment messages.'),
      findsOneWidget,
    );
    expect(await tester.runAsync(payments), hasLength(6));
    // It waited under the copy that lost a space, and is done with as well.
    expect(await tester.runAsync(FailedParseRepository().getAll), isEmpty);
  });

  test('"Fix it" asks about the whole copy, with the others of its type',
      () async {
    await _phone();
    final question = await CustomPatternService.instance.questionAbout(
      bankId: listedBankId,
      address: 'CBO',
      body: _arrived,
    );
    expect(question!.example.body, _body(0));
    expect(question.siblings, hasLength(5));
    expect(question.unreadElsewhere, isEmpty);
  });
}
