import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';

/// The app-only forms of the shared link rule (`realunit-wallet:`, `intent:`,
/// `ios-app:`, `android-app:`) read the same raw and as the text of Dart's
/// parsed `Uri`, the form the router hands the app (R2 of
/// `docs/referral-link-rule.md`).
void main() {
  const prefixes = [
    'realunit-wallet:',
    'realunit-wallet:/',
    'realunit-wallet://',
    'realunit-wallet:///',
    'REALUNIT-WALLET:',
    'Realunit-Wallet://',
    'intent://',
    'intent://@',
    'intent://x@',
    'ios-app://6759720010/',
    'ios-app://6759720010/realunit-wallet/',
    'ios-app://@6759720010/',
    'android-app://swiss.realunit.app/https/realunit.app/',
    'android-app://swiss.realunit.app/https/',
    'android-app://@swiss.realunit.app/http/www.realunit.app/',
    'intent://promo:/',
    'intent://Invite:80/',
    'realunit-wallet://invite:/',
    'intent://realunit.app:443/',
    'android-app://swiss.realunit.app/https/realunit.app:443/',
    'android-app://swiss.realunit.app/https/@realunit.app/',
    'intent:invite/',
    'INTENT://PROMO/',
    'intent://%40promo/',
  ];
  const segments = [
    'invite',
    'promo',
    'invite',
    'promo',
    'INVITE',
    'Promo',
    'AB12CD',
    'ab12cd',
    'XY99ZZ',
    'EVT12',
    '.',
    '..',
    '%2e',
    '%2E%2e',
    '.%2E',
    '',
    'x',
    '@',
    '@promo',
    '%69nvite',
    '%70romo',
    '%41B12CD',
    'AB%2F12CD',
    'realunit.app',
    'evil.example',
    'realunit-wallet',
    'index.html',
    '%%36%39nvite',
    '%',
    '%2',
    ':',
    '%5C',
    '..%2F',
    'a:b',
    '%7E',
  ];
  const separators = ['/', '/', '/', r'\', '//', '/./', '/../'];
  const queries = [
    '',
    '',
    '?code=AB12CD',
    '?promo=XY99ZZ',
    '?invite=%41B12CD',
    r'?u=a\b',
    '?x=/../..',
    r'?u=realunit-wallet:invite\AB12CD',
    '?code=..%2F',
  ];
  const fragments = [
    '',
    '',
    '#Intent;scheme=realunit-wallet;end',
    '#Intent;scheme=https;end',
    '#/../x',
  ];

  String generate(Random random) {
    T pick<T>(List<T> list) => list[random.nextInt(list.length)];
    final buffer = StringBuffer(pick(prefixes));
    final count = 1 + random.nextInt(4);
    for (var i = 0; i < count; i++) {
      if (i > 0) buffer.write(pick(separators));
      buffer.write(pick(segments));
    }
    if (random.nextInt(4) == 0) buffer.write(pick(separators));
    buffer
      ..write(pick(queries))
      ..write(pick(fragments));
    return buffer.toString();
  }

  test('a path that becomes an authority reads the same raw and parsed', () {
    // Removing the dot segments leaves `//@promo/…`; Dart prints that as
    // `intent://@promo/…`, whose empty userinfo is dropped when it is read.
    for (final (input, kind, code) in [
      (
        'intent:invite/..//@promo/XY99ZZ#Intent;scheme=realunit-wallet;end',
        ReferralLinkKind.promo,
        'XY99ZZ',
      ),
      ('realunit-wallet:x/..//@invite:/AB12CD', ReferralLinkKind.invite, 'AB12CD'),
    ]) {
      for (final text in [input, Uri.parse(input).toString()]) {
        final result = readReferralLink(text);
        expect(result.kind, kind, reason: text);
        expect(result.code, code, reason: text);
      }
    }
  });

  test('raw reading equals the reading of the parsed Uri for generated app-only links', () {
    final random = Random(0x5eed2);
    final seen = <String>{};
    final mismatches = <String>[];
    var parsed = 0;
    var withCode = 0;
    while (seen.length < 4000) {
      final input = generate(random);
      if (!seen.add(input)) continue;
      final Uri uri;
      try {
        uri = Uri.parse(input);
      } on FormatException {
        continue;
      }
      parsed++;
      final raw = readReferralLink(input);
      final viaUri = readReferralLink(uri.toString());
      if (raw.code != null) withCode++;
      if (raw.status != viaUri.status ||
          raw.kind != viaUri.kind ||
          raw.code != viaUri.code ||
          extractReferralInviteCode(uri) != raw.code ||
          isRealUnitLink(input) != isRealUnitLink(uri.toString())) {
        mismatches.add('$input -> $uri\n  raw: $raw\n  uri: $viaUri');
      }
    }
    expect(
      mismatches,
      isEmpty,
      reason: '${mismatches.length} of $parsed differ:\n${mismatches.take(40).join('\n')}',
    );
    expect(parsed, greaterThan(3000));
    expect(withCode, greaterThan(100));
  });
}
