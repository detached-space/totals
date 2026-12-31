import 'package:flutter_test/flutter_test.dart';
import 'package:totals/data/all_banks_from_assets.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/utils/bank_name_search.dart';

final List<Bank> _banks = [
  ...AllBanksFromAssets.getAllBanks(),
  // Named by the user.
  Bank(
    id: 10000,
    name: 'ኦሞ ባንክ',
    shortName: 'ኦሞ ባንክ',
    codes: const ['8397'],
    image: '',
  ),
];

List<String> _found(String query) => [
      for (final bank in _banks)
        if (bankMatchesSearch(bank, query)) bank.name,
    ];

void main() {
  test('the search finds English names, sender names and Amharic ones', () {
    expect(_found('dash'), ['Dashen Bank']);
    expect(_found('CBE'), ['Commercial Bank Of Ethiopia', 'CBE Birr']);
    expect(_found('ዳሽን'), ['Dashen Bank']);
    expect(_found('ዳሽን ባንክ'), ['Dashen Bank']);
    // Only its SMS call it that.
    expect(_found('OIB'), ['Oromia Bank']);
    expect(_found('127'), ['Telebirr']);
    expect(_found('m pesa'), ['M Pesa', 'M-Pesa']);
    expect(_found('ኦሞ'), ['ኦሞ ባንክ']);
    expect(_found('8397'), ['ኦሞ ባንክ']);
    expect(_found('no such bank'), isEmpty);
    expect(_found(' '), hasLength(_banks.length));
  });

  test('an Amharic name typed with another letter for the same sound', () {
    for (final typed in ['ዓባይ', 'አባይ', 'ኣባይ', 'ዐባይ']) {
      expect(_found(typed), ['Abay Bank'], reason: typed);
    }
    for (final typed in ['ፀሐይ', 'ጸሀይ', 'ፀሃይ', 'ጸሓይ', 'ጸኀይ', 'ፀኃይ']) {
      expect(_found(typed), ['Tsehay Bank'], reason: typed);
    }
    for (final typed in ['ህብረት', 'ኅብረት', 'ሕብረት']) {
      expect(_found(typed), contains('Hibret Bank'), reason: typed);
    }
    // Letters that sound different stay different.
    expect(bankSearchKey('ሠራ'), bankSearchKey('ሰራ'));
    expect(bankSearchKey('ሸራ'), isNot(bankSearchKey('ሰራ')));
    expect(bankSearchKey('ሀ'), isNot(bankSearchKey('ሁ')));
  });

  test('a typed name that is already in the list', () {
    String? called(String name) => bankCalled(name, _banks)?.name;
    expect(called('Dashen'), 'Dashen Bank');
    expect(called('dashen bank '), 'Dashen Bank');
    expect(called('ዳሽን ባንክ'), 'Dashen Bank');
    expect(called('ዳሽን'), 'Dashen Bank');
    expect(called('CBE'), 'Commercial Bank Of Ethiopia');
    expect(called('Abyssinia'), 'Bank Of Abyssinia');
    expect(called('አባይ ባንክ'), 'Abay Bank');
    expect(called('ኦሞ ባንክ'), 'ኦሞ ባንክ');
    // Only the whole name: these can be banks of their own.
    expect(called('Dashen Savings'), isNull);
    expect(called('Omo Bank'), isNull);
    expect(called('Bank'), isNull);
    expect(called('ባንክ'), isNull);
    expect(called('  '), isNull);
  });
}
