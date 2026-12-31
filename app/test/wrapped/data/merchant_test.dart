import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_merchant.dart';

void main() {
  test('bank purchase formats disqualify even plausible personal names', () {
    for (final body in [
      'Account **2 has been debited for Sara Alemu with ETB 20',
      'Receipt https://example.invalid/BranchReceipt/ABC',
      'You paid ETB 10 for goods purchased from Hana',
      'You paid ETB 10 to Hana with Payment number 27',
      'with Payment reference number 45',
      'You have paid 10 Birr to Sara Alemu on Monday',
      'Confirmed. Ksh20.00 paid to Sara Alemu',
      'You have bought a Safaricom bundle for Hana',
      'Paid for fuel purchased from Hana for plate number AA',
      'You bought 20Br. of Airtime for Sara',
      'Br.Br Ticket purchase with reference',
      'made 20Br. payment for Sara',
      'Merchant payment of 100 ETB to Hana.',
      'To Till No. 12345',
      'Telecom Bill of ETB 30',
      'Due to POS TRANSACTION at Sara',
      'P.O.S. debit at Sara',
      'Online payment successful',
      'Your e-commerce payment was successful',
      'ETB 100 is Locked From Your Account Number 01',
      'Utility Payment successful.',
      'Paid 100 Birr school fees',
      'Receipt https://example.invalid/?voucher=123',
      'using your telebirr account via SantimPay',
      'for using Apollo QR payment',
      'meeshaa bittaniif, lakkoofsa nagahee',
      'ለእቃ ግዢ',
      'የዕቃ ግዥ',
      'ለመግዛት 100 ብር',
      'የነዳጅ ግብይት',
      'ላደረጉት ግብይት 100 ብር',
      'ቢል ክፍያ ፈፅመዋል',
      'ለነጋዴው',
      'በቲል ቁጥር',
      'ለሸቀጦች',
      'የውሃ ክፍያ',
      'የሳፋሪኮም ጥቅል ገዝተዋል',
      'ትኬት',
      'በፖስ',
      'ከፍለዋል',
      'ከፍሏል',
      'ለሀና 100ብር በግብይት ቁጥር፡ 123 የአገልግሎት ክፍያ 2ብር ተጠናቋል',
    ]) {
      expect(isWrappedMerchantPayment(body), isTrue);
    }
  });

  test('transfers, deposits and their service charges are not purchases', () {
    for (final body in [
      'You have successfully transferred ETB 100 to Hana. Service charge 2',
      'Your account was debited with ETB 100 and transfered to Hana.',
      'Transfer sent to Sara. Transaction number is ABC. Deposit posted.',
      'You have transferred ETB 20. No service fee until tomorrow.',
      'Hana was sent 100 Birr. Transaction Fee 1 Birr. M-PESA balance',
      'ወደ ሀና በተሳካ ሁኔታ አስተላልፈዋል የአገልግሎት ክፍያ 2ብር',
      'ወደ ሀና ልከዋል ማስተላለፍ ክፍያ 1 ብር',
      'በ IPS አስተላልፈዋል ቀሪ ሂሳብ 100 ብር',
    ]) {
      expect(isWrappedMerchantPayment(body), isFalse);
    }
  });
}
