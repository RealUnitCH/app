import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/config/features/dev_features.dart';
import 'package:realunit_wallet/packages/config/features/feature_config.dart';
import 'package:realunit_wallet/packages/config/features/prd_features.dart';
import 'package:realunit_wallet/packages/config/features/stg_features.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';

const _settingsRepositoryPath = 'lib/packages/repository/settings_repository.dart';

const _configPath = 'lib/packages/config/features/feature_config.dart';

const _environmentFiles = [
  'lib/packages/config/features/dev_features.dart',
  'lib/packages/config/features/stg_features.dart',
  'lib/packages/config/features/prd_features.dart',
];

/// The switches that existed before the configuration. SettingsRepository
/// decides them at runtime; the configuration does not hold them back.
const _preexistingSwitches = {
  AppFeature.networkOptions,
  AppFeature.pay,
  AppFeature.promoCode,
  AppFeature.referral,
  AppFeature.send,
};

/// The features a person ordered activated in Staging and Production. An
/// activation pull request adds a feature here; a deactivation pull request
/// removes it.
const Set<AppFeature> _activatedFeatures = {AppFeature.walletConnect};

/// The SettingsRepository getter of each feature, or null when the feature
/// has none.
String? _settingsGetter(AppFeature feature) => switch (feature) {
  AppFeature.cancelBuyQuote => null,
  AppFeature.networkOptions => 'networkOptionsEnabled',
  AppFeature.pay => 'walletFeaturePay',
  AppFeature.promoCode => 'walletFeaturePromoCode',
  AppFeature.referral => 'walletFeatureReferral',
  AppFeature.send => 'walletFeatureSend',
  AppFeature.walletConnect => null,
};

AppFeature _configuredFeature(InsiderFeature feature) => switch (feature) {
  InsiderFeature.networkOptions => AppFeature.networkOptions,
  InsiderFeature.pay => AppFeature.pay,
  InsiderFeature.send => AppFeature.send,
  InsiderFeature.referral => AppFeature.referral,
  InsiderFeature.bonus => AppFeature.promoCode,
};

Iterable<File> _libDartFiles() => Directory(
  'lib',
).listSync(recursive: true).whereType<File>().where((file) => file.path.endsWith('.dart'));

String _normalized(String path) => path.replaceAll(r'\', '/');

void main() {
  group('feature configuration', () {
    test('featureEnabledIn reads the file of each environment', () {
      for (final feature in AppFeature.values) {
        expect(featureEnabledIn(FeatureEnvironment.dev, feature), devFeature(feature));
        expect(featureEnabledIn(FeatureEnvironment.stg, feature), stgFeature(feature));
        expect(featureEnabledIn(FeatureEnvironment.prd, feature), prdFeature(feature));
      }
    });

    test('every environment file sets each feature to a boolean in a case of its own', () {
      final caseLine = RegExp(r'^  AppFeature\.(\w+) => (true|false),$');
      final expected = AppFeature.values.map((feature) => feature.name).toList()..sort();

      for (final path in _environmentFiles) {
        final source = File(path).readAsStringSync();
        final body = RegExp(
          r'=> switch \(feature\) \{\n(.*?)\n\};',
          dotAll: true,
        ).allMatches(source).toList();

        expect(body, hasLength(1), reason: '$path has exactly one switch over the features');
        final lines = body.single.group(1)!.split('\n');
        for (final line in lines) {
          expect(line, matches(caseLine), reason: '$path: "$line" is not a case of one feature');
        }
        final named = lines.map((line) => caseLine.firstMatch(line)!.group(1)!).toList()..sort();
        expect(named, expected, reason: path);
      }
    });

    test('Staging equals Production in every feature switch', () {
      // A difference is a bug, without exception: CONTRIBUTING.md
      // § Development and release workflow, *Staging equals Production*.
      final differences = [
        for (final feature in AppFeature.values)
          if (stgFeature(feature) != prdFeature(feature))
            '${feature.name} (stg ${stgFeature(feature)}, prd ${prdFeature(feature)})',
      ];

      expect(
        differences,
        isEmpty,
        reason: 'Staging differs from Production in: ${differences.join(', ')}',
      );
    });

    test('parseFeatureEnvironment accepts exactly dev, stg and prd', () {
      expect(parseFeatureEnvironment('dev'), FeatureEnvironment.dev);
      expect(parseFeatureEnvironment('stg'), FeatureEnvironment.stg);
      expect(parseFeatureEnvironment('prd'), FeatureEnvironment.prd);
      for (final name in ['', 'loc', 'develop', 'staging', 'production', 'PRD', ' prd']) {
        expect(
          () => parseFeatureEnvironment(name),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('--dart-define=FEATURE_ENV='),
            ),
          ),
          reason: '"$name"',
        );
      }
    });

    test(
      'a build without an environment fails instead of falling back',
      () {
        expect(() => buildFeatureEnvironment, throwsStateError);
        for (final feature in AppFeature.values) {
          expect(() => isFeatureEnabled(feature), throwsStateError, reason: feature.name);
        }
      },
      skip: const bool.hasEnvironment(featureEnvironmentDefine)
          ? 'this test run defines $featureEnvironmentDefine'
          : false,
    );

    test('code reads the configuration only through feature_config.dart', () {
      final environmentFile = RegExp(r'\b(dev|stg|prd)_features\.dart\b');
      final environmentAccess = RegExp(
        r'\b(featureEnabledIn|featureEnvironmentDefine|FEATURE_ENV)\b',
      );
      for (final file in _libDartFiles()) {
        final path = _normalized(file.path);
        if (path == _configPath) continue;
        final source = file.readAsStringSync();

        expect(
          environmentFile.hasMatch(source),
          isFalse,
          reason: '$path names an environment file; use isFeatureEnabled',
        );
        expect(
          environmentAccess.hasMatch(source),
          isFalse,
          reason: '$path names featureEnabledIn or the FEATURE_ENV define; use isFeatureEnabled',
        );
      }
    });

    test('no code uses the build environment while no build passes FEATURE_ENV', () {
      // isFeatureEnabled and buildFeatureEnvironment throw in a build without
      // FEATURE_ENV, which today is every build. The pull request that passes
      // FEATURE_ENV in every build removes this test.
      final buildAccess = RegExp(r'\b(isFeatureEnabled|buildFeatureEnvironment)\b');
      for (final file in _libDartFiles()) {
        final path = _normalized(file.path);
        if (path == _configPath) continue;

        expect(
          buildAccess.hasMatch(file.readAsStringSync()),
          isFalse,
          reason: '$path uses the build environment before any build passes FEATURE_ENV',
        );
      }
    });

    test('every Insider toggle is a configured feature', () {
      final configured = InsiderFeature.values.map(_configuredFeature).toSet();

      expect(configured, hasLength(InsiderFeature.values.length));
    });

    test('every feature switch of SettingsRepository is a configured feature', () {
      final source = File(_settingsRepositoryPath).readAsStringSync();
      final getters = RegExp(r'bool get (\w+)\s*(=>|\{)')
          .allMatches(source)
          .map((match) => match.group(1)!)
          .where(
            (name) =>
                name == 'networkOptionsEnabled' ||
                (name.startsWith('walletFeature') && !name.endsWith('Central')),
          )
          .toSet();
      final configured = AppFeature.values.map(_settingsGetter).whereType<String>().toSet();

      expect(getters, configured);
    });

    test('the pre-existing switches are not held back in any environment', () {
      // These values are pinned: changing one is an activation or a
      // deactivation and belongs in a configuration-only pull request,
      // together with this test.
      for (final environment in FeatureEnvironment.values) {
        for (final feature in _preexistingSwitches) {
          expect(
            featureEnabledIn(environment, feature),
            isTrue,
            reason: '${feature.name} in ${environment.name}',
          );
        }
      }
    });

    test('a new feature is on in dev and off in stg and prd until it is activated', () {
      for (final feature in AppFeature.values) {
        if (_preexistingSwitches.contains(feature)) continue;
        final activated = _activatedFeatures.contains(feature);

        expect(featureEnabledIn(FeatureEnvironment.dev, feature), isTrue, reason: feature.name);
        expect(
          featureEnabledIn(FeatureEnvironment.stg, feature),
          activated,
          reason: '${feature.name} in stg',
        );
        expect(
          featureEnabledIn(FeatureEnvironment.prd, feature),
          activated,
          reason: '${feature.name} in prd',
        );
      }
      expect(_activatedFeatures.intersection(_preexistingSwitches), isEmpty);
    });
  });
}
