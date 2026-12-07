import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/normalize_referral_code.dart';
import 'package:realunit_wallet/packages/io/parse_install_referrer.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';

/// Every parser entry point for outside text (links, pasted text, the install
/// referrer) works on at most [kReferralInputMaxLength] characters and within
/// [kReferralParseStepBudget] parser steps. The tests count steps instead of
/// measuring time.
void main() {
  final overlong = '${'.' * kReferralInputMaxLength}X';
  final overlongUnderscores = 'https://realunit.app/invite/A${'_' * kReferralInputMaxLength}X';

  final entryPoints = <String, String? Function(String)>{
    'normalizeReferralCode': normalizeReferralCode,
    'referralCodeFromInput': referralCodeFromInput,
    'referralPasteFieldText': referralPasteFieldText,
    'referralCodeFromPathRemainder': referralCodeFromPathRemainder,
    'parseInviteCodeFromReferrer': (value) => parseInviteCodeFromReferrer('invite=$value'),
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

    test('foldReferralPastedText', () {
      expect(foldReferralPastedText(overlong), isEmpty);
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
      expect(parseInviteCodeFromReferrer(referrer), 'AB12CD');
    });

    test('trailing punctuation is still removed', () {
      expect(normalizeReferralCode('AB12CD${'.' * 1000}'), 'AB12CD');
      expect(referralCodeFromInput('https://realunit.app/invite/AB12CD${'!' * 1000}'), 'AB12CD');
      expect(
        referralCodeFromInput('Join: https://realunit.app/invite/AB12CD${'_' * 1000};!!abc'),
        'AB12CD',
      );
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

  group('nested links stay within the parser step budget', () {
    // Each nesting level used to try the inner value twice, doubling the work
    // per level. Inputs stay under kReferralInputMaxLength.
    final nested = <String, String>{
      'invite/ prefixes': '${'invite/' * 50}!',
      '/invite/ prefixes': '${'/invite/' * 45}!',
      'nested invite links': '${'https://realunit.app/invite/' * 14}!',
      'encoded nested invite links': '${'https%3A%2F%2Frealunit.app%2Finvite%2F' * 10}!',
    };

    nested.forEach((name, input) {
      test(name, () {
        expect(input.length, lessThanOrEqualTo(kReferralInputMaxLength));

        referralCodeFromInput(input);
        expect(referralParseStepsTaken, lessThanOrEqualTo(kReferralParseStepBudget));

        parseInviteCodeFromReferrer('invite=$input');
        expect(referralParseStepsTaken, lessThanOrEqualTo(kReferralParseStepBudget));

        extractReferralInviteCode(Uri.parse('realunit-wallet://invite/$input'));
        expect(referralParseStepsTaken, lessThanOrEqualTo(kReferralParseStepBudget));
      });
    });

    test('a few nesting levels stay well below the budget', () {
      // Before the budget and the single retry, the work grew exponentially
      // with the nesting depth.
      referralCodeFromInput('${'invite/' * 13}!');
      expect(referralParseStepsTaken, lessThan(kReferralParseStepBudget ~/ 2));
    });

    test('ordinary links use only a few steps and keep their code', () {
      expect(referralCodeFromInput('https://realunit.app/invite/AB12CD'), 'AB12CD');
      expect(referralParseStepsTaken, lessThan(20));
      expect(
        referralCodeFromInput(
          'https://l.facebook.com/l.php?u=https%3A%2F%2Frealunit.app%2Finvite%2FAB12CD',
        ),
        'AB12CD',
      );
      expect(referralParseStepsTaken, lessThan(kReferralParseStepBudget));
    });
  });

  group('nested links whose code decodes to nothing', () {
    // The decoded remainder differs from the raw one, gives no code, and the
    // raw remainder is parsed once more as a link.
    final empty = <String>[
      'https://realunit.app/invite/%20',
      'https://realunit.app/invite/%2F',
      'https://realunit.app/invite/%3F',
      'https://realunit.app/invite/%E2%80%8B',
      'realunit-wallet://invite/%20',
      'https://realunit.app/invite?code=%20',
    ];

    for (final remainder in empty) {
      test(remainder, () {
        expect(referralCodeFromPathRemainder(remainder), isNull);
        expect(referralParseStepsTaken, lessThanOrEqualTo(kReferralParseStepBudget));
      });
    }

    test('the same links with a code keep it', () {
      expect(referralCodeFromPathRemainder('https://realunit.app/invite/AB12CD%20'), 'AB12CD');
      expect(referralCodeFromPathRemainder('https://realunit.app/invite/AB12CD%2Fx'), 'AB12CD');
      expect(referralCodeFromPathRemainder('realunit-wallet://invite/AB12CD%20x'), 'AB12CD');
    });
  });

  group('trailing characters at the input limit', () {
    test('a long run that is not at the end is kept', () {
      expect(normalizeReferralCode('${'.' * 2000}X'), '.' * kReferralCodeMaxLength);
      expect(referralCodeFromInput('Join: https://realunit.app/invite/AB${'!' * 1900}'), 'AB');
    });
  });
}
