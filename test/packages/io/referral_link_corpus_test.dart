import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';

/// Runs the differential corpus of the shared link rule
/// (`docs/referral-link-rule.md`) against the app: generated links with the
/// result the website gives for each. The file is byte-identical in the
/// website repository; its hash is pinned so a change to one copy fails here
/// until both are changed together.
void main() {
  const corpusPath = 'test/fixtures/referral-link-corpus.json';
  const corpusSha256 = 'ada8d5667d7159607263b0f5596967252b485c6ff49ce8edcbb568988f2e4084';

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
}
