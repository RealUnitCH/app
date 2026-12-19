import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The entries of a BitBox beside the software wallet stay hidden in every
// build until a later change reads `AppFeature.hardwareWallet` through
// `isFeatureEnabled` (docs/wallet-modes.md). These checks keep any screen
// from mounting them or leading to the feature's routes before that change.
void main() {
  final libFiles = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .toList();

  String rel(File file) => file.path.replaceAll(r'\', '/');

  test('no code under lib/ mounts the hidden entries', () {
    final offenders = [
      for (final file in libFiles)
        if (RegExp(r'hardwareWalletEntries\s*:\s*true').hasMatch(file.readAsStringSync()))
          rel(file),
    ];

    expect(offenders, isEmpty);
  });

  test('only the hidden entries and the feature pages lead to the feature routes', () {
    final route = RegExp(
      r'SettingsRoutes\.(hardwareWalletIntro|hardwareWalletBuy|hardwareWalletSetup|'
      r'hardwareWalletPaired|moveBalance)\b',
    );
    const allowed = {
      // The hidden rows (mounted only with `hardwareWalletEntries: true`).
      'lib/screens/settings/settings_page.dart',
      // The route table itself.
      'lib/setup/routing/router_config.dart',
    };
    final offenders = [
      for (final file in libFiles)
        if (!allowed.contains(rel(file)) &&
            !rel(file).startsWith('lib/screens/hardware_wallet/') &&
            route.hasMatch(file.readAsStringSync()))
          rel(file),
    ];

    expect(offenders, isEmpty);
  });
}
