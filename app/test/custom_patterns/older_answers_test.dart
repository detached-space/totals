import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/older_answers.dart';
import 'package:totals/services/unfinished_imports.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

CustomSmsPattern _pattern(int number, {int bankId = listedBankId}) =>
    CustomSmsPattern(
      bankId: bankId,
      senderId: 'COOPayEBIRR',
      regex: 'type $number: ETB (?<amount>\\d+)',
      type: 'DEBIT',
      skeleton: '',
      hasAccount: false,
      exampleBody: 'type $number: ETB 5',
      createdAt: DateTime(2026, 11, 1),
    );

Future<List<String>> _kept([int bankId = listedBankId]) async => [
      for (final pattern in await OlderAnswers.of(bankId))
        pattern.regex.split(':').first,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_older_answers_test'));
  setUp(freshPhone);

  test('kept per bank, each one once, and not without end', () async {
    await OlderAnswers.keep([_pattern(1), _pattern(1, bankId: 4)]);
    await OlderAnswers.keep([_pattern(2)]);
    await OlderAnswers.keep([_pattern(1)]);
    expect(await _kept(), ['type 2', 'type 1']);
    expect(await _kept(4), ['type 1']);

    for (var number = 3; number <= 60; number++) {
      await OlderAnswers.keep([_pattern(number)]);
    }
    expect(await _kept(), hasLength(50));
    expect((await _kept()).last, 'type 60');
    expect(await _kept(4), ['type 1'], reason: "another bank's stay");
  });

  test('what was taught is cleared: nothing of it is kept', () async {
    final repository = CustomSmsPatternRepository();
    await addAccount(listedBankId, '1000123455678');
    await repository.insertPattern(_pattern(1));
    await repository.insertPattern(_pattern(2));
    final service = CustomPatternService.instance;
    final patterns = await repository.getPatterns();
    await service.deletePattern(patterns.first);
    await UnfinishedImports.addTaught(listedBankId, saved: [patterns.last]);
    // Something else changed, say a backup was restored.
    await service.refreshAfterRestore();
    expect(await _kept(), ['type 1']);
    expect(await UnfinishedImports.left(), hasLength(1));

    // Clear Data empties the table and says so.
    await repository.deletePattern(patterns.last.id!);
    await service.refreshAfterRestore();
    expect(await _kept(), isEmpty);
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('without an account there are no payments they could have read',
      () async {
    final repository = CustomSmsPatternRepository();
    await repository.insertPattern(_pattern(1));
    await CustomPatternService.instance
        .deletePattern((await repository.getPatterns()).single);
    expect(await _kept(), isEmpty);
  });
}
