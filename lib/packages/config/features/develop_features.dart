import 'package:realunit_wallet/packages/config/features/feature_config.dart';

/// Feature configuration of the Develop environment.
///
/// A new feature is [FeatureSetting.enabled] here. The existing switches keep
/// [FeatureSetting.runtime]: they are decided as before this file existed
/// (pay, promo code, referral and send: the server value or the Insider
/// toggle; network options: the Insider toggle).
FeatureSetting developFeature(AppFeature feature) => switch (feature) {
  AppFeature.networkOptions => FeatureSetting.runtime,
  AppFeature.pay => FeatureSetting.runtime,
  AppFeature.promoCode => FeatureSetting.runtime,
  AppFeature.referral => FeatureSetting.runtime,
  AppFeature.send => FeatureSetting.runtime,
};
