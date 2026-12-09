import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/screens/walletconnect/cubits/walletconnect_scan/walletconnect_scan_cubit.dart';

void main() {
  const pairing =
      'wc:00e46b69-d0cc-4b3e-b6a2-cee442f97188@2?relay-protocol=irn&symKey=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  group('$WalletConnectScanCubit', () {
    test('starts scanning', () {
      expect(WalletConnectScanCubit().state, const WalletConnectScanScanning());
    });

    blocTest<WalletConnectScanCubit, WalletConnectScanState>(
      'a pairing URI emits the decoded pairing',
      build: WalletConnectScanCubit.new,
      act: (cubit) => cubit.onCodeDetected(pairing),
      expect: () => [const WalletConnectScanDecoded(pairing)],
    );

    blocTest<WalletConnectScanCubit, WalletConnectScanState>(
      'a wrapped app link emits the inner pairing URI',
      build: WalletConnectScanCubit.new,
      act: (cubit) => cubit.onCodeDetected(
        'realunit-wallet://wc?uri=${Uri.encodeComponent(pairing)}',
      ),
      expect: () => [const WalletConnectScanDecoded(pairing)],
    );

    blocTest<WalletConnectScanCubit, WalletConnectScanState>(
      'any other code emits invalid',
      build: WalletConnectScanCubit.new,
      act: (cubit) => cubit.onCodeDetected('https://example.com'),
      expect: () => [const WalletConnectScanInvalid()],
    );

    blocTest<WalletConnectScanCubit, WalletConnectScanState>(
      'further frames are ignored while a decoded pairing is held',
      build: WalletConnectScanCubit.new,
      act: (cubit) => cubit
        ..onCodeDetected(pairing)
        ..onCodeDetected('https://example.com')
        ..onCodeDetected(pairing),
      expect: () => [const WalletConnectScanDecoded(pairing)],
    );

    blocTest<WalletConnectScanCubit, WalletConnectScanState>(
      'reset re-arms the scanner after a decode',
      build: WalletConnectScanCubit.new,
      act: (cubit) => cubit
        ..onCodeDetected(pairing)
        ..reset()
        ..onCodeDetected(pairing),
      expect: () => [
        const WalletConnectScanDecoded(pairing),
        const WalletConnectScanScanning(),
        const WalletConnectScanDecoded(pairing),
      ],
    );

    test('states compare by value', () {
      expect(const WalletConnectScanDecoded('a'), const WalletConnectScanDecoded('a'));
      expect(const WalletConnectScanDecoded('a'), isNot(const WalletConnectScanDecoded('b')));
      expect(const WalletConnectScanInvalid().props, isEmpty);
    });
  });
}
