import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';

void main() {
  setUp(clearKycAfterOnboarding);
  tearDown(clearKycAfterOnboarding);

  group('KYC after onboarding marker', () {
    test('starts unset', () {
      expect(peekKycAfterOnboarding(), isFalse);
      expect(takeKycAfterOnboarding(), isFalse);
    });

    test('take returns a set marker once and clears it', () {
      markKycAfterOnboarding();
      expect(peekKycAfterOnboarding(), isTrue);
      expect(takeKycAfterOnboarding(), isTrue);
      expect(takeKycAfterOnboarding(), isFalse);
      expect(peekKycAfterOnboarding(), isFalse);
    });

    test('clear drops a set marker', () {
      markKycAfterOnboarding();
      clearKycAfterOnboarding();
      expect(takeKycAfterOnboarding(), isFalse);
    });
  });
}
