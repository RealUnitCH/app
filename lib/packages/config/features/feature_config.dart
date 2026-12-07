import 'package:realunit_wallet/packages/config/features/develop_features.dart';
import 'package:realunit_wallet/packages/config/features/production_features.dart';
import 'package:realunit_wallet/packages/config/features/staging_features.dart';

/// Every feature switch of the app. Each environment file
/// ([developFeature], [stagingFeature], [productionFeature]) sets every entry
/// in an exhaustive `switch`, so a feature without a value in one environment
/// does not compile. CONTRIBUTING.md § Development and release workflow
/// explains the rule.
enum AppFeature { networkOptions, pay, promoCode, referral, send }

/// The environments of the development and release workflow.
enum FeatureEnvironment { develop, staging, production }

/// The value of a feature in one environment.
enum FeatureSetting {
  /// On in this environment.
  enabled,

  /// Off in this environment.
  disabled,

  /// No value of its own: the switch is decided at runtime exactly as before
  /// this configuration existed, by the server value (Central) and the local
  /// Insider toggle in `SettingsRepository`.
  runtime,
}

/// The value of [feature] in [environment].
FeatureSetting featureSetting(FeatureEnvironment environment, AppFeature feature) =>
    switch (environment) {
      FeatureEnvironment.develop => developFeature(feature),
      FeatureEnvironment.staging => stagingFeature(feature),
      FeatureEnvironment.production => productionFeature(feature),
    };
