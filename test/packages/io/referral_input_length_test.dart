import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/normalize_referral_code.dart';
import 'package:realunit_wallet/packages/io/parse_install_referrer.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';

/// Every parser entry point for outside text (links, pasted text, the install
/// referrer) works on at most [kReferralInputMaxLength] characters, and the
/// time it takes does not grow with the length of the text.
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

  group('very long text returns at once', () {
    final huge = '${'.' * 64000}X';
    final hugeUnderscores = 'https://realunit.app/invite/A${'_' * 64000}X';

    entryPoints.forEach((name, parse) {
      test(name, () {
        final watch = Stopwatch()..start();
        expect(parse(huge), isNull);
        expect(watch.elapsed, lessThan(const Duration(milliseconds: 250)));
      });
    });

    test('referralCodeFromInput with a long underscore run', () {
      final watch = Stopwatch()..start();
      expect(referralCodeFromInput(hugeUnderscores), isNull);
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 250)));
    });
  });

  group('trailing characters are removed in linear time', () {
    // Just under the limit: the removal of trailing characters must not
    // scan the run once per start position.
    test('a long run that is not at the end', () {
      final watch = Stopwatch()..start();
      for (var i = 0; i < 20; i++) {
        normalizeReferralCode('${'.' * 2000}X');
        referralCodeFromInput('https://realunit.app/invite/A${'_' * 1990}X');
        referralCodeFromInput('https://realunit.app/invite/A${'!' * 1990}X');
      }
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 500)));
    });
  });
}
