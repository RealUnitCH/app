import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/api_certificate_pins.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/pinned_api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/pinned_api_hosts.dart';

/// Throwaway certificate authorities and server certificates for `localhost`,
/// created with openssl in a temporary directory for this test run only.
class _TestPki {
  final Directory dir;

  _TestPki(this.dir);

  String path(String name) => '${dir.path}/$name';

  String pem(String name) => File(path(name)).readAsStringSync();

  static Future<_TestPki> create() async {
    final dir = await Directory.systemTemp.createTemp('pinning_test_');
    final pki = _TestPki(dir);
    File(pki.path('ca.ext')).writeAsStringSync(
      'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n',
    );
    File(pki.path('leaf.ext')).writeAsStringSync(
      'basicConstraints=critical,CA:FALSE\n'
      'keyUsage=critical,digitalSignature\n'
      'extendedKeyUsage=serverAuth\n'
      'subjectAltName=DNS:localhost,IP:127.0.0.1\n',
    );
    await pki._root('pinned-root', 'Pinning Test Root');
    await pki._issue('pinned-issuer', 'Pinning Test Issuer', 'pinned-root', 'ca.ext');
    await pki._issue('pinned-leaf', 'localhost', 'pinned-issuer', 'leaf.ext');
    await pki._root('other-root', 'Pinning Test Other Root');
    await pki._issue('other-leaf', 'localhost', 'other-root', 'leaf.ext');
    // The pinned root's key and name, issued by the other root: the shape of
    // the live API chain, which carries its pinned root cross-signed by an
    // older root.
    await pki._crossSign('pinned-root-cross', 'pinned-root', 'Pinning Test Root', 'other-root');
    // Same name as the pinned root, different key.
    await pki._root('forged-root', 'Pinning Test Root');
    await pki._issue('forged-leaf', 'localhost', 'forged-root', 'leaf.ext');
    return pki;
  }

  Future<void> _crossSign(String name, String keyOf, String cn, String issuer) async {
    await _openssl([
      'req',
      '-new',
      '-key',
      path('$keyOf.key'),
      '-out',
      path('$name.csr'),
      '-subj',
      '/CN=$cn',
    ]);
    await _openssl([
      'x509', '-req', '-in', path('$name.csr'), //
      '-CA', path('$issuer.pem'), '-CAkey', path('$issuer.key'), '-CAcreateserial', //
      '-out', path('$name.pem'), '-days', '2', '-extfile', path('ca.ext'),
    ]);
  }

  Future<void> _root(String name, String cn) => _openssl([
    'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', //
    '-keyout', path('$name.key'), '-out', path('$name.pem'), '-days', '2', //
    '-subj', '/CN=$cn', //
    '-addext', 'basicConstraints=critical,CA:TRUE', //
    '-addext', 'keyUsage=critical,keyCertSign,cRLSign',
  ]);

  Future<void> _issue(String name, String cn, String issuer, String ext) async {
    await _openssl([
      'req', '-new', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', //
      '-keyout', path('$name.key'), '-out', path('$name.csr'), '-subj', '/CN=$cn',
    ]);
    await _openssl([
      'x509', '-req', '-in', path('$name.csr'), //
      '-CA', path('$issuer.pem'), '-CAkey', path('$issuer.key'), '-CAcreateserial', //
      '-out', path('$name.pem'), '-days', '2', '-extfile', path(ext),
    ]);
  }

  Future<void> _openssl(List<String> args) async {
    final result = await Process.run('openssl', args);
    if (result.exitCode != 0) {
      throw StateError('openssl ${args.first} failed: ${result.stderr}');
    }
  }

  PinnedCertificateAuthority authority(String name) =>
      PinnedCertificateAuthority(name: name, spkiSha256: '', pem: pem('$name.pem'));

  /// Serves `ok` (or a redirect to [redirectTo] for `/redirect`) with [leaf]
  /// and its chain.
  Future<HttpServer> serve(
    String leaf,
    List<String> chain,
    void Function() onRequest, {
    String redirectTo = 'http://localhost:1/',
  }) async {
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode([leaf, ...chain].map((n) => pem('$n.pem')).join()))
      ..usePrivateKeyBytes(utf8.encode(pem('$leaf.key')));
    final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context);
    server.listen((request) {
      onRequest();
      if (request.uri.path == '/redirect') {
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(HttpHeaders.locationHeader, redirectTo);
      } else {
        request.response.write('ok');
      }
      request.response.close();
    }, onError: (_) {});
    return server;
  }
}

/// SHA-256 of the DER SubjectPublicKeyInfo of a PEM certificate, base64.
String _spkiSha256(String pem) {
  final der = _der(pem);
  // Walk the original DER bytes (no re-encoding): Certificate -> tbsCertificate
  // -> [0] version, serial, signature, issuer, validity, subject,
  // subjectPublicKeyInfo.
  final tbs = _derChildren(der, 0).first;
  final spki = _derChildren(der, tbs.start)[6];
  return base64.encode(SHA256Digest().process(der.sublist(spki.start, spki.end)));
}

Uint8List _der(String pem) => base64.decode(
  pem
      .replaceAll('-----BEGIN CERTIFICATE-----', '')
      .replaceAll('-----END CERTIFICATE-----', '')
      .replaceAll(RegExp(r'\s'), ''),
);

/// Start and end offsets of the DER elements inside the constructed element
/// that begins at [offset].
List<({int start, int end})> _derChildren(Uint8List der, int offset) {
  final outer = _derHeader(der, offset);
  final children = <({int start, int end})>[];
  var position = outer.contentStart;
  while (position < outer.end) {
    final child = _derHeader(der, position);
    children.add((start: position, end: child.end));
    position = child.end;
  }
  return children;
}

({int contentStart, int end}) _derHeader(Uint8List der, int offset) {
  var position = offset + 1;
  var length = der[position++];
  if (length & 0x80 != 0) {
    final count = length & 0x7f;
    length = 0;
    for (var i = 0; i < count; i++) {
      length = (length << 8) | der[position++];
    }
  }
  return (contentStart: position, end: position + length);
}

void main() {
  late _TestPki pki;

  setUpAll(() async => pki = await _TestPki.create());
  tearDownAll(() => pki.dir.delete(recursive: true));

  Future<({http.Response? response, Object? error, int served})> fetch({
    required String leaf,
    required List<String> chain,
    required List<String> pinned,
    String path = '/',
  }) async {
    var served = 0;
    final server = await pki.serve(leaf, chain, () => served++);
    final client = PinnedApiClient(
      pinnedHosts: {'localhost'},
      context: pinnedSecurityContext(pinned.map(pki.authority).toList()),
    );
    try {
      final response = await client.get(Uri.parse('https://localhost:${server.port}$path'));
      return (response: response, error: null, served: served);
    } catch (e) {
      return (response: null, error: e, served: served);
    } finally {
      client.close();
      await server.close(force: true);
    }
  }

  group('$PinnedApiClient', () {
    test('accepts a chain that leads to a pinned root', () async {
      final result = await fetch(
        leaf: 'pinned-leaf',
        chain: ['pinned-issuer'],
        pinned: ['pinned-root'],
      );

      expect(result.error, isNull);
      expect(result.response!.body, 'ok');
    });

    test('accepts a chain whose pinned key is only the issuing CA', () async {
      final result = await fetch(
        leaf: 'pinned-leaf',
        chain: ['pinned-issuer'],
        pinned: ['pinned-issuer'],
      );

      expect(result.error, isNull);
      expect(result.response!.body, 'ok');
    });

    test('accepts a chain that matches only the backup key', () async {
      final result = await fetch(
        leaf: 'pinned-leaf',
        chain: ['pinned-issuer'],
        pinned: ['other-root', 'pinned-root'],
      );

      expect(result.error, isNull);
      expect(result.response!.body, 'ok');
    });

    test('accepts a chain that carries the pinned root cross-signed by another root', () async {
      final result = await fetch(
        leaf: 'pinned-leaf',
        chain: ['pinned-issuer', 'pinned-root-cross'],
        pinned: ['pinned-root'],
      );

      expect(result.error, isNull);
      expect(result.response!.body, 'ok');
    });

    test('accepts a cross-signed chain through the pinned cross-signing root', () async {
      final result = await fetch(
        leaf: 'pinned-leaf',
        chain: ['pinned-issuer', 'pinned-root-cross'],
        pinned: ['other-root'],
      );

      expect(result.error, isNull);
      expect(result.response!.body, 'ok');
    });

    test('refuses a root with the pinned name but another key', () async {
      final result = await fetch(
        leaf: 'forged-leaf',
        chain: ['forged-root'],
        pinned: ['pinned-root'],
      );

      expect(result.error, isA<HandshakeException>());
      expect(result.served, 0);
    });

    test('refuses a chain of another CA before any request is served', () async {
      final result = await fetch(leaf: 'other-leaf', chain: [], pinned: ['pinned-root']);

      expect(result.error, isA<HandshakeException>());
      expect(result.served, 0);
    });

    test('a pin refusal raises the same error type as an unpinned TLS failure', () async {
      var served = 0;
      final server = await pki.serve('other-leaf', [], () => served++);
      final unpinned = http.Client();
      final pinned = PinnedApiClient(
        pinnedHosts: {'localhost'},
        context: pinnedSecurityContext([pki.authority('pinned-root')]),
      );
      addTearDown(() async {
        unpinned.close();
        pinned.close();
        await server.close(force: true);
      });
      final url = Uri.parse('https://localhost:${server.port}/');

      // The platform trust store does not know the throwaway CA either, so
      // the ordinary client fails the handshake the same way.
      Object? unpinnedError;
      Object? pinnedError;
      try {
        await unpinned.get(url);
      } catch (e) {
        unpinnedError = e;
      }
      try {
        await pinned.get(url);
      } catch (e) {
        pinnedError = e;
      }

      expect(unpinnedError, isA<HandshakeException>());
      expect(pinnedError.runtimeType, unpinnedError.runtimeType);
      expect(served, 0);
    });

    test('refuses an incomplete chain the pinned root cannot verify', () async {
      final result = await fetch(leaf: 'pinned-leaf', chain: [], pinned: ['pinned-root']);

      expect(result.error, isA<HandshakeException>());
      expect(result.served, 0);
    });

    test('does not follow redirects of a pinned host', () async {
      final result = await fetch(
        leaf: 'pinned-leaf',
        chain: ['pinned-issuer'],
        pinned: ['pinned-root'],
        path: '/redirect',
      );

      expect(result.error, isNull);
      expect(result.response!.statusCode, HttpStatus.found);
      expect(result.served, 1);
    });

    test('refuses plain http to a pinned host without sending it', () async {
      var unpinnedCalls = 0;
      final client = PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((_) async {
          unpinnedCalls++;
          return http.Response('', 200);
        }),
      );

      await expectLater(
        client.get(Uri.parse('http://api.dfx.swiss/v1/auth')),
        throwsA(isA<HandshakeException>()),
      );
      expect(unpinnedCalls, 0);
    });

    test('treats the trailing-dot form of a pinned host as pinned', () async {
      var unpinnedCalls = 0;
      final client = PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((_) async {
          unpinnedCalls++;
          return http.Response('', 200);
        }),
      );

      await expectLater(
        client.get(Uri.parse('http://API.dfx.swiss./v1/auth')),
        throwsA(isA<HandshakeException>()),
      );
      expect(unpinnedCalls, 0);
      expect(PinnedApiClient.normalizeHost('Dev-Api.Dfx.Swiss..'), 'dev-api.dfx.swiss');
    });

    test('refuses an untrusted chain on the trailing-dot host form', () async {
      var served = 0;
      final server = await pki.serve('other-leaf', [], () => served++);
      final client = PinnedApiClient(
        pinnedHosts: {'localhost'},
        context: pinnedSecurityContext([pki.authority('pinned-root')]),
      );
      addTearDown(() async {
        client.close();
        await server.close(force: true);
      });

      await expectLater(
        client.get(Uri.parse('https://localhost.:${server.port}/')),
        throwsA(isA<HandshakeException>()),
      );
      expect(served, 0);
    });

    test('a redirect from another host to a pinned host is pinned', () async {
      // The other host and the redirect target both serve a chain of the
      // other root, which the unpinned client trusts. If the unpinned client
      // followed the redirect itself, it would reach the pinned host with that
      // trust; the hop must go through the pinned client instead.
      var servedPinned = 0;
      var servedOther = 0;
      final pinnedServer = await pki.serve('other-leaf', [], () => servedPinned++);
      final otherServer = await pki.serve(
        'other-leaf',
        [],
        () => servedOther++,
        redirectTo: 'https://localhost:${pinnedServer.port}/',
      );
      final client = PinnedApiClient(
        pinnedHosts: {'localhost'},
        context: pinnedSecurityContext([pki.authority('pinned-root')]),
        unpinned: IOClient(
          HttpClient(context: pinnedSecurityContext([pki.authority('other-root')])),
        ),
      );
      addTearDown(() async {
        client.close();
        await pinnedServer.close(force: true);
        await otherServer.close(force: true);
      });

      await expectLater(
        client.get(Uri.parse('https://127.0.0.1:${otherServer.port}/redirect')),
        throwsA(isA<HandshakeException>()),
      );
      expect(servedOther, 1);
      expect(servedPinned, 0);
    });

    test('a redirect from another host to plain http on a pinned host is refused', () async {
      var calls = 0;
      final client = PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((_) async {
          calls++;
          return http.Response(
            '',
            HttpStatus.found,
            headers: {'location': 'http://api.dfx.swiss/v1/auth'},
          );
        }),
      );

      await expectLater(
        client.get(Uri.parse('https://example.org/')),
        throwsA(isA<HandshakeException>()),
      );
      expect(calls, 1);
    });

    test('follows redirects between other hosts hop by hop', () async {
      final seen = <http.BaseRequest>[];
      final client = PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((request) async {
          seen.add(request);
          return switch (request.url.path) {
            '/a' => http.Response('', HttpStatus.found, headers: {'location': '/b'}),
            '/b' => http.Response(
              '',
              HttpStatus.seeOther,
              headers: {'location': 'https://example.net/c'},
            ),
            _ => http.Response('done', 200),
          };
        }),
      );

      final response = await client.get(
        Uri.parse('https://example.org/a'),
        headers: {'Authorization': 'Bearer secret', 'X-Client': 'app'},
      );

      expect(response.body, 'done');
      expect(seen.map((r) => r.url.toString()), [
        'https://example.org/a',
        'https://example.org/b',
        'https://example.net/c',
      ]);
      expect(seen.every((r) => !r.followRedirects), isTrue);
      expect(seen[1].headers['authorization'], 'Bearer secret');
      expect(seen[2].headers['authorization'], isNull);
      expect(seen[2].headers['x-client'], 'app');
    });

    test('stops after the redirect limit of the request', () async {
      var calls = 0;
      final client = PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((_) async {
          calls++;
          return http.Response('', HttpStatus.found, headers: {'location': '/again'});
        }),
      );

      await expectLater(
        client.get(Uri.parse('https://example.org/')),
        throwsA(isA<http.ClientException>()),
      );
      expect(calls, http.Request('GET', Uri()).maxRedirects + 1);
    });

    test('returns a 307 to a POST, which dart:io does not follow either', () async {
      var calls = 0;
      final client = PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((_) async {
          calls++;
          return http.Response(
            '',
            HttpStatus.temporaryRedirect,
            headers: {'location': 'https://api.dfx.swiss/'},
          );
        }),
      );

      final response = await client.post(Uri.parse('https://example.org/'), body: 'x');

      expect(response.statusCode, HttpStatus.temporaryRedirect);
      expect(calls, 1);
    });

    test('passes requests to other hosts to the unpinned client', () async {
      Uri? seen;
      final client = PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((request) async {
          seen = request.url;
          return http.Response('other', 200);
        }),
      );

      final response = await client.get(Uri.parse('https://example.org/x'));

      expect(response.body, 'other');
      expect(seen, Uri.parse('https://example.org/x'));
    });

    group('redirects of other hosts', () {
      /// A client whose unpinned side redirects `/start` to [location] and
      /// answers every other path with `done`; [seen] collects every request.
      PinnedApiClient redirecting(String location, List<http.BaseRequest> seen) => PinnedApiClient(
        pinnedHosts: pinnedApiHosts,
        unpinned: MockClient((request) async {
          seen.add(request);
          if (request.url.path == '/start') {
            return http.Response('', HttpStatus.found, headers: {'location': location});
          }
          return http.Response('done', 200);
        }),
      );

      const credentials = {
        'Authorization': 'Bearer secret',
        'Cookie': 'session=secret',
        'X-Client': 'app',
      };

      test('carry the cookie and the authorization within the same origin', () async {
        final seen = <http.BaseRequest>[];
        final client = redirecting('/next', seen);

        await client.get(Uri.parse('https://example.org/start'), headers: credentials);

        expect(seen.map((r) => r.url.toString()), [
          'https://example.org/start',
          'https://example.org/next',
        ]);
        expect(seen[1].headers['cookie'], 'session=secret');
        expect(seen[1].headers['authorization'], 'Bearer secret');
      });

      test('drop the cookie and the authorization on another host', () async {
        final seen = <http.BaseRequest>[];
        final client = redirecting('https://example.net/next', seen);

        await client.get(Uri.parse('https://example.org/start'), headers: credentials);

        expect(seen[1].url, Uri.parse('https://example.net/next'));
        expect(seen[1].headers['cookie'], isNull);
        expect(seen[1].headers['authorization'], isNull);
        expect(seen[1].headers['x-client'], 'app');
      });

      test('drop the credentials on a downgrade from https to http on the same host', () async {
        final seen = <http.BaseRequest>[];
        final client = redirecting('http://example.org/next', seen);

        final response = await client.get(
          Uri.parse('https://example.org/start'),
          headers: credentials,
        );

        expect(response.body, 'done');
        expect(seen[1].url, Uri.parse('http://example.org/next'));
        expect(seen[1].headers['cookie'], isNull);
        expect(seen[1].headers['authorization'], isNull);
        expect(seen[1].headers['x-client'], 'app');
      });

      test('drop the credentials on another port of the same host', () async {
        final seen = <http.BaseRequest>[];
        final client = redirecting('https://example.org:8443/next', seen);

        await client.get(Uri.parse('https://example.org/start'), headers: credentials);

        expect(seen[1].url, Uri.parse('https://example.org:8443/next'));
        expect(seen[1].headers['cookie'], isNull);
        expect(seen[1].headers['authorization'], isNull);
        expect(seen[1].headers['x-client'], 'app');
      });

      test('do not carry the host header to the next hop', () async {
        final seen = <http.BaseRequest>[];
        final client = redirecting('/next', seen);

        await client.get(
          Uri.parse('https://example.org/start'),
          headers: {'Host': 'example.org', 'X-Client': 'app'},
        );

        expect(seen[0].headers['host'], 'example.org');
        expect(seen[1].headers.containsKey('host'), isFalse);
        expect(seen[1].headers['x-client'], 'app');
      });

      test('are not followed for a GET that asks not to follow them', () async {
        final seen = <http.BaseRequest>[];
        final client = redirecting('https://example.net/next', seen);
        final request = http.Request('GET', Uri.parse('https://example.org/start'))
          ..followRedirects = false;

        final response = await http.Response.fromStream(await client.send(request));

        expect(response.statusCode, HttpStatus.found);
        expect(response.headers['location'], 'https://example.net/next');
        expect(seen, hasLength(1));
        expect(seen.single.followRedirects, isFalse);
      });

      test('are followed for HEAD', () async {
        final seen = <http.BaseRequest>[];
        final client = redirecting('https://example.net/next', seen);

        final response = await client.head(Uri.parse('https://example.org/start'));

        expect(response.statusCode, 200);
        expect(seen.map((r) => r.method), ['HEAD', 'HEAD']);
        expect(seen[1].url, Uri.parse('https://example.net/next'));
      });

      test('continue a 303 to a POST as a GET without the body', () async {
        final seen = <http.BaseRequest>[];
        final bodies = <String>[];
        final client = PinnedApiClient(
          pinnedHosts: pinnedApiHosts,
          unpinned: MockClient((request) async {
            seen.add(request);
            bodies.add(request.body);
            if (request.url.path == '/start') {
              return http.Response(
                '',
                HttpStatus.seeOther,
                headers: {'location': 'https://example.net/next'},
              );
            }
            return http.Response('done', 200);
          }),
        );

        final response = await client.post(
          Uri.parse('https://example.org/start'),
          headers: {...credentials, 'Content-Type': 'application/json'},
          body: '{"a":1}',
        );

        expect(response.body, 'done');
        expect(seen.map((r) => r.method), ['POST', 'GET']);
        expect(bodies, ['{"a":1}', '']);
        expect(seen[1].url, Uri.parse('https://example.net/next'));
        expect(seen[1].headers['content-type'], isNull);
        expect(seen[1].headers['authorization'], isNull);
        expect(seen[1].headers['cookie'], isNull);
        expect(seen[1].headers['x-client'], 'app');
      });

      test('pin the GET after a 303 to a POST when it leads to a pinned host', () async {
        var calls = 0;
        final client = PinnedApiClient(
          pinnedHosts: pinnedApiHosts,
          unpinned: MockClient((_) async {
            calls++;
            return http.Response(
              '',
              HttpStatus.seeOther,
              headers: {'location': 'http://api.dfx.swiss/v1/auth'},
            );
          }),
        );

        await expectLater(
          client.post(Uri.parse('https://example.org/start'), body: 'x'),
          throwsA(isA<HandshakeException>()),
        );
        expect(calls, 1);
      });

      test('are returned for other methods, also a 303', () async {
        for (final method in ['PUT', 'PATCH', 'DELETE']) {
          final seen = <http.BaseRequest>[];
          final client = PinnedApiClient(
            pinnedHosts: pinnedApiHosts,
            unpinned: MockClient((request) async {
              seen.add(request);
              return http.Response(
                '',
                HttpStatus.seeOther,
                headers: {'location': 'https://example.net/next'},
              );
            }),
          );

          final response = await http.Response.fromStream(
            await client.send(http.Request(method, Uri.parse('https://example.org/start'))),
          );

          expect(response.statusCode, HttpStatus.seeOther, reason: method);
          expect(seen, hasLength(1), reason: method);
        }
      });

      test('return a redirect status without a location to the caller', () async {
        var calls = 0;
        final client = PinnedApiClient(
          pinnedHosts: pinnedApiHosts,
          unpinned: MockClient((_) async {
            calls++;
            return http.Response('moved', HttpStatus.found);
          }),
        );

        final response = await client.get(Uri.parse('https://example.org/start'));

        expect(response.statusCode, HttpStatus.found);
        expect(response.body, 'moved');
        expect(calls, 1);
      });
    });
  });

  group('pinned DFX API configuration', () {
    test('pins the mainnet and the testnet API host', () {
      for (final mode in NetworkMode.values) {
        expect(pinnedApiHosts, contains(ApiConfig(networkMode: mode).apiHost));
      }
    });

    test('pins the roots of every certificate authority of the edge provider', () {
      final names = pinnedCertificateAuthorities.map((a) => a.name).join('\n');
      for (final authority in [
        "Let's Encrypt",
        'Google Trust Services',
        'SSL.com',
        'Sectigo',
        'DigiCert',
      ]) {
        expect(names, contains(authority));
      }
      final hashes = pinnedCertificateAuthorities.map((a) => a.spkiSha256).toSet();
      expect(hashes, hasLength(pinnedCertificateAuthorities.length));
    });

    test('every pinned authority is a self-signed root', () {
      for (final authority in pinnedCertificateAuthorities) {
        final der = _der(authority.pem);
        final tbs = _derChildren(der, 0).first;
        final fields = _derChildren(der, tbs.start);
        // issuer (index 3) equals subject (index 5)
        expect(
          der.sublist(fields[3].start, fields[3].end),
          der.sublist(fields[5].start, fields[5].end),
          reason: authority.name,
        );
      }
    });

    for (final authority in pinnedCertificateAuthorities) {
      test('${authority.name} carries its pinned key', () {
        expect(_spkiSha256(authority.pem), authority.spkiSha256);
      });
    }

    test('the bundled authorities load into a security context', () {
      expect(pinnedSecurityContext, returnsNormally);
    });
  });
}
