// Requirement 3: a connection needs a Verify attestation of its own origin.
// An attestation an attacker copied from a genuine session of an allowlisted
// website must not make another proposal VALID. reown_core 1.5.2 binds the
// attestation to the message it attests; these tests run that SDK code and the
// app's mapping of the result.
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart' show Mock;
import 'package:realunit_wallet/packages/walletconnect/walletconnect_allowlist.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_http_client.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/verify/i_verify_store.dart';
import 'package:reown_core/verify/verify.dart';

class _MockVerifyStore extends Mock implements IVerifyStore {}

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
