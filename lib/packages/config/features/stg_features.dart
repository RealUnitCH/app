import 'package:realunit_wallet/packages/config/features/feature_config.dart';

/// Feature configuration of Staging (`stg`). It equals Production in every
/// switch: a difference is a bug, and `feature_config_test.dart` fails on it.
/// An activation or a deactivation changes this file and the Production file
/// together.
///
/// A new feature is `false` here. `true` means the configuration does not
/// hold the feature back; `false` means it is off. The switches that existed
/// before the configuration are `true` in every environment: whatever decided
/// them before (the server value or the Insider toggle) still decides them.
bool stgFeature(AppFeature feature) => switch (feature) {
  AppFeature.cancelBuyQuote => false,
  AppFeature.networkOptions => true,
  AppFeature.pay => true,
  AppFeature.promoCode => true,
  AppFeature.referral => true,
  AppFeature.send => true,
  AppFeature.walletConnect => true,
};
