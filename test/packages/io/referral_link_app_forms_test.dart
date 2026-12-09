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

  // Every link form, also https links, with spaces, control characters and
  // `http:` or `https:` not followed by exactly `//` mixed in: those may read
  // differently through Dart's `Uri`, but never as a different code (R2).
  const linkPrefixes = [
    ...prefixes,
    'https://realunit.app/',
    'http://www.realunit.app/',
    'https://dev.realunit.app:443/',
    'HTTPS://REALUNIT.APP/',
    'https://@realunit.app/',
    'https:///realunit.app/',
    'http:////www.realunit.app/',
    r'https:\\realunit.app/',
    'https:realunit.app/',
    'http:realunit.app/',
    'https:/realunit.app/',
    'HTTP:/www.realunit.app/',
    'https:',
    'http:/',
  ];
  const noise = [' ', '\t', '\n', '\r', '\x00', '\x01', '\x0b', '\x0c', '\x1b', '\x1f', '\x7f'];
  const escapes = ['%09', '%0a', '%0D', '%20', '%2509', '%%0A', '%00'];

  String generateNoisy(Random random) {
    T pick<T>(List<T> list) => list[random.nextInt(list.length)];
    final buffer = StringBuffer(pick(linkPrefixes));
    final count = 1 + random.nextInt(3);
    for (var i = 0; i < count; i++) {
      if (i > 0) buffer.write(pick(separators));
      buffer.write(pick(segments));
      if (random.nextInt(6) == 0) buffer.write(pick(escapes));
    }
    if (random.nextInt(4) == 0) buffer.write(pick(separators));
    buffer
      ..write(pick(queries))
      ..write(pick(fragments));
    var text = buffer.toString();
    final inserts = random.nextInt(3);
    for (var i = 0; i < inserts; i++) {
      final at = random.nextInt(text.length + 1);
      text = text.substring(0, at) + pick(noise) + text.substring(at);
    }
    return text;
  }

  /// True when the raw text holds a space or a control character, or starts
  /// with `http:` or `https:` not followed by exactly `//`: the forms Dart's
  /// `Uri` may read differently (R2). With three or more slashes Dart reads
  /// an empty host and the RealUnit host as the first path element.
  bool mayReadDifferently(String input) {
    if (input.codeUnits.any((c) => c <= 0x20 || c == 0x7f)) return true;
    final scheme = RegExp('^https?:', caseSensitive: false).firstMatch(input);
    return scheme != null &&
        (!input.startsWith('//', scheme.end) || input.startsWith('///', scheme.end));
  }

  test('the parsed Uri reads the same or loses the code, never a different code', () {
    final random = Random(0x5eed3);
    final seen = <String>{};
    final mismatches = <String>[];
    var exact = 0;
    var loose = 0;
    var withCode = 0;
    while (seen.length < 20000) {
      final input = generateNoisy(random);
      if (!seen.add(input)) continue;
      final Uri uri;
      try {
        uri = Uri.parse(input);
      } on FormatException {
        continue;
      }
      final raw = readReferralLink(input);
      final viaUri = readReferralLink(uri.toString());
      final extracted = extractReferralInviteCode(uri);
      if (raw.code != null) withCode++;
      if (mayReadDifferently(input)) {
        loose++;
        for (final other in [viaUri.code, extracted]) {
          if (raw.code != null && other != null && raw.code != other) {
            mismatches.add('different code: ${jsonish(input)} -> $uri\n  raw: $raw\n  uri: $other');
          }
        }
      } else {
        exact++;
        if (raw.status != viaUri.status ||
            raw.kind != viaUri.kind ||
            raw.code != viaUri.code ||
            extracted != raw.code ||
            isRealUnitLink(input) != isRealUnitLink(uri.toString())) {
          mismatches.add('${jsonish(input)} -> $uri\n  raw: $raw\n  uri: $viaUri');
        }
      }
    }
    expect(
      mismatches,
      isEmpty,
      reason: '${mismatches.length} differ:\n${mismatches.take(40).join('\n')}',
    );
    expect(exact, greaterThan(3000));
    expect(loose, greaterThan(3000));
    expect(withCode, greaterThan(200));
  });
}

/// [value] with its control characters escaped, for a readable reason.
String jsonish(String value) => value.replaceAllMapped(
  RegExp(r'[\x00-\x1f\x7f]'),
  (m) => '\\x${m[0]!.codeUnitAt(0).toRadixString(16).padLeft(2, '0')}',
);
