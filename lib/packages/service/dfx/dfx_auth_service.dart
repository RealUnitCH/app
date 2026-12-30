import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/signing_cancelled_exception.dart';
import 'package:realunit_wallet/packages/wallet/wallet_account.dart';

/// Fire-and-forget pre-warm of the auth signature, shared by every onboarding
/// flow (create / restore / BitBox-pair). The lazy path in
/// [DFXAuthService.getSignature] is still the safety net — this just primes
/// the cache so the first authenticated call doesn't have to round-trip
/// through the hardware wallet again. Failures surface at SEVERE so support
/// has a debug-log breadcrumb when a fresh BitBox confirmation pops up
/// unexpectedly on the next call.
Future<void> warmAuthSignature(
  DFXAuthService authService,
  AWalletAccount account, {
  required String loggerName,
}) async {
  try {
    await authService.ensureSignatureFor(account);
  } catch (e) {
    developer.log(
      'initial signature capture failed — next authenticated call '
      'will trigger a fresh signature request: $e',
      name: loggerName,
      level: 1000, // SEVERE
    );
  }
}

abstract class DFXAuthService {
  static const walletName = 'RealUnit';
  static const _signMessageTimeout = Duration(minutes: 3);
  static const _httpTimeout = Duration(seconds: 20);

  /// Auth sign-in message, derived locally from the address. Mirrors the
  /// server's `Config.auth.signMessageGeneral` template (DFXswiss/api): the
  /// backend re-derives this exact string from the address on every verify
  /// (stateless, no nonce) and accepts it, so there is no need to first
  /// round-trip through `GET /v1/auth/signMessage`. Dropping that call also
  /// removes a network-timeout failure mode from the onboarding/pairing flow.
  static const signMessageBody =
      'By_signing_this_message,_you_confirm_that_you_are_the_sole_owner_'
      'of_the_provided_Blockchain_address._Your_ID:_';
  static const devSignMessageMarker = '[dev]_';

  final String authPath = '/v1/auth';
  final AppStore appStore;
  final WalletService walletService;

  DFXAuthService(this.appStore, this.walletService);

  String get host => appStore.apiConfig.apiHost;

  AWalletAccount get wallet => appStore.wallet.currentAccount;

  String get walletAddress => wallet.primaryAddress.address.hexEip55;

  String getSignMessage() => buildSignMessage(walletAddress);

  String unprefixedSignMessage(String address) => '$signMessageBody$address';

  String buildSignMessage(String address) {
    final marker =
        appStore.apiConfig.networkMode.isTestnet ? devSignMessageMarker : '';
    return '$marker${unprefixedSignMessage(address)}';
  }

  bool _cachedSignatureMatches(String address, String message) {
    final cache = appStore.sessionCache;
    if (cache.signature == null || cache.signatureAddress != address) return false;
    // Rows written before the message was stored were signed with the
    // unprefixed mainnet text. A missing message is that text, not a hit
    // for the dev prefix.
    final stored = cache.signatureMessage ?? unprefixedSignMessage(address);
    return stored == message;
  }

  /// Create-and-persist the auth signature for [account] without going through
  /// `appStore.wallet`. Used during the BitBox pairing flow so the signature is
  /// captured while the hardware wallet is guaranteed connected — every
  /// subsequent buy / KYC / user-data call can then run off the cached
  /// signature without needing the BitBox.
  ///
  /// No-op if a signature for this address is already in the cache.
  Future<void> ensureSignatureFor(AWalletAccount account) async {
    final address = account.primaryAddress.address.hexEip55;
    await appStore.sessionCache.loadSignature();
    final message = buildSignMessage(address);
    if (_cachedSignatureMatches(address, message)) {
      return;
    }

    final signature = await account.signMessage(message).timeout(_signMessageTimeout);
    if (signature.isEmpty || signature == '0x') {
      throw const SigningCancelledException();
    }
    await appStore.sessionCache.saveSignature(address, signature, message);
  }

  // Exceptions this method can throw on the BitBox path:
  //   * `BitboxNotConnectedException` — `BitboxCredentials.signPersonalMessage`
  //     aborts up front when the device is disconnected (BLE link dropped).
  //   * `SigningCancelledException` — the user cancels on the device, so the
  //     BitBox swift wrapper returns empty bytes / `'0x'`, normalised here.
  //   * `TimeoutException` — the user never confirms within `_signMessageTimeout`.
  Future<String> getSignature(String message) async {
    await appStore.sessionCache.loadSignature();
    if (_cachedSignatureMatches(walletAddress, message)) {
      return appStore.sessionCache.signature!;
    }

    // Cache miss — we actually need the private key. Decrypt the mnemonic on
    // demand if the currently loaded wallet is a view-only software wallet.
    // try/finally so a throw from sign / saveSignature can't leave the mnemonic
    // resident for the 60 s idle window — matches the pattern in
    // RealUnitSellPaymentInfoService.confirmPayment and
    // RealUnitRegistrationService.completeRegistration / registerWallet.
    final unlockHold = await walletService.ensureCurrentWalletUnlocked();
    try {
      final signature = await wallet.signMessage(message).timeout(_signMessageTimeout);
      if (signature.isEmpty || signature == '0x') {
        throw const SigningCancelledException();
      }
      await appStore.sessionCache.saveSignature(walletAddress, signature, message);
      return signature;
    } finally {
      await walletService.lockCurrentWallet(unlockHold);
    }
  }

  Future<Map<String, dynamic>> getAuthResponse([bool sendWalletName = true]) async {
    final signature = await getSignature(getSignMessage());

    final requestBody = jsonEncode(
      sendWalletName
          ? {
              'wallet': walletName,
              'address': walletAddress,
              'signature': signature,
            }
          : {
              'address': walletAddress,
              'signature': signature,
            },
    );

    final uri = buildUri(host, authPath);
    final response = await appStore.httpClient
        .post(uri, headers: {'Content-Type': 'application/json'}, body: requestBody)
        .timeout(_httpTimeout);

    if (response.statusCode == 201) {
      final responseBody = jsonDecode(response.body);
      return responseBody as Map<String, dynamic>;
    } else if (response.statusCode == 403) {
      final responseBody = jsonDecode(response.body) as Map<String, dynamic>;
      final message = responseBody['message'];
      throw Exception(message is String ? message : 'Service unavailable in your country');
    } else {
      throw Exception('Failed to sign up. Status: ${response.statusCode} ${response.body}');
    }
  }

  // The BitBox-credentials skip introduced in PR #304 is no longer needed:
  // bitbox_flutter v0.0.2 fixed the BLE force-unwrap and dedup hang, the
  // empty-signature guard in `getSignature` covers the cancel/disconnect
  // case gracefully, and the SDK no longer panics on NACK.
  //
  // The cached token always belongs to the current wallet: a wallet switch
  // clears the session cache (`WalletService.switchCurrentWallet`), and the
  // answer to a sign-in that started for one wallet is dropped when the
  // current wallet changed while it ran, so it is never stored or sent for
  // the other one.
  Future<String?> getAuthToken() async {
    for (var attempt = 0; attempt < _maxSignInAttempts; attempt++) {
      final cached = appStore.sessionCache.authToken;
      if (cached != null) return cached;
      await appStore.sessionCache.loadSignature();
      final address = walletAddress;
      final response = await getAuthResponse();
      if (walletAddress != address) continue;
      appStore.sessionCache.setAuthToken(response['accessToken'] as String);
      return appStore.sessionCache.authToken;
    }
    throw StateError('The wallet changed during every sign-in attempt');
  }

  static const _maxSignInAttempts = 3;

  void invalidateAuthToken() => appStore.sessionCache.clearAuthToken();

  Future<String?> refreshAuthToken() async {
    invalidateAuthToken();
    return getAuthToken();
  }

  Future<http.Response> authenticatedGet(
    Uri uri, {
    Map<String, String> headers = const {},
  }) {
    return _authenticated(
      (token) => appStore.httpClient.get(
        uri,
        headers: {
          ...headers,
          'Authorization': 'Bearer $token',
        },
      ),
    );
  }

  Future<http.Response> authenticatedPut(
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    Encoding? encoding,
  }) {
    return _authenticated(
      (token) => appStore.httpClient.put(
        uri,
        headers: {
          ...headers,
          'Authorization': 'Bearer $token',
        },
        body: body,
        encoding: encoding,
      ),
    );
  }

  /// With [forAddress] nothing is sent once another wallet than that one is
  /// open: a sign-in, also the one after a 401, goes on for the new wallet. It
  /// then throws [StateError].
  Future<http.Response> authenticatedPost(
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    Encoding? encoding,
    String? forAddress,
  }) {
    return _authenticated((token) {
      if (forAddress != null && forAddress != walletAddress) {
        throw StateError('The wallet changed before the request was sent');
      }
      return appStore.httpClient.post(
        uri,
        headers: {
          ...headers,
          'Authorization': 'Bearer $token',
        },
        body: body,
        encoding: encoding,
      );
    });
  }

  /// Runs [request] with a Bearer token and retries once on a 401 with a
  /// refreshed token. The caller is responsible for passing the token into
  /// the request headers (so each verb can keep its own `body`/`encoding`
  /// arguments without us re-serialising them here).
  Future<http.Response> _authenticated(
    Future<http.Response> Function(String? token) request,
  ) async {
    var authToken = await getAuthToken();
    var response = await request(authToken);

    if (response.statusCode == 401) {
      authToken = await refreshAuthToken();
      response = await request(authToken);
    }

    return response;
  }
}
