import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';

void main() {
  group('mapWalletConnectVerify', () {
    test('VALID maps to valid', () {
      expect(
        mapWalletConnectVerify(isScam: false, validationName: 'VALID'),
        WalletConnectVerifyStatus.valid,
      );
    });

    test('INVALID maps to invalid', () {
      expect(
        mapWalletConnectVerify(isScam: false, validationName: 'INVALID'),
        WalletConnectVerifyStatus.invalid,
      );
    });

    test('UNKNOWN, null, and garbage map to unknown', () {
      expect(
        mapWalletConnectVerify(isScam: false, validationName: 'UNKNOWN'),
        WalletConnectVerifyStatus.unknown,
      );
      expect(
        mapWalletConnectVerify(isScam: false, validationName: null),
        WalletConnectVerifyStatus.unknown,
      );
      expect(
        mapWalletConnectVerify(isScam: false, validationName: 'not-a-status'),
        WalletConnectVerifyStatus.unknown,
      );
    });

    test('SCAM maps to scam', () {
      expect(
        mapWalletConnectVerify(isScam: false, validationName: 'SCAM'),
        WalletConnectVerifyStatus.scam,
      );
    });

    test('isScam true maps to scam for any validationName', () {
      expect(
        mapWalletConnectVerify(isScam: true, validationName: 'VALID'),
        WalletConnectVerifyStatus.scam,
      );
      expect(
        mapWalletConnectVerify(isScam: true, validationName: null),
        WalletConnectVerifyStatus.scam,
      );
    });

    test(
      'Validation.SCAM toString form must not become valid via substring match',
      () {
        expect(
          mapWalletConnectVerify(
            isScam: false,
            validationName: 'Validation.SCAM',
          ),
          WalletConnectVerifyStatus.unknown,
        );
      },
    );
  });

  group('attestedOriginUrl', () {
    test('returns trimmed Verify origin and drops empty', () {
      expect(attestedOriginUrl('https://shares.realunit.ch'), 'https://shares.realunit.ch');
      expect(attestedOriginUrl('  https://app.dfx.swiss  '), 'https://app.dfx.swiss');
      expect(attestedOriginUrl(null), isNull);
      expect(attestedOriginUrl(''), isNull);
      expect(attestedOriginUrl('   '), isNull);
    });
  });

  group('parseEip155ChainId', () {
    test('reads a decimal eip155 chain', () {
      expect(parseEip155ChainId('eip155:1'), 1);
      expect(parseEip155ChainId('eip155:11155111'), 11155111);
      expect(parseEip155ChainId('eip155:137'), 137);
    });

    test('reads nothing else', () {
      for (final value in [
        'eip155:0x1',
        'eip155:+1',
        'eip155:01',
        'eip155:0',
        'eip155:',
        'eip155:abc',
        'eip155:1:2',
        ' eip155:1',
        'eip155:1 ',
        'EIP155:1',
        'solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp',
        '1',
        '',
        'eip155:1234567890123456789',
      ]) {
        expect(parseEip155ChainId(value), isNull, reason: value);
      }
    });
  });
}
