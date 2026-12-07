import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/config/features/develop_features.dart';
import 'package:realunit_wallet/packages/config/features/feature_config.dart';
import 'package:realunit_wallet/packages/config/features/production_features.dart';
import 'package:realunit_wallet/packages/config/features/staging_features.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_event.dart';

const _settingsRepositoryPath = 'lib/packages/repository/settings_repository.dart';

/// The switches that existed before the configuration, with the
/// SettingsRepository getter that decides each of them at runtime.
const _runtimeSwitches = {
  AppFeature.networkOptions: 'networkOptionsEnabled',
  AppFeature.pay: 'walletFeaturePay',
  AppFeature.promoCode: 'walletFeaturePromoCode',
  AppFeature.referral: 'walletFeatureReferral',
  AppFeature.send: 'walletFeatureSend',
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
    test('every environment sets every feature', () {
      for (final environment in FeatureEnvironment.values) {
        for (final feature in AppFeature.values) {
          expect(
            FeatureSetting.values,
            contains(featureSetting(environment, feature)),
            reason: '${feature.name} has no value in ${environment.name}',
          );
        }
      }
    });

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

    test('the environments are develop, staging and production', () {
      expect(FeatureEnvironment.values, [
        FeatureEnvironment.develop,
        FeatureEnvironment.staging,
        FeatureEnvironment.production,
      ]);
    });

    test('every Insider toggle is a configured runtime switch', () {
      final configured = InsiderFeature.values.map(_configuredFeature).toSet();

      expect(configured, hasLength(InsiderFeature.values.length));
      expect(_runtimeSwitches.keys, containsAll(configured));
    });

    test('every feature switch of SettingsRepository is a configured runtime switch', () {
      final source = File(_settingsRepositoryPath).readAsStringSync();
      final getters = RegExp(r'bool get (\w+) =>')
          .allMatches(source)
          .map((match) => match.group(1)!)
          .where(
            (name) =>
                name == 'networkOptionsEnabled' ||
                (name.startsWith('walletFeature') && !name.endsWith('Central')),
          )
          .toSet();

      expect(getters, _runtimeSwitches.values.toSet());
    });

    test('the existing switches stay decided at runtime in every environment', () {
      // No code reads a value of this configuration yet. Another value for one
      // of these switches would claim a state the app does not have: wire the
      // switch to the configuration first.
      for (final environment in FeatureEnvironment.values) {
        for (final feature in _runtimeSwitches.keys) {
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
