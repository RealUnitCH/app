import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The entries of a BitBox beside the software wallet, and the delete that
// keeps that other wallet, stay off in every build until a later change reads
// `AppFeature.hardwareWallet` (docs/wallet-modes.md). These checks keep any
// code under lib/ from switching them on before that change.
void main() {
  final libFiles = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .toList();

  String rel(File file) => file.path.replaceAll(r'\', '/');

  // Removes comments so that a sentence about the switch is no call site.
  String code(File file) => file
      .readAsStringSync()
      .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
      .replaceAll(RegExp(r'//[^\n]*'), '');

  // The only values a call site under lib/ may give the switch: the literal
  // default, or the switch the enclosing widget, event or service itself got
  // (which defaults to false and is checked here the same way).
  const forwarded = {
    'false',
    'hardwareWalletEntries',
    'widget.hardwareWalletEntries',
    'event.hardwareWalletEntries',
  };
  // The switch as a named argument, with the expression up to the next `,`,
  // `)` or `]` at the same depth (one level of parentheses is enough here).
  final argument = RegExp(r'\bhardwareWalletEntries\s*:\s*((?:[^,()\]]|\([^()]*\))+)');
  // `keepSeedKeyForOtherWallet` follows from the switch inside WalletService.
  final keepKey = RegExp(r'\bkeepSeedKeyForOtherWallet\s*:\s*((?:[^,()\]]|\([^()]*\))+)');

  test('no call site under lib/ switches the hidden entries on', () {
    final offenders = <String>[];
    for (final file in libFiles) {
      for (final match in argument.allMatches(code(file))) {
        final value = match.group(1)!.trim();
        if (!forwarded.contains(value)) offenders.add('${rel(file)}: $value');
      }
    }

    expect(offenders, isEmpty);
  });

  test('every declaration of the switch defaults to false', () {
    // A parameter `this.hardwareWalletEntries` or `bool hardwareWalletEntries`
    // inside a parameter list must read `= false`; a field declaration
    // (`final bool hardwareWalletEntries;`) is no parameter.
    final declaration = RegExp(
      r'(this\.|bool\s+)hardwareWalletEntries\b(?!\s*;)(\s*=\s*(\w+))?',
    );
    // A local variable of that name would let `hardwareWalletEntries:
    // hardwareWalletEntries` pass anything.
    final local = RegExp(r'\b(final|var|const|late)\s+(bool\s+)?hardwareWalletEntries\s*=');
    final offenders = <String>[];
    for (final file in libFiles) {
      final source = code(file);
      for (final match in declaration.allMatches(source)) {
        if (match.group(3) != 'false') offenders.add('${rel(file)}: ${match.group(0)}');
      }
      for (final match in local.allMatches(source)) {
        offenders.add('${rel(file)}: ${match.group(0)}');
      }
    }

    expect(offenders, isEmpty);
  });

  test('the seed key of another wallet is kept only through the switch', () {
    final offenders = <String>[];
    for (final file in libFiles) {
      for (final match in keepKey.allMatches(code(file))) {
        final value = match.group(1)!.trim();
        if (rel(file) != 'lib/packages/service/wallet_service.dart' ||
            value != 'remainingId != null') {
          offenders.add('${rel(file)}: $value');
        }
      }
    }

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
            route.hasMatch(code(file)))
          rel(file),
    ];

    expect(offenders, isEmpty);
  });

  test('the checks see the call sites they guard', () {
    // Guards against a regex that silently matches nothing.
    final sites = [
      for (final file in libFiles)
        for (final match in argument.allMatches(code(file)))
          '${rel(file)}: ${match.group(1)!.trim()}',
    ];

    expect(
      sites,
      containsAll([
        'lib/screens/settings/settings_page.dart: hardwareWalletEntries',
        'lib/screens/home/bloc/home_bloc.dart: event.hardwareWalletEntries',
        'lib/setup/startup/wallet_wipe.dart: hardwareWalletEntries',
      ]),
    );
  });
}
