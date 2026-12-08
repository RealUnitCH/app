import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:convert/convert.dart';

import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/eip712_signer.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/signing_cancelled_exception.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_allowlist.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_config.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_uri.dart';

enum WalletConnectServiceErrorType {
  unsupportedProvider,
  invalidVerification,
  unsupportedMethod,
  sendTransactionUnsupported,
  signingFailed,
  sessionEnded,
}

final class WalletConnectServiceError {
  final WalletConnectServiceErrorType type;
  final String message;

  const WalletConnectServiceError(this.type, this.message);
}

sealed class WalletConnectUserPrompt {
  const WalletConnectUserPrompt();

  String? get originUrl;
}

final class WalletConnectProposalPrompt extends WalletConnectUserPrompt {
  final WalletConnectSessionProposal proposal;

  const WalletConnectProposalPrompt(this.proposal);

  @override
  String? get originUrl => proposal.originUrl;
}

final class WalletConnectRequestPrompt extends WalletConnectUserPrompt {
  final WalletConnectSessionRequest request;
  final String messagePreview;

  const WalletConnectRequestPrompt({
    required this.request,
    required this.messagePreview,
  });

  @override
  String? get originUrl => request.originUrl;
}

/// Signs [message] as an EIP-191 personal message and returns the 0x signature.
typedef WalletConnectMessageSigner = Future<String> Function(Uint8List message);
typedef WalletConnectTypedDataSigner = Future<String> Function(
  int chainId,
  String jsonData,
);

class WalletConnectService {
  static const sendTransactionUnsupportedMessage =
      'Sending transactions over WalletConnect is not supported.';
  static const invalidVerificationMessage =
      'WalletConnect could not verify this provider.';
  static const invalidUriMessage = 'This is not a valid WalletConnect URI.';
  static const signingFailedMessage = 'Debug wallets cannot sign.';
  static const sessionEndedMessage = 'The WalletConnect session ended.';

  final WalletConnectEngine _engine;
  final WalletService? _walletService;
  final AppStore? _appStore;
  final SettingsRepository? _settingsRepository;
  final String? _testAddress;
  final WalletConnectMessageSigner? _testMessageSigner;
  final WalletConnectTypedDataSigner? _testTypedDataSigner;
  final WalletType? _testWalletType;

  final _prompts = StreamController<WalletConnectUserPrompt>.broadcast();
  final _errors = StreamController<WalletConnectServiceError>.broadcast();

  Future<void>? _initialization;
  Future<void>? _resetting;
  bool _initialized = false;
  bool _sessionLive = false;
  bool _usedInMemory = false;

  /// Topics of the sessions approved since the last [reset]. A request of any
  /// other session (one WalletKit restored from its store, for example of a
  /// wallet that was deleted while offline) is rejected and disconnected.
  final _approvedTopics = <String>{};

  // Production ctor needs WalletService/AppStore; tests use forTesting.
  // coverage:ignore-start
  WalletConnectService({
    required WalletConnectEngine engine,
    required WalletService walletService,
    required AppStore appStore,
    required SettingsRepository settingsRepository,
  })  : _engine = engine,
        _walletService = walletService,
        _appStore = appStore,
        _settingsRepository = settingsRepository,
        _testAddress = null,
        _testMessageSigner = null,
        _testTypedDataSigner = null,
        _testWalletType = null {
    _listen();
  }
  // coverage:ignore-end

  WalletConnectService.forTesting({
    required WalletConnectEngine engine,
    required String address,
    required WalletConnectMessageSigner signMessage,
    WalletConnectTypedDataSigner? signTypedData,
    WalletType? walletType,
  })  : _engine = engine,
        _walletService = null,
        _appStore = null,
        _settingsRepository = null,
        _testAddress = address,
        _testMessageSigner = signMessage,
        _testTypedDataSigner = signTypedData,
        _testWalletType = walletType {
    _listen();
  }

  Stream<WalletConnectUserPrompt> get prompts => _prompts.stream;
  Stream<WalletConnectServiceError> get errors => _errors.stream;

  String get _address => _testAddress ?? _appStore!.primaryAddress;

  WalletType get _walletType {
    if (_appStore != null) return _appStore.wallet.walletType;
    return _testWalletType ?? WalletType.software;
  }

  void _listen() {
    _engine.events.listen((event) {
      unawaited(
        _handleIncoming(event).catchError((Object error, StackTrace stackTrace) {
          developer.log(
            'WalletConnect event handling failed',
            error: error,
            stackTrace: stackTrace,
          );
        }),
      );
    });
  }

  Future<void> ensureInitialized() async {
    // A reset that is still disconnecting must finish first: it drops the
    // WalletKit instance a pairing started now would otherwise land on.
    final resetting = _resetting;
    if (resetting != null) {
      try {
        await resetting;
      } catch (_) {
        // The reset reports its own failure to its caller.
      }
    }
    if (_initialized) return;
    if (_appStore != null && !_appStore.isWalletLoaded) return;
    await (_initialization ??= _initialize().whenComplete(() {
      _initialization = null;
    }));
  }

  /// True once WalletKit was started and may hold persisted sessions.
  bool get _used => _settingsRepository?.walletConnectUsed ?? _usedInMemory;

  set _used(bool used) {
    _usedInMemory = used;
    _settingsRepository?.walletConnectUsed = used;
  }

  /// Tears down active WalletConnect sessions/pairings so a new wallet can
  /// re-init after Delete Wallet / Forgot PIN. A device on which WalletKit
  /// never started has nothing to disconnect and does not open it.
  Future<void> reset() =>
      _resetting ??= _reset().whenComplete(() => _resetting = null);

  Future<void> _reset() async {
    final hadSession = _sessionLive || _approvedTopics.isNotEmpty;
    _sessionLive = false;
    _approvedTopics.clear();
    if (hadSession && _errors.hasListener) {
      // Another session page (for example one a second link opened below
      // the closing one) still shows this session: tell it the session ended.
      _errors.add(
        const WalletConnectServiceError(
          WalletConnectServiceErrorType.sessionEnded,
          sessionEndedMessage,
        ),
      );
    }
    // A WalletKit that is still starting must be there before it can be shut
    // down; otherwise it would come up after this reset, connected and
    // untracked. [_initialize] reports its own failure and never throws.
    final starting = _initialization;
    if (starting != null) await starting;
    _initialized = false;
    _initialization = null;
    if (!_used) return;
    // The marker stays set until WalletKit holds no session and no pairing
    // any more (a disconnect needs the relay), so a later reset tries again.
    if (await _engine.reset()) _used = false;
  }

  Future<void> _initialize() async {
    try {
      _used = true;
      await _engine.init(
        address: _address,
        chainIds: WalletConnectConfig.chainIds,
      );
      _initialized = true;
    } catch (error, stackTrace) {
      developer.log(
        'WalletConnect initialization failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> pair(String uri) async {
    final pairingUri = WalletConnectUri.extractPairingUri(uri);
    if (pairingUri == null) {
      throw const FormatException(invalidUriMessage);
    }
    await ensureInitialized();
    // A reset that began while WalletKit was starting is about to drop it.
    if (!_initialized || _resetting != null) {
      throw StateError('WalletConnect is not initialized.');
    }
    await _engine.pair(pairingUri);
    if (!_initialized) return;
    _sessionLive = true;
  }

  Future<void> _handleIncoming(WalletConnectIncoming incoming) async {
    if (!_initialized) return;
    switch (incoming) {
      case WalletConnectSessionProposal():
        if (!_isAccepted(incoming.originUrl, incoming.verifyStatus)) {
          _sessionLive = false;
          try {
            await _engine.rejectSession(incoming.proposalId);
          } finally {
            _emitPolicyError(incoming.originUrl, incoming.verifyStatus);
          }
          return;
        }
        if (!_prompts.hasListener) {
          // No session page is open: nobody can confirm this proposal.
          await _engine.rejectSession(incoming.proposalId);
          return;
        }
        _sessionLive = true;
        _prompts.add(WalletConnectProposalPrompt(incoming));
      case WalletConnectSessionRequest():
        if (!_isAccepted(incoming.originUrl, incoming.verifyStatus)) {
          _sessionLive = false;
          try {
            try {
              await _engine.rejectRequest(incoming.requestId);
            } finally {
              await _engine.disconnect(incoming.topic);
            }
          } finally {
            _emitPolicyError(incoming.originUrl, incoming.verifyStatus);
          }
          return;
        }
        if (!_approvedTopics.contains(incoming.topic)) {
          // Not a session the user approved since the last reset.
          try {
            await _engine.rejectRequest(incoming.requestId);
          } finally {
            await _engine.disconnect(incoming.topic);
          }
          return;
        }
        _sessionLive = true;
        await _handleRequest(incoming);
      case WalletConnectSessionConnected():
        // Only while the user's approval is live; a reset clears it.
        if (_sessionLive) _approvedTopics.add(incoming.topic);
      case WalletConnectSessionDeleted():
        // WalletKit also reports the sessions the app disconnects itself (a
        // restored or refused one). Only the end of an approved session ends
        // what the user sees.
        if (!_approvedTopics.remove(incoming.topic)) return;
        _sessionLive = false;
        _errors.add(
          const WalletConnectServiceError(
            WalletConnectServiceErrorType.sessionEnded,
            sessionEndedMessage,
          ),
        );
    }
  }

  bool _isAccepted(String? origin, WalletConnectVerifyStatus status) =>
      status == WalletConnectVerifyStatus.valid &&
      WalletConnectAllowlist.isAllowedOrigin(origin);

  void _emitPolicyError(String? origin, WalletConnectVerifyStatus status) {
    if (!WalletConnectAllowlist.isAllowedOrigin(origin)) {
      _errors.add(
        const WalletConnectServiceError(
          WalletConnectServiceErrorType.unsupportedProvider,
          WalletConnectAllowlist.unsupportedProviderMessage,
        ),
      );
      return;
    }
    _errors.add(
      const WalletConnectServiceError(
        WalletConnectServiceErrorType.invalidVerification,
        invalidVerificationMessage,
      ),
    );
  }

  Future<void> _handleRequest(WalletConnectSessionRequest request) async {
    switch (request.method) {
      case 'eth_accounts':
      case 'eth_requestAccounts':
        await _engine.approveRequest(request.requestId, jsonEncode([_address]));
      case 'eth_chainId':
        final chainId = WalletConnectConfig.chainIds.contains(request.chainId)
            ? request.chainId!
            : 1;
        await _engine.approveRequest(
          request.requestId,
          '0x${chainId.toRadixString(16)}',
        );
      case 'wallet_switchEthereumChain':
        final chainId = _requestedChainId(request.params);
        if (chainId != null && WalletConnectConfig.chainIds.contains(chainId)) {
          await _engine.approveRequest(request.requestId, 'null');
        } else {
          await _engine.rejectRequest(request.requestId);
        }
      case 'personal_sign':
        if (!_namesWalletAddress(request.params)) {
          await _rejectUnsignable(request);
          return;
        }
        await _promptForSignature(
          request,
          preview: () => _messagePreview(_messageBytes(request.params)),
        );
      case 'eth_signTypedData_v4':
        final jsonData = _namesWalletAddress(request.params) ? _signableTypedData(request) : null;
        if (jsonData == null) {
          // Nothing the user could confirm can be signed: answer at once.
          await _rejectUnsignable(request);
          return;
        }
        await _promptForSignature(request, preview: () => jsonData);
      case 'eth_signTransaction':
      case 'eth_sendTransaction':
        await _rejectUnsupportedTransaction(request.requestId);
      default:
        await _engine.rejectRequest(request.requestId);
        _errors.add(
          WalletConnectServiceError(
            WalletConnectServiceErrorType.unsupportedMethod,
            'WalletConnect method ${request.method} is not supported.',
          ),
        );
    }
  }

  /// Hands a signing request to the open session page. Without a page nobody
  /// can confirm it, so it is rejected instead of waiting until it expires.
  Future<void> _promptForSignature(
    WalletConnectSessionRequest request, {
    required String Function() preview,
  }) async {
    if (_walletType == WalletType.debug) {
      await _rejectDebugSigning(request.requestId);
      return;
    }
    if (!_prompts.hasListener) {
      await _engine.rejectRequest(request.requestId);
      return;
    }
    _prompts.add(
      WalletConnectRequestPrompt(request: request, messagePreview: preview()),
    );
  }

  Future<void> approvePrompt(WalletConnectUserPrompt prompt) async {
    if (!_sessionLive) {
      throw StateError(sessionEndedMessage);
    }
    switch (prompt) {
      case WalletConnectProposalPrompt():
        final topic = await _engine.approveSession(
          prompt.proposal.proposalId,
          address: _address,
        );
        if (!_sessionLive) {
          // A reset ran while the approval was on its way.
          await _engine.disconnect(topic);
          throw StateError(sessionEndedMessage);
        }
        _approvedTopics.add(topic);
      case WalletConnectRequestPrompt():
        final request = prompt.request;
        switch (request.method) {
          case 'personal_sign':
            String signature;
            try {
              signature = await _signMessage(_messageBytes(request.params));
            } on SigningCancelledException {
              await _engine.rejectRequest(request.requestId);
              rethrow;
            }
            await _respondSignature(request.requestId, signature);
          case 'eth_signTypedData_v4':
            final jsonData = _signableTypedData(request);
            final chainId = request.chainId;
            if (jsonData == null || chainId == null) {
              await _engine.rejectRequest(request.requestId);
              throw const FormatException('Invalid EIP-712 typed data.');
            }
            String signature;
            try {
              signature = await _signTypedData(chainId, jsonData);
            } on SigningCancelledException {
              await _engine.rejectRequest(request.requestId);
              rethrow;
            }
            await _respondSignature(request.requestId, signature);
          default:
            await _engine.rejectRequest(request.requestId);
        }
    }
  }

  Future<void> rejectPrompt(WalletConnectUserPrompt prompt) async {
    switch (prompt) {
      case WalletConnectProposalPrompt():
        await _engine.rejectSession(prompt.proposal.proposalId);
      case WalletConnectRequestPrompt():
        await _engine.rejectRequest(prompt.request.requestId);
    }
  }

  Future<String> _signMessage(Uint8List message) async {
    final testSigner = _testMessageSigner;
    if (testSigner != null) return testSigner(message);

    // Live wallet unlock/sign cannot run in flutter test without a real wallet.
    // coverage:ignore-start
    final unlockHold = await _walletService!.ensureCurrentWalletUnlocked();
    try {
      final signature = await _appStore!.wallet.currentAccount.primaryAddress
          .signPersonalMessage(message);
      return '0x${hex.encode(signature)}';
    } finally {
      await _walletService.lockCurrentWallet(unlockHold);
    }
    // coverage:ignore-end
  }

  Future<String> _signTypedData(int chainId, String jsonData) async {
    final testSigner = _testTypedDataSigner;
    if (testSigner != null) return testSigner(chainId, jsonData);

    // Live EIP-712 sign cannot run in flutter test without a real wallet.
    // coverage:ignore-start
    final unlockHold = await _walletService!.ensureCurrentWalletUnlocked();
    try {
      return await Eip712Signer.signTypedDataJson(
        credentials: _appStore!.wallet.currentAccount.primaryAddress,
        chainId: chainId,
        jsonData: jsonData,
      );
    } finally {
      await _walletService.lockCurrentWallet(unlockHold);
    }
    // coverage:ignore-end
  }

  Future<void> _rejectUnsupportedTransaction(int requestId) async {
    await _engine.rejectRequest(requestId);
    _errors.add(
      const WalletConnectServiceError(
        WalletConnectServiceErrorType.sendTransactionUnsupported,
        sendTransactionUnsupportedMessage,
      ),
    );
  }

  Future<void> _respondSignature(int requestId, String signature) async {
    if (signature.isEmpty || signature == '0x') {
      await _engine.rejectRequest(requestId);
      throw const SigningCancelledException();
    }
    await _respondIfSessionLive(requestId, signature);
  }

  Future<void> _respondIfSessionLive(int requestId, String signature) async {
    if (!_sessionLive) {
      await _engine.rejectRequest(requestId);
      throw StateError(sessionEndedMessage);
    }
    await _engine.approveRequest(requestId, signature);
  }

  Future<void> _rejectDebugSigning(int requestId) async {
    await _engine.rejectRequest(requestId);
    _errors.add(
      const WalletConnectServiceError(
        WalletConnectServiceErrorType.signingFailed,
        signingFailedMessage,
      ),
    );
  }

  int? _requestedChainId(dynamic params) {
    if (params is! List || params.isEmpty || params.first is! Map) return null;
    final value = (params.first as Map)['chainId'];
    if (value is! String) return null;
    final normalized = value.toLowerCase();
    if (normalized.startsWith('0x')) {
      return int.tryParse(normalized.substring(2), radix: 16);
    }
    return int.tryParse(normalized);
  }

  /// Whether the request names this wallet's address among its params. A
  /// request for another account is not signed with this wallet's key.
  bool _namesWalletAddress(dynamic params) {
    if (params is! List) return false;
    final address = _address.toLowerCase();
    return params.any((param) => param is String && param.toLowerCase() == address);
  }

  Future<void> _rejectUnsignable(WalletConnectSessionRequest request) async {
    await _engine.rejectRequest(request.requestId);
    _errors.add(
      WalletConnectServiceError(
        WalletConnectServiceErrorType.unsupportedMethod,
        'WalletConnect method ${request.method} is not supported for this request.',
      ),
    );
  }

  /// The exact bytes the dApp asks to sign: `personal_sign` carries the
  /// message and the address in either order; a 0x value is hex-encoded bytes,
  /// anything else is the text itself.
  Uint8List _messageBytes(dynamic params) {
    if (params is! List || params.isEmpty) return Uint8List(0);
    final address = _address.toLowerCase();
    String? value;
    for (final param in params) {
      if (param is String && param.toLowerCase() != address) {
        value = param;
        break;
      }
    }
    value ??= params.whereType<String>().firstOrNull ?? '';
    final hexDigits = value.startsWith('0x') ? value.substring(2) : null;
    if (hexDigits != null &&
        hexDigits.isNotEmpty &&
        hexDigits.length.isEven &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(hexDigits)) {
      return Uint8List.fromList(hex.decode(hexDigits));
    }
    return Uint8List.fromList(utf8.encode(value));
  }

  /// What the user sees before signing: the text when the bytes are valid
  /// UTF-8, otherwise the bytes as hex. Never a lossy decoding.
  String _messagePreview(Uint8List message) {
    try {
      return utf8.decode(message);
    } on FormatException {
      return '0x${hex.encode(message)}';
    }
  }

  /// The typed data of an `eth_signTypedData_v4` request when it can be
  /// signed: a JSON object on a configured chain whose `domain.chainId`, when
  /// present, is that same chain. Anything else is rejected before the user
  /// sees it.
  String? _signableTypedData(WalletConnectSessionRequest request) {
    final chainId = request.chainId;
    if (chainId == null || !WalletConnectConfig.chainIds.contains(chainId)) return null;
    final json = _typedDataJson(request.params);
    if (json == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final domain = decoded['domain'];
    if (domain is! Map || decoded['types'] is! Map || decoded['primaryType'] is! String) {
      return null;
    }
    if (domain.containsKey('chainId') && _parseChainId(domain['chainId']) != chainId) {
      return null;
    }
    return json;
  }

  int? _parseChainId(Object? value) {
    if (value is int) return value;
    if (value is! String) return null;
    final normalized = value.toLowerCase();
    if (normalized.startsWith('0x')) return int.tryParse(normalized.substring(2), radix: 16);
    return int.tryParse(normalized);
  }

  String? _typedDataJson(dynamic params) {
    if (params is! List) return null;
    for (final param in params) {
      if (param is Map) return jsonEncode(param);
      if (param is String && param.trimLeft().startsWith('{')) return param;
    }
    return null;
  }
}
