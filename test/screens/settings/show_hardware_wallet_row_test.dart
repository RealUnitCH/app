import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/screens/settings/settings_page.dart';

void main() {
  group('showHardwareWalletRow', () {
    test('true while the current software wallet has no BitBox, regardless of balance', () {
      expect(showHardwareWalletRow(softwareCurrent: true, bitboxPaired: false), isTrue);
      expect(showHardwareWalletRow(softwareCurrent: true, bitboxPaired: true), isFalse);
    });

    test('false while the current wallet is not a software wallet', () {
      expect(showHardwareWalletRow(softwareCurrent: false, bitboxPaired: false), isFalse);
      expect(showHardwareWalletRow(softwareCurrent: false, bitboxPaired: true), isFalse);
    });
  });

  group('showMoveBalanceRow', () {
    test('true only when both wallets exist', () {
      expect(showMoveBalanceRow(hasSoftware: true, hasBitbox: true), isTrue);
      expect(showMoveBalanceRow(hasSoftware: true, hasBitbox: false), isFalse);
      expect(showMoveBalanceRow(hasSoftware: false, hasBitbox: true), isFalse);
    });
  });
}
