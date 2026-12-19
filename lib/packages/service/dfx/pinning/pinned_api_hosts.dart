import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';

/// Hosts whose connections the app pins, lower case and without a trailing
/// dot. Every other host keeps the platform trust store.
///
/// The set is built from [ApiConfig], so every host the app calls is pinned
/// and a change of a host in `ApiConfig` changes the pinned set with it. The
/// DEV API is also pinned under its name `dev-api.dfx.swiss` (see
/// CONTRIBUTING.md, API Access), so the switch to that name stays pinned even
/// before `ApiConfig` makes it.
///
/// This file is not copied into the pinning probe (`tool/pinning_probe`),
/// which pins its own loopback host.
final Set<String> pinnedApiHosts = Set.unmodifiable({
  for (final mode in NetworkMode.values) ApiConfig(networkMode: mode).apiHost,
  'dev-api.dfx.swiss',
});
