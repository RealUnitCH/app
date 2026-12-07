import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/config/features/develop_features.dart';
import 'package:realunit_wallet/packages/config/features/feature_config.dart';
import 'package:realunit_wallet/packages/config/features/production_features.dart';
import 'package:realunit_wallet/packages/config/features/staging_features.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';

const _settingsRepositoryPath = 'lib/packages/repository/settings_repository.dart';

const _environmentFiles = [
  'lib/packages/config/features/develop_features.dart',
  'lib/packages/config/features/staging_features.dart',
  'lib/packages/config/features/production_features.dart',
];

/// The switches that existed before the configuration. SettingsRepository
/// decides them at runtime; the configuration does not.
const _preexistingSwitches = {
  AppFeature.networkOptions,
  AppFeature.pay,
  AppFeature.promoCode,
  AppFeature.referral,
  AppFeature.send,
};

/// The SettingsRepository getter of each feature, or null when the feature
/// has none.
String? _settingsGetter(AppFeature feature) => switch (feature) {
  AppFeature.networkOptions => 'networkOptionsEnabled',
  AppFeature.pay => 'walletFeaturePay',
  AppFeature.promoCode => 'walletFeaturePromoCode',
  AppFeature.referral => 'walletFeatureReferral',
  AppFeature.send => 'walletFeatureSend',
};

AppFeature _configuredFeature(InsiderFeature feature) => switch (feature) {
  InsiderFeature.networkOptions => AppFeature.networkOptions,
  InsiderFeature.pay => AppFeature.pay,
  InsiderFeature.send => AppFeature.send,
  InsiderFeature.referral => AppFeature.referral,
  InsiderFeature.bonus => AppFeature.promoCode,
};

void main() {
  group('feature configuration', () {
    test('featureSetting reads the file of each environment', () {
      for (final feature in AppFeature.values) {
        expect(featureSetting(FeatureEnvironment.develop, feature), developFeature(feature));
        expect(featureSetting(FeatureEnvironment.staging, feature), stagingFeature(feature));
        expect(
          featureSetting(FeatureEnvironment.production, feature),
          productionFeature(feature),
        );
      }
    });

    test('no environment file has a wildcard case that hides a missing feature', () {
      for (final path in _environmentFiles) {
        final source = File(path).readAsStringSync();

        expect(source, isNot(matches(RegExp(r'(^|[\s,{(])_\s*(=>|when\b)'))), reason: path);
        expect(source, isNot(matches(RegExp(r'\bdefault\s*:'))), reason: path);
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

    test('the pre-existing switches stay decided at runtime in every environment', () {
      // No code reads a value of this configuration yet. Another value for one
      // of these switches would claim a state the app does not have: wire the
      // switch to the configuration first.
      for (final environment in FeatureEnvironment.values) {
        for (final feature in _preexistingSwitches) {
          expect(
            featureSetting(environment, feature),
            FeatureSetting.runtime,
            reason: '${feature.name} in ${environment.name}',
          );
        }
      }
    });
  });
}
