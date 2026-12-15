/// SMS patterns and banks users create themselves.
class CustomPatternConstants {
  CustomPatternConstants._();

  /// Banks made up by users (not in the catalog) get ids from here, far above
  /// any official bank id, so a bank added to banks.json later can't collide.
  static const int firstCustomBankId = 10000;

  static const String customBankImage = 'assets/images/custom_bank.png';

  static bool isCustomBankId(int id) => id >= firstCustomBankId;
}
