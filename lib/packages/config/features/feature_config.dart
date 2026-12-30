import 'package:realunit_wallet/packages/config/features/dev_features.dart';
import 'package:realunit_wallet/packages/config/features/prd_features.dart';
import 'package:realunit_wallet/packages/config/features/stg_features.dart';

/// Every feature switch of the app. Each environment file ([devFeature],
/// [stgFeature], [prdFeature]) sets every entry in an exhaustive `switch`, so
/// a feature without a value in one environment does not compile.
/// CONTRIBUTING.md § Development and release workflow explains the rule.
enum AppFeature { hardwareWallet, networkOptions, pay, promoCode, referral, send, walletConnect }

/// The environments of the feature configuration: Develop (`dev`), Staging
/// (`stg`) and Production (`prd`).
enum FeatureEnvironment { dev, stg, prd }

/// The environment called [name]. An empty or unknown name throws a
/// [StateError]: there is no default environment.
FeatureEnvironment parseFeatureEnvironment(String name) {
  for (final environment in FeatureEnvironment.values) {
    if (environment.name == name) return environment;
  }
  throw StateError(
    'Unknown feature environment "$name": build with '
    '--dart-define=$featureEnvironmentDefine=dev, stg or prd.',
  );
}

/// The build-time define that selects the environment of a build.
const featureEnvironmentDefine = 'FEATURE_ENV';

const _buildEnvironmentName = String.fromEnvironment(featureEnvironmentDefine);

/// The environment of this build, selected once at build time by
/// [featureEnvironmentDefine]. A missing or unknown value throws.
FeatureEnvironment get buildFeatureEnvironment => parseFeatureEnvironment(_buildEnvironmentName);

/// Whether [feature] is on in the configuration of this build. Code reads a
/// switch only through this accessor.
bool isFeatureEnabled(AppFeature feature) => featureEnabledIn(buildFeatureEnvironment, feature);

/// Whether [feature] is on in the configuration of [environment]. Outside
/// this file only tests call it; code uses [isFeatureEnabled].
bool featureEnabledIn(FeatureEnvironment environment, AppFeature feature) => switch (environment) {
  FeatureEnvironment.dev => devFeature(feature),
  FeatureEnvironment.stg => stgFeature(feature),
  FeatureEnvironment.prd => prdFeature(feature),
};
