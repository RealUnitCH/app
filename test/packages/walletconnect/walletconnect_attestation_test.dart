// Requirement 3: a connection needs a Verify attestation of its own origin.
// An attestation an attacker copied from a genuine session of an allowlisted
// website must not make another proposal VALID. reown_core 1.5.3 binds the
// attestation to the message it attests; these tests run that SDK code and the
// app's mapping of the result.
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart' show Mock;
import 'package:realunit_wallet/packages/walletconnect/relay_verification.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_allowlist.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_http_client.dart';
import 'package:reown_core/pairing/pairing.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/verify/i_verify.dart';
import 'package:reown_core/verify/i_verify_store.dart';
import 'package:reown_core/verify/verify.dart';
import 'package:reown_walletkit/reown_walletkit.dart' show ReownWalletKit;

class _MockVerifyStore extends Mock implements IVerifyStore {}

// Supply already signature-checked claims to the real SDK binding policy.
class _VerifyFixture extends Mock implements IVerify {
  _VerifyFixture(this.policy);

  final Verify policy;

  @override
  Future<AttestationResponse?> resolve({
    required String attestationId,
    required String? attestationJWT,
    String? encryptedId,
  }) async {
    expect(attestationId, 'plaintext-digest');
    if (encryptedId == null || attestationJWT == null) return null;
    return policy.attestationResponseFromClaims(encryptedId, _claims(id: attestationJWT));
  }

  @override
  Validation getValidation(AttestationResponse? attestation, Uri? metadataUri) =>
      policy.getValidation(attestation, metadataUri);

  var inits = 0;

  @override
  Future<void> init() async => inits++;
}

/// WalletKit's own sign handlers, as registered on the pairing of [core].
const _signMethods = ['wc_sessionPropose', 'wc_sessionRequest', 'wc_sessionAuthenticate'];

/// A core whose Verify server and every other host answer locally.
ReownCore _offlineCore() => ReownCore(
  projectId: 'test',
  memoryStore: true,
  httpClient: WalletConnectHttpClient(
    client: MockClient((request) async => http.Response('', 404)),
  ),
);

/// Starts what WalletKit's sign engine needs to register its handlers,
/// without the relay connection.
Future<void> _initSign(ReownWalletKit walletKit) async {
  await walletKit.core.storage.init();
  await walletKit.core.crypto.init();
  await walletKit.reOwnSign.init();
}

/// Far in the future, so no claim of these tests expires.
const _expiry = 4102444800;

VerifyClaims _claims({
  required String id,
  String origin = 'https://shares.realunit.ch',
  bool isVerified = true,
  bool? isScam,
}) => VerifyClaims(
  origin: origin,
  id: id,
  isScam: isScam,
  expiration: _expiry,
  isVerified: isVerified,
);

void main() {
  late Verify verify;

  setUp(() {
    verify = Verify(
      core: ReownCore(
        projectId: 'test',
        memoryStore: true,
        httpClient: const WalletConnectHttpClient(),
      ),
      httpClient: const WalletConnectHttpClient(),
      verifyStore: _MockVerifyStore(),
    );
  });

  for (final method in ['wc_sessionPropose', 'wc_sessionRequest']) {
    test('$method binds concurrent Verify calls to their own relay ciphertext', () async {
      final core = ReownCore(projectId: 'test', memoryStore: true);
      core.verify = _VerifyFixture(verify);
      bindRelayVerification(core);
      final pairing = core.pairing as Pairing;
      pairing.register(
        method: method,
        type: ProtocolType.sign,
        function: (topic, request, [jwt, transport = TransportType.relay]) async {
          await Future<void>.delayed(Duration.zero);
          return core.verify.resolve(attestationId: 'plaintext-digest', attestationJWT: jwt);
        },
      );
      final handler = pairing.routerMapRequest[method]!.function as EncryptedMessageRequestFunction;
      final request = JsonRpcRequest(id: 1, method: method);
      final hash = core.crypto.getUtils().hashMessage;
      Future<AttestationResponse?> dispatch(String? wire, String id) async =>
          await handler('topic', request, id, TransportType.relay, wire) as AttestationResponse?;

      final results = await Future.wait([
        dispatch('wire-a', hash('wire-a')),
        dispatch('wire-b', hash('wire-b')),
        dispatch('wire-b', hash('wire-a')),
        dispatch('wire-a', 'plaintext-digest'),
        dispatch(null, hash('wire-a')),
      ]);
      expect(results[0]?.attestationId, hash('wire-a'));
      expect(results[1]?.attestationId, hash('wire-b'));
      expect(results.skip(2), everyElement(isNull));
    });
  }

  group('WalletKit built by createVerifiedWalletKit', () {
    const metadata = PairingMetadata(
      name: 'test',
      description: 'test',
      url: 'https://realunit.app',
      icons: [],
    );

    test('registers every sign handler on the bound core with the relay message', () async {
      final core = _offlineCore();
      final walletKit = createVerifiedWalletKit(core: core, metadata: metadata);
      await _initSign(walletKit);

      expect(walletKit.core, same(core));
      expect(core.verify, isNot(isA<Verify>()));
      final pairing = core.pairing as Pairing;
      for (final method in _signMethods) {
        expect(
          pairing.routerMapRequest[method]?.function,
          isA<EncryptedMessageRequestFunction>(),
          reason: method,
        );
      }
    });

    test('without the binding the sign handlers never see the relay message', () async {
      final core = _offlineCore();
      await _initSign(ReownWalletKit(core: core, metadata: metadata));

      final pairing = core.pairing as Pairing;
      for (final method in _signMethods) {
        expect(
          pairing.routerMapRequest[method]?.function,
          isNot(isA<EncryptedMessageRequestFunction>()),
          reason: method,
        );
      }
    });
  });

  test('an empty relay message binds nothing, and an encryptedId given directly is kept', () async {
    final core = ReownCore(projectId: 'test', memoryStore: true);
    final fixture = _VerifyFixture(verify);
    core.verify = fixture;
    bindRelayVerification(core);
    final pairing = core.pairing as Pairing;
    pairing.register(
      method: 'wc_sessionPropose',
      type: ProtocolType.sign,
      function: (topic, request, [jwt, transport = TransportType.relay]) =>
          core.verify.resolve(attestationId: 'plaintext-digest', attestationJWT: jwt),
    );
    final handler =
        pairing.routerMapRequest['wc_sessionPropose']!.function as EncryptedMessageRequestFunction;
    const request = JsonRpcRequest(id: 1, method: 'wc_sessionPropose');
    final hash = core.crypto.getUtils().hashMessage;

    expect(await handler('topic', request, hash(''), TransportType.relay, ''), isNull);
    final direct = await core.verify.resolve(
      attestationId: 'plaintext-digest',
      attestationJWT: hash('wire-a'),
      encryptedId: hash('wire-a'),
    );
    expect(direct?.attestationId, hash('wire-a'));
    await core.verify.init();
    expect(fixture.inits, 1);
  });

  test('handlers of other protocols and the Verify validation are left as they are', () async {
    final core = ReownCore(projectId: 'test', memoryStore: true);
    core.verify = _VerifyFixture(verify);
    bindRelayVerification(core);
    final pairing = core.pairing as Pairing;
    dynamic ping(String topic, JsonRpcRequest request, [String? jwt, TransportType? transport]) =>
        null;
    pairing.register(method: 'wc_test', type: ProtocolType.pair, function: ping);

    expect(pairing.routerMapRequest['wc_test']!.function, same(ping));
    expect(
      core.verify.getValidation(
        verify.attestationResponseFromClaims('this', _claims(id: 'this')),
        Uri.parse('https://shares.realunit.ch'),
      ),
      Validation.VALID,
    );
  });

  group('Verify attestation binding (reown_core)', () {
    test('a replayed attestation of an allowlisted origin for another proposal is not trusted', () {
      for (final origin in ['https://shares.realunit.ch', 'https://app.dfx.swiss']) {
        expect(
          verify.attestationResponseFromClaims(
            'attestation-of-this-proposal',
            _claims(id: 'attestation-of-another-proposal', origin: origin),
          ),
          isNull,
          reason: origin,
        );
      }
    });

    test('an attestation the Verify server did not mark as verified is not trusted', () {
      expect(
        verify.attestationResponseFromClaims('this', _claims(id: 'this', isVerified: false)),
        isNull,
      );
    });

    test('an attestation bound to this proposal gives its origin', () {
      final response = verify.attestationResponseFromClaims('this', _claims(id: 'this'));

      expect(response?.origin, 'https://shares.realunit.ch');
      expect(response?.isScam, isNot(true));
    });

    test('an attestation that cannot be validated is not looked up anywhere else', () async {
      final requested = <Uri>[];
      final offline = Verify(
        core: ReownCore(projectId: 'test', memoryStore: true),
        httpClient: WalletConnectHttpClient(
          client: MockClient((request) async {
            requested.add(request.url);
            return http.Response('', 404);
          }),
        ),
        verifyStore: _MockVerifyStore(),
      );

      await expectLater(
        offline.resolve(attestationId: 'this', attestationJWT: 'copied.jwt.token'),
        throwsA(isA<AttestationNotValid>()),
      );
      expect(requested.where((url) => url.path.contains('/attestation/')), isEmpty);
    });

    test('a scam attestation bound to this proposal is reported as scam', () {
      final response = verify.attestationResponseFromClaims(
        'this',
        _claims(id: 'this', isVerified: false, isScam: true),
      );

      expect(response?.isScam, isTrue);
    });
  });

  group('the app reading an attestation that was not trusted', () {
    // reown_core throws AttestationNotValid for it, and reown_sign 1.3.8 then
    // reports UNKNOWN with the origin the dApp claims in its own metadata.
    const untrusted = VerifyContext(
      origin: 'https://shares.realunit.ch',
      validation: Validation.UNKNOWN,
      verifyUrl: 'https://verify.walletconnect.org',
    );

    test('is not VALID, so the claimed allowlisted origin does not help', () {
      final status = mapWalletConnectVerify(
        isScam: untrusted.isScam == true,
        validationName: untrusted.validation.name,
      );

      expect(status, WalletConnectVerifyStatus.unknown);
      expect(WalletConnectAllowlist.isAllowedOrigin(attestedOriginUrl(untrusted.origin)), isTrue);
    });
  });
}
