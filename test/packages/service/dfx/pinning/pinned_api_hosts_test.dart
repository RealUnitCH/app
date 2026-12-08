import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/api_certificate_pins.dart';

void main() {
  // The pin set is a constant of its own (the on-device probe copies it without
  // the app), so this test ties it to the hosts the app really calls: a change
  // of the API host in ApiConfig must not leave requests unpinned.
  for (final mode in NetworkMode.values) {
    test('the ${mode.name} API host is pinned', () {
      final host = ApiConfig(networkMode: mode).apiHost;
      expect(pinnedApiHosts, contains(host));
    });
  }

  test('the DEV API is pinned under its new name as well', () {
    expect(pinnedApiHosts, contains('dev-api.dfx.swiss'));
  });
}
