import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';

/// Runs the differential corpus of the shared link rule
/// (`docs/referral-link-rule.md`) against the app: generated links with the
/// result the website gives for each. The file is byte-identical in the
/// website repository; its hash is pinned so a change to one copy fails here
/// until both are changed together.
void main() {
  const corpusPath = 'test/fixtures/referral-link-corpus.json';
  const corpusSha256 = '233df5ea8916e1bd503af312bac071b4abbb557caf39d59f29f1633a37193f34';

  final bytes = File(corpusPath).readAsBytesSync();
  final corpus = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final cases = (corpus['cases'] as List<dynamic>).cast<Map<String, dynamic>>();

  test('the corpus is the pinned version 1', () {
    final digest = SHA256Digest().process(Uint8List.fromList(bytes));
    final hex = digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(hex, corpusSha256);
    expect(corpus['version'], 1);
    expect(cases.length, greaterThanOrEqualTo(1500));
  });

  test('every corpus link gives the kind, status and code of the website', () {
    final mismatches = <String>[];
    for (final c in cases) {
      final input = c['input'] as String;
      final kind = c['kind'] as String?;
      final status = c['status'] as String;
      final code = c['code'] as String?;
      final result = readReferralLink(input);
      if (result.kind?.name != kind || result.status.name != status || result.code != code) {
        mismatches.add(
          '$input\n  website: $kind/$status/$code\n  app:     ${result.kind?.name}/${result.status.name}/${result.code}',
        );
      }
    }
    expect(
      mismatches,
      isEmpty,
      reason: '${mismatches.length} of ${cases.length} differ:\n${mismatches.join('\n')}',
    );
  });

  // The router hands the app a parsed Uri, whose text Dart has normalized
  // (unreserved escapes decoded, scheme and host in lower case, default port
  // dropped). The rule reads that form the same as the raw link, with one
  // exception: Dart writes a `%` that starts no valid escape as `%25` before
  // it replaces unreserved escapes, while the rule replaces them in the raw
  // text, where `%%33D` becomes `%3D`. Dart's text no longer shows which of
  // the two the link was, so those links are counted apart; every other
  // difference fails.
  final strayPercent = RegExp('%(?![0-9A-Fa-f]{2})');
  test('every corpus link gives the same result through Uri.parse', () {
    final mismatches = <String>[];
    final strayPercentMismatches = <String>[];
    var parsed = 0;
    for (final c in cases) {
      final input = c['input'] as String;
      final Uri uri;
      try {
        uri = Uri.parse(input);
      } on FormatException {
        continue;
      }
      parsed++;
      final kind = c['kind'] as String?;
      final status = c['status'] as String;
      final code = c['code'] as String?;
      final result = readReferralLink(uri.toString());
      final extracted = extractReferralInviteCode(uri);
      if (result.kind?.name != kind ||
          result.status.name != status ||
          result.code != code ||
          extracted != code) {
        final line =
            '$input -> $uri\n  website: $kind/$status/$code\n  app:     ${result.kind?.name}/${result.status.name}/${result.code} extract=$extracted';
        if (strayPercent.hasMatch(input.split('#').first)) {
          strayPercentMismatches.add(line);
        } else {
          mismatches.add(line);
        }
      }
    }
    expect(parsed, greaterThan(cases.length ~/ 2));
    expect(strayPercentMismatches, hasLength(20), reason: strayPercentMismatches.join('\n'));
    expect(
      mismatches,
      isEmpty,
      reason: '${mismatches.length} of $parsed differ:\n${mismatches.join('\n')}',
    );
  });
}
