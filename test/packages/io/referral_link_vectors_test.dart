import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:realunit_wallet/packages/io/normalize_referral_code.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';

/// Runs the shared cases of `docs/referral-link-rule.md` against the app.
///
/// The fixture is byte-identical in the website repository; its hash is
/// pinned so a change to one copy fails here until both are changed together.
void main() {
  const fixturePath = 'test/fixtures/referral-link-vectors.json';
  const fixtureSha256 = 'ae8a9d25e94d972aab4091b5b06a50b555758569a40bbe1ea2089768d92bc738';

  final bytes = File(fixturePath).readAsBytesSync();
  final fixture = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final cases = (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>();

  test('the fixture is the pinned version 1', () {
    final digest = SHA256Digest().process(Uint8List.fromList(bytes));
    final hex = digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(hex, fixtureSha256);
    expect(fixture['version'], 1);
    expect(cases, isNotEmpty);
  });

  ReferralLinkStatus statusOf(Map<String, dynamic> c) =>
      ReferralLinkStatus.values.byName(c['status'] as String);

  ReferralLinkKind? kindOf(Map<String, dynamic> c) {
    final kind = c['kind'] as String?;
    return kind == null ? null : ReferralLinkKind.values.byName(kind);
  }

  group('link cases', () {
    for (final c in cases.where((c) => c['type'] == 'link')) {
      final id = c['id'] as String;
      final input = c['input'] as String;
      final code = c['code'] as String?;

      test('$id: the rule on the raw link', () {
        final result = readReferralLink(input);
        expect(result.status, statusOf(c), reason: input);
        expect(result.kind, kindOf(c), reason: input);
        expect(result.code, code, reason: input);
      });

      test('$id: extractReferralInviteCode on the parsed Uri', () {
        final Uri uri;
        try {
          uri = Uri.parse(input);
        } on FormatException {
          markTestSkipped('Uri.parse does not accept $input');
          return;
        }
        expect(extractReferralInviteCode(uri), code, reason: '$input -> $uri');
        final result = readReferralLink(uri.toString());
        expect(result.status, statusOf(c), reason: '$input -> $uri');
        expect(result.kind, kindOf(c), reason: '$input -> $uri');
      });

      test('$id: the paste parser never yields another code', () {
        final pasted = referralCodeFromInput(input);
        expect(pasted == null || pasted == code, isTrue, reason: '$input -> $pasted');
      });
    }
  });

  group('referrer cases', () {
    for (final c in cases.where((c) => c['type'] == 'referrer')) {
      final id = c['id'] as String;
      final input = c['input'] as String;

      test(id, () {
        final result = readInstallReferrer(input);
        expect(result.status, statusOf(c), reason: input);
        expect(result.code, c['code'] as String?, reason: input);
        if (statusOf(c) == ReferralLinkStatus.code) {
          expect(result.kind, kindOf(c), reason: input);
        }
      });
    }
  });
}
