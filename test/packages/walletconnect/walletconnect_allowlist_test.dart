import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_allowlist.dart';

void main() {
  group('WalletConnectAllowlist', () {
    test('allows exactly the two https origins', () {
      expect(WalletConnectAllowlist.allowedHosts, ['shares.realunit.ch', 'app.dfx.swiss']);
      expect(WalletConnectAllowlist.isAllowedOrigin('https://shares.realunit.ch'), isTrue);
      expect(WalletConnectAllowlist.isAllowedOrigin('https://app.dfx.swiss'), isTrue);
      expect(WalletConnectAllowlist.isAllowedOrigin('https://shares.realunit.ch/'), isTrue);
      expect(WalletConnectAllowlist.isAllowedOrigin('https://APP.DFX.SWISS'), isTrue);
      expect(WalletConnectAllowlist.isAllowedOrigin(' https://app.dfx.swiss '), isTrue);
      // The default https port names the same origin.
      expect(WalletConnectAllowlist.isAllowedOrigin('https://app.dfx.swiss:443'), isTrue);
    });

    test('rejects subdomains and parent domains of the allowed hosts', () {
      for (final origin in [
        'https://www.shares.realunit.ch',
        'https://evil.shares.realunit.ch',
        'https://realunit.ch',
        'https://www.app.dfx.swiss',
        'https://dev.app.dfx.swiss',
        'https://dfx.swiss',
        'https://api.dfx.swiss',
        'https://shares.realunit.ch.',
        'https://app.dfx.swiss.',
      ]) {
        expect(WalletConnectAllowlist.isAllowedOrigin(origin), isFalse, reason: origin);
      }
    });

    test('rejects the later dashboard extension and the former providers', () {
      for (final origin in [
        'https://dashboard.realunit.app',
        'https://realunit.app',
        'https://aktionariat.com',
        'https://tokeninfo.aktionariat.com',
        'https://frankencoin.com',
        'https://app.frankencoin.com',
      ]) {
        expect(WalletConnectAllowlist.isAllowedOrigin(origin), isFalse, reason: origin);
      }
    });

    test('rejects look-alike hosts', () {
      for (final origin in [
        'https://shares.realunit.ch.evil.com',
        'https://app.dfx.swiss.evil.com',
        'https://notshares.realunit.ch',
        'https://app-dfx.swiss',
        'https://shares-realunit.ch',
        'https://etherscan.io',
      ]) {
        expect(WalletConnectAllowlist.isAllowedOrigin(origin), isFalse, reason: origin);
      }
      expect(WalletConnectAllowlist.isAllowedOrigin(null), isFalse);
      expect(WalletConnectAllowlist.isAllowedOrigin(''), isFalse);
      expect(WalletConnectAllowlist.isAllowedOrigin('   '), isFalse);
    });

    test('rejects every scheme other than https', () {
      for (final origin in [
        'http://shares.realunit.ch',
        'http://app.dfx.swiss',
        'wss://app.dfx.swiss',
        'ftp://app.dfx.swiss',
        'file://app.dfx.swiss',
        'javascript:app.dfx.swiss',
        'mailto:x@app.dfx.swiss',
        '//shares.realunit.ch',
        '//app.dfx.swiss',
      ]) {
        expect(WalletConnectAllowlist.isAllowedOrigin(origin), isFalse, reason: origin);
      }
    });

    test('rejects user info that would borrow an allowed host', () {
      for (final origin in [
        'https://evil@shares.realunit.ch',
        'https://user:pass@app.dfx.swiss',
        'https://app.dfx.swiss@evil.com',
        'evil@app.dfx.swiss',
      ]) {
        expect(WalletConnectAllowlist.isAllowedOrigin(origin), isFalse, reason: origin);
      }
    });

    test('rejects anything beyond a plain origin', () {
      for (final origin in [
        'https://app.dfx.swiss:8443',
        'https://shares.realunit.ch:80',
        'https://shares.realunit.ch/login',
        'https://shares.realunit.ch?x=1',
        'https://shares.realunit.ch#x',
      ]) {
        expect(WalletConnectAllowlist.isAllowedOrigin(origin), isFalse, reason: origin);
      }
    });

    test('rejects a bare host without a scheme', () {
      // A bare host is a link-mode origin without a Verify attestation.
      expect(WalletConnectAllowlist.isAllowedOrigin('shares.realunit.ch'), isFalse);
      expect(WalletConnectAllowlist.isAllowedOrigin('app.dfx.swiss'), isFalse);
    });
  });
}
