// On-device check of the DFX API certificate pinning on the platform TLS
// stacks (iOS simulator and Android emulator), run by
// `.github/workflows/pinning-platform-tests.yaml`.
//
// The throwaway PKI comes from `scripts/pinning-test-pki.sh` through
// `--dart-define-from-file`; the TLS server runs inside the app on loopback.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:integration_test/integration_test.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/api_certificate_pins.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/pinned_api_client.dart';

const _encodedPki = String.fromEnvironment('PINNING_TEST_PKI');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> pki;

  setUpAll(() {
    if (_encodedPki.isEmpty) {
      fail('PINNING_TEST_PKI is missing; run with --dart-define-from-file');
    }
    pki = (jsonDecode(utf8.decode(base64.decode(_encodedPki))) as Map<String, dynamic>)
        .cast<String, String>();
  });

  PinnedCertificateAuthority authority(String pem) =>
      PinnedCertificateAuthority(name: 'test', spkiSha256: '', pem: pem);

  Future<({int? status, Object? error, int served})> fetch({
    required String chain,
    required String key,
    required List<String> pinned,
  }) async {
    var served = 0;
    final serverContext = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(chain))
      ..usePrivateKeyBytes(utf8.encode(key));
    final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, serverContext);
    server.listen((request) {
      served++;
      request.response.write('ok');
      unawaited(request.response.close());
    }, onError: (_) {});
    final client = PinnedApiClient(
      pinnedHosts: {'localhost'},
      context: pinnedSecurityContext(pinned.map(authority).toList()),
    );
    try {
      final response = await client.get(Uri.parse('https://localhost:${server.port}/'));
      return (status: response.statusCode, error: null, served: served);
    } catch (e) {
      return (status: null, error: e, served: served);
    } finally {
      client.close();
      await server.close(force: true);
    }
  }

  test('the bundled DFX API roots load as PEM on this platform', () {
    expect(pinnedSecurityContext, returnsNormally);
  });

  test('a chain to the pinned root is accepted', () async {
    final result = await fetch(
      chain: pki['pinnedChain']!,
      key: pki['pinnedKey']!,
      pinned: [pki['pinnedRoot']!],
    );

    expect(result.error, isNull);
    expect(result.status, 200);
  });

  test('a chain to a pinned issuing CA is accepted', () async {
    final result = await fetch(
      chain: pki['pinnedChain']!,
      key: pki['pinnedKey']!,
      pinned: [pki['pinnedIssuer']!],
    );

    expect(result.error, isNull);
    expect(result.status, 200);
  });

  // The live API chain carries its pinned root cross-signed by an older root.
  test('a chain with the pinned root cross-signed by another root is accepted', () async {
    final result = await fetch(
      chain: pki['crossChain']!,
      key: pki['pinnedKey']!,
      pinned: [pki['pinnedRoot']!],
    );

    expect(result.error, isNull);
    expect(result.status, 200);
  });

  test('a cross-signed chain is accepted through the pinned cross-signing root', () async {
    final result = await fetch(
      chain: pki['crossChain']!,
      key: pki['pinnedKey']!,
      pinned: [pki['otherRoot']!],
    );

    expect(result.error, isNull);
    expect(result.status, 200);
  });

  test('a chain of another CA is refused before any request is served', () async {
    final result = await fetch(
      chain: pki['otherChain']!,
      key: pki['otherKey']!,
      pinned: [pki['pinnedRoot']!],
    );

    expect(result.error, isA<HandshakeException>());
    expect(result.served, 0);
  });

  test('a root with the pinned name but another key is refused', () async {
    final result = await fetch(
      chain: pki['forgedChain']!,
      key: pki['forgedKey']!,
      pinned: [pki['pinnedRoot']!],
    );

    expect(result.error, isA<HandshakeException>());
    expect(result.served, 0);
  });

  test('a redirect from another host to the pinned host is pinned', () async {
    // Both servers present a chain of the other CA, which the unpinned client
    // trusts; the hop to the pinned host must still be refused.
    var servedPinned = 0;
    var servedOther = 0;
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(pki['otherChain']!))
      ..usePrivateKeyBytes(utf8.encode(pki['otherKey']!));
    final pinnedServer = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context);
    pinnedServer.listen((request) {
      servedPinned++;
      request.response.write('ok');
      unawaited(request.response.close());
    }, onError: (_) {});
    final otherServer = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context);
    otherServer.listen((request) {
      servedOther++;
      request.response
        ..statusCode = HttpStatus.found
        ..headers.set(HttpHeaders.locationHeader, 'https://localhost:${pinnedServer.port}/');
      unawaited(request.response.close());
    }, onError: (_) {});
    final client = PinnedApiClient(
      pinnedHosts: {'localhost'},
      context: pinnedSecurityContext([authority(pki['pinnedRoot']!)]),
      unpinned: IOClient(
        HttpClient(context: pinnedSecurityContext([authority(pki['otherRoot']!)])),
      ),
    );
    addTearDown(() async {
      client.close();
      await pinnedServer.close(force: true);
      await otherServer.close(force: true);
    });

    await expectLater(
      client.get(Uri.parse('https://127.0.0.1:${otherServer.port}/')),
      throwsA(isA<HandshakeException>()),
    );
    expect(servedOther, 1);
    expect(servedPinned, 0);
  });
}
