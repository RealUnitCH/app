import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/normalize_referral_code.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';

/// Every parser entry point for outside text (links, pasted text, the install
/// referrer) works on at most [kReferralInputMaxLength] characters, and the
/// paste parser within [kReferralParseStepBudget] parser steps. The tests
/// count steps instead of measuring time.
void main() {
  final overlong = '${'.' * kReferralInputMaxLength}X';
  final overlongUnderscores = 'https://realunit.app/invite/A${'_' * kReferralInputMaxLength}X';

  final entryPoints = <String, String? Function(String)>{
    'normalizeReferralCode': normalizeReferralCode,
    'referralCodeFromInput': referralCodeFromInput,
    'referralPasteFieldText': referralPasteFieldText,
    'readInstallReferrer': (value) => readInstallReferrer('invite=$value').code,
    'extractReferralInviteCode (custom scheme)': (value) =>
        extractReferralInviteCode(Uri.parse('realunit-wallet://invite/$value')),
    'extractReferralInviteCode (https)': (value) =>
        extractReferralInviteCode(Uri.parse('https://realunit.app/invite/$value')),
  };

  group('text longer than kReferralInputMaxLength carries no code', () {
    entryPoints.forEach((name, parse) {
      test(name, () {
        expect(parse('AB12CD${' ' * kReferralInputMaxLength}'), isNull);
        expect(parse(overlong), isNull);
      });
    });

    test('referralCodeFromInput with a long underscore run', () {
      expect(referralCodeFromInput(overlongUnderscores), isNull);
    });
  });

  group('text up to the limit still yields its code', () {
    test('a share message with a link', () {
      final message = 'Join me: https://realunit.app/invite/AB12CD ${'x' * 1900}';
      expect(message.length, lessThanOrEqualTo(kReferralInputMaxLength));
      expect(referralCodeFromInput(message), 'AB12CD');
      expect(referralPasteFieldText(message), 'AB12CD');
    });

    test('an install referrer', () {
      final referrer = 'invite=AB12CD&utm_content=${'x' * 1900}';
      expect(referrer.length, lessThanOrEqualTo(kReferralInputMaxLength));
      expect(readInstallReferrer(referrer).code, 'AB12CD');
    });

    test('trailing punctuation is removed from typed text, not from a link', () {
      expect(normalizeReferralCode('AB12CD${'.' * 1000}'), 'AB12CD');
      expect(referralCodeFromInput('https://realunit.app/invite/AB12CD${'!' * 1000}'), isNull);
    });
  });

  group('very long text is not parsed', () {
    final huge = '${'.' * 64000}X';

    entryPoints.forEach((name, parse) {
      test(name, () {
        expect(parse(huge), isNull);
      });
    });

    test('normalizeReferralCode stops before the first parser step', () {
      expect(normalizeReferralCode(huge), isNull);
      expect(referralParseStepsTaken, 1);
    });
  });

  group('nested input stays within the parser step budget', () {
    // Inputs stay under kReferralInputMaxLength.
    final nested = <String, String>{
      'invite/ prefixes': '${'invite/' * 50}!',
      '/invite/ prefixes': '${'/invite/' * 45}!',
      'nested invite links': '${'https://realunit.app/invite/' * 14}!',
      'encoded nested invite links': '${'https%3A%2F%2Frealunit.app%2Finvite%2F' * 10}!',
      'wrapped links': 'https://l.example/?u=${'https%3A%2F%2Fl.example%2F%3Fu%3D' * 20}x',
    };

    nested.forEach((name, input) {
      test(name, () {
        expect(input.length, lessThanOrEqualTo(kReferralInputMaxLength));

        expect(referralCodeFromInput(input), isNull);
        expect(referralParseStepsTaken, lessThanOrEqualTo(kReferralParseStepBudget));
        expect(readInstallReferrer('invite=$input').code, isNull);
        expect(extractReferralInviteCode(Uri.parse('realunit-wallet://invite/$input')), isNull);
      });
    });

    test('ordinary input uses only a few steps and keeps its code', () {
      expect(referralCodeFromInput('https://realunit.app/invite/AB12CD'), 'AB12CD');
      expect(
        referralCodeFromInput(
          'https://l.facebook.com/l.php?u=https%3A%2F%2Frealunit.app%2Finvite%2FAB12CD',
        ),
        'AB12CD',
      );
      expect(referralParseStepsTaken, lessThan(kReferralParseStepBudget));
    });
  });

  group('codes are never cut to the maximum length', () {
    test('33 characters are rejected', () {
      expect(normalizeReferralCode('A' * (kReferralCodeMaxLength + 1)), isNull);
      expect(referralCodeFromInput('A' * (kReferralCodeMaxLength + 1)), isNull);
      expect(normalizeReferralCode('${'.' * 2000}X'), isNull);
    });

    test('32 characters are kept', () {
      expect(normalizeReferralCode('A' * kReferralCodeMaxLength), 'A' * kReferralCodeMaxLength);
    });
  });
}
