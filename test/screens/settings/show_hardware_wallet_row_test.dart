import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/screens/settings/settings_page.dart';

void main() {
  group('showHardwareWalletRow', () {
    test('true while the current software wallet is the only one, regardless of balance', () {
      expect(showHardwareWalletRow(softwareCurrent: true, onlyWallet: true), isTrue);
      expect(showHardwareWalletRow(softwareCurrent: true, onlyWallet: false), isFalse);
    });

    test('false while the current wallet is not a software wallet', () {
      expect(showHardwareWalletRow(softwareCurrent: false, onlyWallet: true), isFalse);
      expect(showHardwareWalletRow(softwareCurrent: false, onlyWallet: false), isFalse);
    });
  });
}
