import 'package:realunit_wallet/packages/config/features/feature_config.dart';

/// Feature configuration of Develop (`dev`).
///
/// A new feature is `true` here. `true` means the configuration does not hold
/// the feature back; `false` means it is off. The switches that existed before
/// the configuration are `true` in every environment: whatever decided them
/// before (the server value or the Insider toggle) still decides them.
bool devFeature(AppFeature feature) => switch (feature) {
  AppFeature.cancelBuyQuote => true,
  AppFeature.networkOptions => true,
  AppFeature.pay => true,
  AppFeature.promoCode => true,
  AppFeature.referral => true,
  AppFeature.send => true,
  AppFeature.walletConnect => true,
};
