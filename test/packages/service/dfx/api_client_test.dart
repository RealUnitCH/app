import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/release_info.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/screens/pay/pay_locations.dart';

class _MockSessionCache extends Mock implements SessionCache {}

void main() {
  group('RealUnitApiClient', () {
    test('tags every request with X-Client headers', () async {
      late Map<String, String> sent;
      final client = RealUnitApiClient(
        MockClient((request) async {
          sent = request.headers;
          return http.Response('{}', 200);
        }),
      );

      await client.get(Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'));

      expect(sent['X-Client'], 'realunit-app');
      expect(sent['X-Client-Version'], releaseMarketingVersion);
    });

    test('does not overwrite an X-Client header set by the caller', () async {
      late Map<String, String> sent;
      final client = RealUnitApiClient(
        MockClient((request) async {
          sent = request.headers;
          return http.Response('{}', 200);
        }),
      );

      await client.get(
        Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'),
        headers: {'X-Client': 'custom-client'},
      );

      expect(sent['X-Client'], 'custom-client');
    });

    test('close() delegates to the wrapped inner client', () {
      // The wrapper owns no resources of its own, so close() must hand
      // off cleanly to whatever Client was injected. A regression that
      // forgets to forward close() would leak the underlying socket pool
      // (and silently swallow `inner.close()` semantics in tests that
      // rely on it).
      var closed = false;
      final inner = _CloseTrackingClient(() => closed = true);
      final client = RealUnitApiClient(inner);

      client.close();

      expect(closed, isTrue);
    });

    test('default constructor pins the DFX API hosts', () async {
      // Without an injected client, requests to an API host go through
      // PinnedApiClient: plain http to the host is refused before anything
      // is sent, which only the pinned client does. The refusal is the same
      // HandshakeException a failed TLS handshake raises.
      final client = RealUnitApiClient();
      addTearDown(client.close);

      await expectLater(
        client.get(Uri.parse('http://api.dfx.swiss/v1/realunit/price')),
        throwsA(isA<HandshakeException>()),
      );
      await expectLater(
        client.get(Uri.parse('http://dev-api.dfx.swiss./v1/realunit/price')),
        throwsA(isA<HandshakeException>()),
      );
    });

    test('426 UPGRADE_REQUIRED fires onUpgradeRequired once and still completes', () async {
      var calls = 0;
      UpgradeRequiredException? seen;
      final client = RealUnitApiClient(
        MockClient((request) async {
          return http.Response(
            '{"code":"UPGRADE_REQUIRED","minSupportedVersion":"1.3.0"}',
            426,
          );
        }),
        () => _apiHost,
      );
      client.onUpgradeRequired = (error) {
        calls += 1;
        seen = error;
      };

      final response = await client.get(
        Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'),
      );

      expect(response.statusCode, 426);
      expect(
        response.body,
        '{"code":"UPGRADE_REQUIRED","minSupportedVersion":"1.3.0"}',
      );
      expect(calls, 1);
      expect(seen, isNotNull);
      expect(seen!.minSupportedVersion, '1.3.0');
      expect(
        ApiException.userFacingMessage(
          const UpgradeRequiredException(minSupportedVersion: '1.3.0'),
        ),
        '',
      );
    });

    test('200 does not fire onUpgradeRequired', () async {
      var calls = 0;
      final client = RealUnitApiClient(
        MockClient((request) async {
          return http.Response('{}', 200);
        }),
      );
      client.onUpgradeRequired = (_) => calls += 1;

      final response = await client.get(
        Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'),
      );

      expect(response.statusCode, 200);
      expect(calls, 0);
    });

    test('empty-body 426 still fires onUpgradeRequired with null min', () async {
      UpgradeRequiredException? seen;
      final client = RealUnitApiClient(
        MockClient((request) async {
          return http.Response('', 426);
        }),
        () => _apiHost,
      );
      client.onUpgradeRequired = (error) => seen = error;

      final response = await client.get(
        Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'),
      );

      expect(response.statusCode, 426);
      expect(response.body, isEmpty);
      expect(seen, isNotNull);
      expect(seen!.minSupportedVersion, isNull);
    });

    group('only the DFX API host decides the client policy', () {
      for (final url in [
        payLocationsPlacesUrl,
        'https://api.opencryptopay.io/map/places/npub1abc',
        'https://api.dfx.swiss/v1/realunit/price',
        'https://dev.api.dfx.swiss:8443/v1/realunit/price',
        'https://example.invalid/v1/realunit/price',
      ]) {
        test('a 426 from $url does not fire onUpgradeRequired', () async {
          var calls = 0;
          final client = RealUnitApiClient(
            MockClient((request) async => http.Response('', 426)),
            () => _apiHost,
          );
          client.onUpgradeRequired = (_) => calls += 1;

          final response = await client.get(Uri.parse(url));

          expect(response.statusCode, 426);
          expect(response.body, isEmpty);
          expect(calls, 0);
        });
      }

      test('without a policy host no 426 fires onUpgradeRequired', () async {
        var calls = 0;
        final client = RealUnitApiClient(
          MockClient((request) async => http.Response('', 426)),
        );
        client.onUpgradeRequired = (_) => calls += 1;

        await client.get(Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'));

        expect(calls, 0);
      });

      test('the policy host follows the network of the AppStore', () async {
        var network = NetworkMode.testnet;
        final store = AppStore(
          () => ApiConfig(networkMode: network),
          _MockSessionCache(),
          MockClient((request) async => http.Response('', 426)),
        );
        final seen = <String>[];
        store.httpClient.onUpgradeRequired = (_) => seen.add(network.name);

        await store.httpClient.get(Uri.parse(payLocationsPlacesUrl));
        await store.httpClient.get(Uri.parse('https://api.dfx.swiss/v1/realunit/price'));
        await store.httpClient.get(Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'));
        network = NetworkMode.mainnet;
        await store.httpClient.get(Uri.parse('https://dev.api.dfx.swiss/v1/realunit/price'));
        await store.httpClient.get(Uri.parse('https://api.dfx.swiss/v1/realunit/price'));

        expect(seen, [NetworkMode.testnet.name, NetworkMode.mainnet.name]);
      });
    });
  });
}

const _apiHost = 'dev.api.dfx.swiss';

class _CloseTrackingClient extends http.BaseClient {
  _CloseTrackingClient(this._onClose);

  final void Function() _onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw UnimplementedError('not used in close() test');
  }

  @override
  void close() {
    _onClose();
    super.close();
  }
}
