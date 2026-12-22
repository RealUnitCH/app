import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/pinned_api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/pinned_api_hosts.dart';

void main() {
  // A change of the API host in ApiConfig must not leave requests unpinned.
  for (final mode in NetworkMode.values) {
    test('the ${mode.name} API host is pinned', () {
      final host = ApiConfig(networkMode: mode).apiHost;
      expect(pinnedApiHosts, contains(host));
    });
  }

  test('the mainnet API host is api.dfx.swiss', () {
    expect(const ApiConfig(networkMode: NetworkMode.mainnet).apiHost, 'api.dfx.swiss');
  });

  test('the DEV API is pinned under its new name as well', () {
    expect(pinnedApiHosts, contains('dev-api.dfx.swiss'));
  });

  test('pins only DFX hosts', () {
    for (final host in pinnedApiHosts) {
      expect(host, endsWith('.dfx.swiss'));
    }
  });

  test('holds the hosts in the form the client compares', () {
    for (final host in pinnedApiHosts) {
      expect(PinnedApiClient.normalizeHost(host), host);
    }
  });

  test('cannot be changed at runtime', () {
    expect(() => pinnedApiHosts.add('example.org'), throwsUnsupportedError);
  });
}
