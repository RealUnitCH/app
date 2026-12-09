import 'dart:async';
import 'dart:convert';

import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/signing_cancelled_exception.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_allowlist.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_config.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';

class _FakeEngine implements WalletConnectEngine {
  final _events = StreamController<WalletConnectIncoming>.broadcast();
  final rejectedSessions = <String>[];
  final rejectedRequests = <int>[];
  final disconnectedTopics = <String>[];
  final approvedSessions = <String>[];
  final approvedRequests = <int, String>{};
  var pairCalls = 0;
  var resetCalls = 0;
  Completer<void>? resetHold;
  Object? rejectRequestError;
  Object? disconnectError;
  Object? rejectSessionError;
  Object? pairError;

  @override
  Stream<WalletConnectIncoming> get events => _events.stream;

  Object? initError;

  @override
  Future<void> init({required String address, required List<int> chainIds}) async {
    final hold = initHold;
    if (hold != null) await hold.future;
    final error = initError;
    if (error != null) throw error;
    log.add('init');
  }

  /// Keeps [init] pending until completed.
  Completer<void>? initHold;

  /// Order of finished init and started reset calls.
  final log = <String>[];

  @override
  Future<void> pair(String uri) async {
    pairCalls += 1;
    final error = pairError;
    if (error != null) throw error;
  }

  @override
  Future<String> approveSession(String proposalId, {required String address}) async {
    approvedSessions.add(proposalId);
    final hold = approveHold;
    if (hold != null) await hold.future;
    return sessionTopic;
  }

  /// Keeps [approveSession] pending until completed.
  Completer<void>? approveHold;

  /// Topic handed out for the next approved session.
  String sessionTopic = 'topic';

  /// What [reset] reports: whether every session and pairing is gone.
  bool resetClean = true;

  @override
  Future<void> rejectSession(String proposalId) async {
    rejectedSessions.add(proposalId);
    final error = rejectSessionError;
    if (error != null) throw error;
  }

  @override
  Future<void> approveRequest(int requestId, String result) async {
    approvedRequests[requestId] = result;
  }

  @override
  Future<void> rejectRequest(int requestId) async {
    rejectedRequests.add(requestId);
    final error = rejectRequestError;
    if (error != null) throw error;
  }

  @override
  Future<void> disconnect(String topic) async {
    disconnectedTopics.add(topic);
    final error = disconnectError;
    if (error != null) throw error;
  }

  @override
  Future<bool> reset() async {
    resetCalls += 1;
    log.add('reset');
    final hold = resetHold;
    if (hold != null) await hold.future;
    return resetClean;
  }

  void emit(WalletConnectIncoming incoming) => _events.add(incoming);
}

/// Approves one Aktionariat session on topic `topic`, so requests of that
/// topic belong to a session the user approved.
Future<void> _connect(WalletConnectService service, _FakeEngine engine) async {
  final seen = <WalletConnectUserPrompt>[];
  final listener = service.prompts.listen(seen.add);
  engine.emit(
    const WalletConnectSessionProposal(
      proposalId: 'connect',
      originUrl: 'https://tokeninfo.aktionariat.com',
      verifyStatus: WalletConnectVerifyStatus.valid,
      proposerName: 'Aktionariat',
      proposerUrl: 'https://tokeninfo.aktionariat.com',
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 10));
  await service.approvePrompt(seen.single);
  await listener.cancel();
  engine.approvedSessions.clear();
}

/// A signable EIP-712 payload without a domain chain.
const _typedData =
    '{"domain":{"name":"Test"},"types":{"EIP712Domain":[]},"primaryType":"EIP712Domain","message":{}}';

void main() {
  const address = '0x1111111111111111111111111111111111111111';
  const pairing =
      'wc:00e46b69-d0cc-4b3e-b6a2-cee442f97188@2?relay-protocol=irn&symKey=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  late _FakeEngine engine;
  late WalletConnectService service;
  late List<WalletConnectServiceError> errors;
  late List<WalletConnectUserPrompt> prompts;

  setUp(() async {
    engine = _FakeEngine();
    service = WalletConnectService.forTesting(
      engine: engine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
    );
    errors = [];
    prompts = [];
    service.errors.listen(errors.add);
    service.prompts.listen(prompts.add);
    await service.ensureInitialized();
    await _connect(service, engine);
    prompts.clear();
    errors.clear();
  });

  test('rejects etherscan proposals', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '9',
        originUrl: 'https://etherscan.io',
        verifyStatus: WalletConnectVerifyStatus.unknown,
        proposerName: 'Etherscan',
        proposerUrl: 'https://etherscan.io',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, ['9']);
    expect(errors, isNotEmpty);
    expect(errors.first.type, WalletConnectServiceErrorType.unsupportedProvider);
    expect(errors.first.message, WalletConnectAllowlist.unsupportedProviderMessage);
    expect(prompts, isEmpty);
  });

  test('rejects spoofed allowlisted URL with invalid verification', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '8',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.invalid,
        proposerName: 'Fake',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, ['8']);
    expect(errors.first.type, WalletConnectServiceErrorType.invalidVerification);
    expect(prompts, isEmpty);
  });

  test('rejects allowlisted URL when Verify is unknown', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '7',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.unknown,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, ['7']);
    expect(errors.first.type, WalletConnectServiceErrorType.invalidVerification);
    expect(prompts, isEmpty);
  });

  test('disconnects a policy-fail request even if reject throws', () async {
    engine.rejectRequestError = StateError('relay down');
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 22,
        topic: 'topic-etherscan',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://etherscan.io',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedRequests, [22]);
    expect(engine.disconnectedTopics, ['topic-etherscan']);
    expect(prompts, isEmpty);
  });

  test('emits policy error even if rejectSession throws', () async {
    engine.rejectSessionError = StateError('relay down');
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '60',
        originUrl: 'https://etherscan.io',
        verifyStatus: WalletConnectVerifyStatus.unknown,
        proposerName: 'Etherscan',
        proposerUrl: 'https://etherscan.io',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, contains('60'));
    expect(errors.first.type, WalletConnectServiceErrorType.unsupportedProvider);
    expect(prompts, isEmpty);
  });

  test('emits policy error even if disconnect throws', () async {
    engine.disconnectError = StateError('relay down');
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 23,
        topic: 'topic-etherscan',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://etherscan.io',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedRequests, contains(23));
    expect(engine.disconnectedTopics, contains('topic-etherscan'));
    expect(errors.first.type, WalletConnectServiceErrorType.unsupportedProvider);
    expect(prompts, isEmpty);
  });

  test('rejects policy-fail session requests and disconnects the topic', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 21,
        topic: 'topic-etherscan',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://etherscan.io',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedRequests, [21]);
    expect(engine.disconnectedTopics, ['topic-etherscan']);
    expect(errors.first.type, WalletConnectServiceErrorType.unsupportedProvider);
    expect(prompts, isEmpty);
  });

  test('prompts for Verify-valid Aktionariat proposals', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '1',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, isEmpty);
    expect(prompts, hasLength(1));
  });

  test('personal_sign happy path', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 3,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, hasLength(1));
    await service.approvePrompt(prompts.first);
    expect(engine.approvedRequests[3], 'sig:hello');
  });

  test('session delete blocks a later approve from signing', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 11,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, hasLength(1));
    engine.emit(const WalletConnectSessionDeleted(topic: 'topic'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(errors.last.type, WalletConnectServiceErrorType.sessionEnded);
    expect(
      () => service.approvePrompt(prompts.first),
      throwsA(isA<StateError>()),
    );
    expect(engine.approvedRequests.containsKey(11), isFalse);
  });

  test('session delete during signing rejects instead of approving', () async {
    final started = Completer<void>();
    final delayed = Completer<String>();
    final signingService = WalletConnectService.forTesting(
      engine: engine,
      address: address,
      signMessage: (message) async {
        started.complete();
        return delayed.future;
      },
    );
    final signingErrors = <WalletConnectServiceError>[];
    final signingPrompts = <WalletConnectUserPrompt>[];
    signingService.errors.listen(signingErrors.add);
    signingService.prompts.listen(signingPrompts.add);
    await signingService.ensureInitialized();
    await _connect(signingService, engine);
    signingPrompts.clear();

    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 12,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final pending = signingService.approvePrompt(signingPrompts.first);
    await started.future;
    engine.emit(const WalletConnectSessionDeleted(topic: 'topic'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    delayed.complete('sig:hello');
    await expectLater(pending, throwsA(isA<StateError>()));
    expect(engine.approvedRequests.containsKey(12), isFalse);
    expect(engine.rejectedRequests, contains(12));
  });

  test('reset during signing rejects instead of approving', () async {
    final engine = _FakeEngine();
    final completer = Completer<String>();
    final service = WalletConnectService.forTesting(
      engine: engine,
      address: address,
      signMessage: (_) => completer.future,
    );
    final prompts = <WalletConnectUserPrompt>[];
    service.prompts.listen(prompts.add);
    await service.ensureInitialized();
    await _connect(service, engine);
    prompts.clear();

    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 41,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final pending = service.approvePrompt(prompts.first);
    await service.reset();
    completer.complete('sig:hello');
    await expectLater(pending, throwsA(isA<StateError>()));
    expect(engine.approvedRequests, isEmpty);
    expect(engine.rejectedRequests, contains(41));
    expect(engine.resetCalls, 1);
  });

  test('eth_sendTransaction is rejected without prompting', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 4,
        topic: 'topic',
        method: 'eth_sendTransaction',
        params: [
          {'to': '0x2222222222222222222222222222222222222222'},
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, isEmpty);
    expect(engine.rejectedRequests, [4]);
    expect(errors.first.type, WalletConnectServiceErrorType.sendTransactionUnsupported);
  });

  test('rejects scam verification even for an allowlisted origin', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '6',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.scam,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, ['6']);
    expect(errors.first.type, WalletConnectServiceErrorType.invalidVerification);
    expect(prompts, isEmpty);
  });

  test('eth_signTransaction is rejected without prompting', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 5,
        topic: 'topic',
        method: 'eth_signTransaction',
        params: [
          {'to': '0x2222222222222222222222222222222222222222'},
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, isEmpty);
    expect(engine.rejectedRequests, [5]);
    expect(errors.first.type, WalletConnectServiceErrorType.sendTransactionUnsupported);
  });

  test('rejects a Verify-valid proposal whose attested origin is null', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '10',
        originUrl: null,
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, ['10']);
    expect(errors.first.type, WalletConnectServiceErrorType.unsupportedProvider);
    expect(prompts, isEmpty);
  });

  test('pair requires a v2 WalletConnect URI', () async {
    await service.ensureInitialized();
    await _connect(service, engine);
    await service.pair(pairing);
    expect(engine.pairCalls, 1);
    expect(
      () => service.pair('https://etherscan.io'),
      throwsA(isA<FormatException>()),
    );
  });

  test('failed pair does not mark the session live', () async {
    service = WalletConnectService.forTesting(
      engine: engine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
    );
    engine.pairError = StateError('relay down');
    await expectLater(service.pair(pairing), throwsA(isA<StateError>()));
    await expectLater(
      service.approvePrompt(
        const WalletConnectProposalPrompt(
          WalletConnectSessionProposal(
            proposalId: '1',
            originUrl: 'https://tokeninfo.aktionariat.com',
            verifyStatus: WalletConnectVerifyStatus.valid,
            proposerName: 'Aktionariat',
            proposerUrl: 'https://tokeninfo.aktionariat.com',
          ),
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(engine.approvedSessions, isEmpty);
    expect(engine.pairCalls, 1);
  });

  test('reset calls engine.reset and allows pair again', () async {
    await service.ensureInitialized();
    await _connect(service, engine);
    await service.pair(pairing);
    expect(engine.pairCalls, 1);

    await service.reset();
    expect(engine.resetCalls, 1);

    await service.pair(pairing);
    expect(engine.pairCalls, 2);
  });

  test('reset does not open the engine when WalletConnect was never started', () async {
    final freshEngine = _FakeEngine();
    final fresh = WalletConnectService.forTesting(
      engine: freshEngine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
    );

    await fresh.reset();

    expect(freshEngine.resetCalls, 0);
  });

  test('reset opens the engine once after a start and not again afterwards', () async {
    await service.pair(pairing);

    await service.reset();
    await service.reset();

    expect(engine.resetCalls, 1);
  });

  test('incoming during reset does not re-arm the session', () async {
    // Incoming during reset is dropped because _handleIncoming returns when
    // !_initialized.
    engine.resetHold = Completer<void>();
    await service.pair(pairing);
    final resetting = service.reset();
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '70',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    engine.resetHold!.complete();
    await resetting;
    expect(prompts, isEmpty);
    expect(engine.approvedSessions, isEmpty);
  });

  test('debug wallet rejects personal_sign without prompting', () async {
    final debugEngine = _FakeEngine();
    final debugService = WalletConnectService.forTesting(
      engine: debugEngine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
      walletType: WalletType.debug,
    );
    final debugErrors = <WalletConnectServiceError>[];
    final debugPrompts = <WalletConnectUserPrompt>[];
    debugService.errors.listen(debugErrors.add);
    debugService.prompts.listen(debugPrompts.add);
    await debugService.ensureInitialized();
    await _connect(debugService, debugEngine);
    debugPrompts.clear();

    debugEngine.emit(
      const WalletConnectSessionRequest(
        requestId: 11,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(debugPrompts, isEmpty);
    expect(debugEngine.rejectedRequests, [11]);
    expect(debugErrors, isNotEmpty);
    expect(debugErrors.first.type, WalletConnectServiceErrorType.signingFailed);
  });

  test('eth_accounts is approved without a prompt', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 30,
        topic: 'topic',
        method: 'eth_accounts',
        params: [],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, isEmpty);
    expect(engine.approvedRequests[30], jsonEncode([address]));
  });

  test('eth_chainId is approved without a prompt', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 31,
        topic: 'topic',
        method: 'eth_chainId',
        params: [],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.approvedRequests[31], '0x1');
  });

  test('wallet_switchEthereumChain accepts a configured chain', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 32,
        topic: 'topic',
        method: 'wallet_switchEthereumChain',
        params: [
          {'chainId': '0x1'},
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.approvedRequests[32], 'null');
  });

  test('wallet_switchEthereumChain rejects an unknown chain', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 33,
        topic: 'topic',
        method: 'wallet_switchEthereumChain',
        params: [
          {'chainId': '0x38'},
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedRequests, contains(33));
  });

  test('unknown methods are rejected with unsupportedMethod', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 34,
        topic: 'topic',
        method: 'wallet_watchAsset',
        params: [],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedRequests, contains(34));
    expect(errors.first.type, WalletConnectServiceErrorType.unsupportedMethod);
  });

  test('eth_signTypedData_v4 prompts and signs', () async {
    final typedEngine = _FakeEngine();
    final typedService = WalletConnectService.forTesting(
      engine: typedEngine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
      signTypedData: (chainId, json) async => 'typed:$chainId:$json',
    );
    final typedPrompts = <WalletConnectUserPrompt>[];
    typedService.prompts.listen(typedPrompts.add);
    await typedService.ensureInitialized();
    await _connect(typedService, typedEngine);
    typedPrompts.clear();

    typedEngine.emit(
      const WalletConnectSessionRequest(
        requestId: 35,
        topic: 'topic',
        method: 'eth_signTypedData_v4',
        params: [
          address,
          _typedData,
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(typedPrompts, hasLength(1));
    await typedService.approvePrompt(typedPrompts.first);
    expect(typedEngine.approvedRequests[35], startsWith('typed:1:'));
  });

  test('eth_signTypedData_v4 without a configured chain is rejected without a prompt', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 37,
        topic: 'topic',
        method: 'eth_signTypedData_v4',
        params: [address, _typedData],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(prompts, isEmpty);
    expect(engine.rejectedRequests, [37]);
    expect(errors.single.type, WalletConnectServiceErrorType.unsupportedMethod);
  });

  test('approvePrompt refuses a typed-data prompt without a configured chain', () async {
    // The service raises no such prompt; a caller that builds one itself
    // gets the request rejected and nothing signed.
    const prompt = WalletConnectRequestPrompt(
      request: WalletConnectSessionRequest(
        requestId: 38,
        topic: 'topic',
        method: 'eth_signTypedData_v4',
        params: [address, _typedData],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
      messagePreview: '',
    );

    await expectLater(service.approvePrompt(prompt), throwsA(isA<FormatException>()));
    expect(engine.rejectedRequests, [38]);
    expect(engine.approvedRequests, isEmpty);
  });

  test('approvePrompt then rejectPrompt on a proposal', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '40',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await service.approvePrompt(prompts.first);
    expect(engine.approvedSessions, ['40']);

    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '41',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://tokeninfo.aktionariat.com',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await service.rejectPrompt(prompts.last);
    expect(engine.rejectedSessions, contains('41'));
  });

  test('personal_sign hex payload is decoded for the preview', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 36,
        topic: 'topic',
        method: 'personal_sign',
        params: ['0x68656c6c6f', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, hasLength(1));
    expect(
      (prompts.first as WalletConnectRequestPrompt).messagePreview,
      'hello',
    );
  });

  test('request prompt exposes the attested origin', () {
    const prompt = WalletConnectRequestPrompt(
      request: WalletConnectSessionRequest(
        requestId: 1,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', '0xabc'],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
      messagePreview: 'hello',
    );
    expect(prompt.originUrl, 'https://app.frankencoin.com');
  });

  test('proposal prompt exposes the attested origin', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '50',
        originUrl: 'https://tokeninfo.aktionariat.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'Aktionariat',
        proposerUrl: 'https://evil.example',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts.first.originUrl, 'https://tokeninfo.aktionariat.com');
  });

  test('init failure is swallowed so a later pair can retry', () async {
    final failingEngine = _FakeEngine();
    failingEngine.initError = StateError('kit down');
    final failingService = WalletConnectService.forTesting(
      engine: failingEngine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
    );
    await failingService.ensureInitialized();
    failingEngine.initError = null;
    await failingService.pair(pairing);
    expect(failingEngine.pairCalls, 1);
  });

  test('debug wallet rejects typed data without prompting', () async {
    final debugEngine = _FakeEngine();
    final debugService = WalletConnectService.forTesting(
      engine: debugEngine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
      signTypedData: (chainId, json) async => 'typed',
      walletType: WalletType.debug,
    );
    final debugPrompts = <WalletConnectUserPrompt>[];
    debugService.prompts.listen(debugPrompts.add);
    await debugService.ensureInitialized();
    await _connect(debugService, debugEngine);
    debugPrompts.clear();
    debugEngine.emit(
      const WalletConnectSessionRequest(
        requestId: 51,
        topic: 'topic',
        method: 'eth_signTypedData_v4',
        params: [
          address,
          _typedData,
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(debugPrompts, isEmpty);
    expect(debugEngine.rejectedRequests, [51]);
  });

  test('typed data that cannot be signed is rejected without a prompt', () async {
    final unsignable = <String, Object>{
      'no JSON payload': [address],
      'a v1 array payload': [
        [
          {'type': 'string', 'name': 'm', 'value': 'hi'},
        ],
        address,
      ],
      'malformed JSON': [address, '{"domain":'],
      'no types': [address, '{"domain":{"chainId":1},"primaryType":"M","message":{}}'],
      'no primaryType': [address, '{"domain":{"chainId":1},"types":{},"message":{}}'],
      'no domain': [address, '{"types":{},"primaryType":"M","message":{}}'],
      'a domain of another chain': [
        address,
        '{"domain":{"chainId":137},"types":{},"primaryType":"M","message":{}}',
      ],
      'a domain chain as hex of another chain': [
        address,
        '{"domain":{"chainId":"0x89"},"types":{},"primaryType":"M","message":{}}',
      ],
      'an unreadable domain chain': [
        address,
        '{"domain":{"chainId":true},"types":{},"primaryType":"M","message":{}}',
      ],
    };
    var id = 600;
    for (final entry in unsignable.entries) {
      id += 1;
      engine.emit(
        WalletConnectSessionRequest(
          requestId: id,
          topic: 'topic',
          method: 'eth_signTypedData_v4',
          params: entry.value,
          originUrl: 'https://app.frankencoin.com',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(prompts, isEmpty, reason: entry.key);
      expect(engine.rejectedRequests.last, id, reason: entry.key);
    }
  });

  test('typed data whose domain names the request chain is offered for signing', () async {
    for (final (id, chain) in [(701, '1'), (702, '"0x1"'), (703, '"1"')]) {
      engine.emit(
        WalletConnectSessionRequest(
          requestId: id,
          topic: 'topic',
          method: 'eth_signTypedData_v4',
          params: [
            address,
            '{"domain":{"chainId":$chain},"types":{},"primaryType":"M","message":{}}',
          ],
          originUrl: 'https://app.frankencoin.com',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 1,
        ),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(prompts, hasLength(3));
    expect(engine.rejectedRequests, isEmpty);
  });

  test('the old eth_signTypedData method is not offered and is rejected', () async {
    expect(WalletConnectConfig.methods, isNot(contains('eth_signTypedData')));

    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 704,
        topic: 'topic',
        method: 'eth_signTypedData',
        params: [address, _typedData],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(prompts, isEmpty);
    expect(engine.rejectedRequests, [704]);
  });

  test('rejectPrompt rejects a sign request', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 53,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await service.rejectPrompt(prompts.first);
    expect(engine.rejectedRequests, contains(53));
  });

  test('wallet_switchEthereumChain accepts a decimal chain id', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 54,
        topic: 'topic',
        method: 'wallet_switchEthereumChain',
        params: [
          {'chainId': '1'},
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.approvedRequests[54], 'null');
  });

  test('personal_sign preview falls back when params are only the address', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 55,
        topic: 'topic',
        method: 'personal_sign',
        params: [address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts, hasLength(1));
    expect((prompts.first as WalletConnectRequestPrompt).messagePreview, isNotEmpty);
  });

  test('approvePrompt rejects an unknown request method', () async {
    const prompt = WalletConnectRequestPrompt(
      request: WalletConnectSessionRequest(
        requestId: 56,
        topic: 'topic',
        method: 'wallet_watchAsset',
        params: [],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
      messagePreview: '',
    );
    await service.pair(pairing);
    await service.approvePrompt(prompt);
    expect(engine.rejectedRequests, contains(56));
  });

  test('empty 0x personal_sign is rejected not approved', () async {
    final emptyEngine = _FakeEngine();
    final emptyService = WalletConnectService.forTesting(
      engine: emptyEngine,
      address: address,
      signMessage: (_) async => '0x',
    );
    final emptyPrompts = <WalletConnectUserPrompt>[];
    emptyService.prompts.listen(emptyPrompts.add);
    await emptyService.ensureInitialized();
    await _connect(emptyService, emptyEngine);
    emptyPrompts.clear();

    emptyEngine.emit(
      const WalletConnectSessionRequest(
        requestId: 31,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await expectLater(
      emptyService.approvePrompt(emptyPrompts.first),
      throwsA(isA<SigningCancelledException>()),
    );
    expect(emptyEngine.approvedRequests, isEmpty);
    expect(emptyEngine.rejectedRequests, contains(31));
  });

  test('empty 0x typed data is rejected not approved', () async {
    final typedEngine = _FakeEngine();
    final typedService = WalletConnectService.forTesting(
      engine: typedEngine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
      signTypedData: (_, _) async => '0x',
    );
    final typedPrompts = <WalletConnectUserPrompt>[];
    typedService.prompts.listen(typedPrompts.add);
    await typedService.ensureInitialized();
    await _connect(typedService, typedEngine);
    typedPrompts.clear();

    typedEngine.emit(
      const WalletConnectSessionRequest(
        requestId: 38,
        topic: 'topic',
        method: 'eth_signTypedData_v4',
        params: [
          address,
          _typedData,
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await expectLater(
      typedService.approvePrompt(typedPrompts.first),
      throwsA(isA<SigningCancelledException>()),
    );
    expect(typedEngine.approvedRequests, isEmpty);
    expect(typedEngine.rejectedRequests, contains(38));
  });

  test('device-cancel during typed data rejects the request', () async {
    final typedEngine = _FakeEngine();
    final typedService = WalletConnectService.forTesting(
      engine: typedEngine,
      address: address,
      signMessage: (message) async => 'sig:${utf8.decode(message)}',
      signTypedData: (_, _) async => throw const SigningCancelledException(),
    );
    final typedPrompts = <WalletConnectUserPrompt>[];
    typedService.prompts.listen(typedPrompts.add);
    await typedService.ensureInitialized();
    await _connect(typedService, typedEngine);
    typedPrompts.clear();

    typedEngine.emit(
      const WalletConnectSessionRequest(
        requestId: 39,
        topic: 'topic',
        method: 'eth_signTypedData_v4',
        params: [
          address,
          _typedData,
        ],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await expectLater(
      typedService.approvePrompt(typedPrompts.first),
      throwsA(isA<SigningCancelledException>()),
    );
    expect(typedEngine.rejectedRequests, contains(39));
  });

  WalletConnectSessionRequest personalSign(
    Object message, {
    String topic = 'topic',
    int id = 500,
  }) => WalletConnectSessionRequest(
    requestId: id,
    topic: topic,
    method: 'personal_sign',
    params: [message, address],
    originUrl: 'https://app.frankencoin.com',
    verifyStatus: WalletConnectVerifyStatus.valid,
    chainId: 1,
  );

  const proposal = WalletConnectSessionProposal(
    proposalId: '900',
    originUrl: 'https://tokeninfo.aktionariat.com',
    verifyStatus: WalletConnectVerifyStatus.valid,
    proposerName: 'Aktionariat',
    proposerUrl: 'https://tokeninfo.aktionariat.com',
  );

  group('approved sessions only', () {
    test('a request of a session that was not approved is rejected and disconnected', () async {
      engine.emit(personalSign('hello', topic: 'restored-topic'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(prompts, isEmpty);
      expect(engine.rejectedRequests, [500]);
      expect(engine.disconnectedTopics, ['restored-topic']);
    });

    test('a foreign request is disconnected even if the reject throws', () async {
      engine.rejectRequestError = StateError('relay down');
      engine.emit(personalSign('hello', topic: 'restored-topic'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(prompts, isEmpty);
      expect(engine.disconnectedTopics, ['restored-topic']);
    });

    test('after a reset the earlier session can no longer prompt', () async {
      await service.reset();
      await service.ensureInitialized();

      engine.emit(personalSign('hello'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(prompts, isEmpty);
      expect(engine.rejectedRequests, [500]);
      expect(engine.disconnectedTopics, ['topic']);
    });

    test('a session the dApp deleted can no longer prompt', () async {
      engine.emit(const WalletConnectSessionDeleted(topic: 'topic'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      engine.emit(personalSign('hello'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(prompts, isEmpty);
      expect(engine.disconnectedTopics, ['topic']);
    });

    test('a reset during the approval disconnects the new session', () async {
      engine.emit(proposal);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      engine
        ..approveHold = Completer<void>()
        ..sessionTopic = 'late-topic';

      final approving = service.approvePrompt(prompts.single);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await service.reset();
      engine.approveHold!.complete();

      await expectLater(approving, throwsA(isA<StateError>()));
      expect(engine.disconnectedTopics, ['late-topic']);

      await service.ensureInitialized();
      engine.emit(personalSign('hello', topic: 'late-topic'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(prompts, hasLength(1));
    });
  });

  group('without an open session page', () {
    late _FakeEngine quietEngine;
    late WalletConnectService quiet;

    setUp(() async {
      quietEngine = _FakeEngine();
      quiet = WalletConnectService.forTesting(
        engine: quietEngine,
        address: address,
        signMessage: (message) async => 'sig',
      );
      await quiet.ensureInitialized();
      await _connect(quiet, quietEngine);
    });

    test('a proposal is rejected instead of waiting unseen', () async {
      quietEngine.emit(proposal);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(quietEngine.rejectedSessions, ['900']);
      expect(quietEngine.approvedSessions, isEmpty);
    });

    test('a personal_sign request is rejected instead of waiting unseen', () async {
      quietEngine.emit(personalSign('hello'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(quietEngine.rejectedRequests, [500]);
      expect(quietEngine.approvedRequests, isEmpty);
    });

    test('a typed data request is rejected instead of waiting unseen', () async {
      quietEngine.emit(
        const WalletConnectSessionRequest(
          requestId: 501,
          topic: 'topic',
          method: 'eth_signTypedData_v4',
          params: [address, _typedData],
          originUrl: 'https://app.frankencoin.com',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(quietEngine.rejectedRequests, [501]);
    });
  });

  group('signed bytes', () {
    late List<List<int>> signed;
    late _FakeEngine bytesEngine;
    late WalletConnectService bytesService;
    late List<WalletConnectUserPrompt> bytesPrompts;

    setUp(() async {
      signed = [];
      bytesEngine = _FakeEngine();
      bytesService = WalletConnectService.forTesting(
        engine: bytesEngine,
        address: address,
        signMessage: (message) async {
          signed.add(message);
          return '0xsig';
        },
      );
      bytesPrompts = [];
      bytesService.prompts.listen(bytesPrompts.add);
      await bytesService.ensureInitialized();
      await _connect(bytesService, bytesEngine);
      bytesPrompts.clear();
    });

    Future<WalletConnectRequestPrompt> request(Object message) async {
      bytesEngine.emit(personalSign(message));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return bytesPrompts.single as WalletConnectRequestPrompt;
    }

    test('a hex payload that is not UTF-8 is shown as hex and signed byte for byte', () async {
      const hash = '0xff00fe80a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c';
      final prompt = await request(hash);

      expect(prompt.messagePreview, hash);

      await bytesService.approvePrompt(prompt);

      expect(signed.single, hex.decode(hash.substring(2)));
      expect(bytesEngine.approvedRequests[500], '0xsig');
    });

    test('a hex payload of UTF-8 text is shown as text and signed byte for byte', () async {
      final prompt = await request('0x${hex.encode(utf8.encode('Grüezi'))}');

      expect(prompt.messagePreview, 'Grüezi');

      await bytesService.approvePrompt(prompt);

      expect(signed.single, utf8.encode('Grüezi'));
    });

    test('a plain text payload is signed as its UTF-8 bytes', () async {
      final prompt = await request('Sign in to Aktionariat');

      expect(prompt.messagePreview, 'Sign in to Aktionariat');

      await bytesService.approvePrompt(prompt);

      expect(signed.single, utf8.encode('Sign in to Aktionariat'));
    });

    test('a 0x value that is not hex is signed as the text it is', () async {
      final prompt = await request('0xnot-hex');

      await bytesService.approvePrompt(prompt);

      expect(prompt.messagePreview, '0xnot-hex');
      expect(signed.single, utf8.encode('0xnot-hex'));
    });

    test('a request without this wallet\'s address is rejected before a prompt', () async {
      for (final (id, params) in [
        (502, <Object>[]),
        (503, <Object>['hello', '0x2222222222222222222222222222222222222222']),
        (504, <Object>['hello']),
      ]) {
        bytesEngine.emit(
          WalletConnectSessionRequest(
            requestId: id,
            topic: 'topic',
            method: 'personal_sign',
            params: params,
            originUrl: 'https://app.frankencoin.com',
            verifyStatus: WalletConnectVerifyStatus.valid,
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(bytesPrompts, isEmpty);
      expect(bytesEngine.rejectedRequests, [502, 503, 504]);
      expect(signed, isEmpty);
    });

    test('the address is matched without regard to case', () async {
      final prompt = await request('hello');
      expect(prompt.messagePreview, 'hello');
      bytesEngine.emit(
        WalletConnectSessionRequest(
          requestId: 505,
          topic: 'topic',
          method: 'personal_sign',
          params: ['hi', address.toUpperCase().replaceFirst('0X', '0x')],
          originUrl: 'https://app.frankencoin.com',
          verifyStatus: WalletConnectVerifyStatus.valid,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bytesPrompts, hasLength(2));
    });
  });

  test('eth_sign is not offered and is rejected as unsupported', () async {
    expect(WalletConnectConfig.methods, isNot(contains('eth_sign')));

    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 503,
        topic: 'topic',
        method: 'eth_sign',
        params: [address, '0xff00'],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(prompts, isEmpty);
    expect(engine.rejectedRequests, [503]);
    expect(errors.single.type, WalletConnectServiceErrorType.unsupportedMethod);
  });

  test('a pairing that starts during an unfinished reset waits for it', () async {
    await service.pair(pairing);
    engine.resetHold = Completer<void>();

    final resetting = service.reset();
    final pairingAgain = service.pair(pairing);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.pairCalls, 1, reason: 'must not pair on the instance the reset drops');

    engine.resetHold!.complete();
    await resetting;
    await pairingAgain;

    expect(engine.resetCalls, 1);
    expect(engine.pairCalls, 2);
  });

  test('a reset during the start waits for it and then shuts the started engine down', () async {
    final slowEngine = _FakeEngine()..initHold = Completer<void>();
    final slow = WalletConnectService.forTesting(
      engine: slowEngine,
      address: address,
      signMessage: (message) async => 'sig',
    );

    final pairing1 = slow.pair(pairing);
    final pairFailed = expectLater(pairing1, throwsA(isA<StateError>()));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final resetting = slow.reset();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(slowEngine.log, isEmpty, reason: 'the reset must wait for the start');

    slowEngine.initHold!.complete();
    await resetting;
    await pairFailed;

    expect(slowEngine.log, ['init', 'reset']);
    expect(slowEngine.pairCalls, 0);

    // The service is back at its start: a new pairing starts and a later
    // reset disconnects again.
    slowEngine.initHold = null;
    await slow.pair(pairing);
    await slow.reset();
    expect(slowEngine.log, ['init', 'reset', 'init', 'reset']);
  });

  test('two resets at the same time run the engine reset once', () async {
    await service.pair(pairing);
    engine.resetHold = Completer<void>();

    final first = service.reset();
    final second = service.reset();
    engine.resetHold!.complete();
    await Future.wait([first, second]);

    expect(engine.resetCalls, 1);
  });

  test('the end of a session the app refused does not end the approved one', () async {
    engine.emit(personalSign('hello', topic: 'restored-topic'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    engine.emit(const WalletConnectSessionDeleted(topic: 'restored-topic'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(errors, isEmpty);

    engine.emit(personalSign('still here', id: 501));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await service.approvePrompt(prompts.single);

    expect(engine.approvedRequests[501], 'sig:still here');
  });

  test('the end of the approved session is reported once', () async {
    engine.emit(const WalletConnectSessionDeleted(topic: 'topic'));
    engine.emit(const WalletConnectSessionDeleted(topic: 'topic'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(errors.map((e) => e.type), [WalletConnectServiceErrorType.sessionEnded]);
  });

  test('a request of the new session that arrives before the approval returns is shown', () async {
    engine.emit(proposal);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    engine
      ..approveHold = Completer<void>()
      ..sessionTopic = 'early-topic';

    final approving = service.approvePrompt(prompts.single);
    prompts.clear();
    // WalletKit reports the session while approveSession still waits for the
    // dApp, and the dApp's first request can come right after.
    engine.emit(const WalletConnectSessionConnected(topic: 'early-topic'));
    engine.emit(personalSign('login', topic: 'early-topic', id: 801));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(prompts, hasLength(1));
    expect(engine.disconnectedTopics, isEmpty);
    engine.approveHold!.complete();
    await approving;
  });

  test('a session report without a live approval is ignored', () async {
    await service.reset();
    await service.ensureInitialized();

    engine.emit(const WalletConnectSessionConnected(topic: 'stray'));
    engine.emit(personalSign('hello', topic: 'stray', id: 802));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(prompts, isEmpty);
    expect(engine.disconnectedTopics, ['stray']);
  });

  test('typed data for another account is rejected before a prompt', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 811,
        topic: 'topic',
        method: 'eth_signTypedData_v4',
        params: ['0x2222222222222222222222222222222222222222', _typedData],
        originUrl: 'https://app.frankencoin.com',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(prompts, isEmpty);
    expect(engine.rejectedRequests, [811]);
  });

  test('a personal_sign the signer cancels is rejected, not left open', () async {
    final cancelEngine = _FakeEngine();
    final cancelService = WalletConnectService.forTesting(
      engine: cancelEngine,
      address: address,
      signMessage: (_) async => throw const SigningCancelledException(),
    );
    final cancelPrompts = <WalletConnectUserPrompt>[];
    cancelService.prompts.listen(cancelPrompts.add);
    await cancelService.ensureInitialized();
    await _connect(cancelService, cancelEngine);
    cancelPrompts.clear();

    cancelEngine.emit(personalSign('hello', id: 812));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    await expectLater(
      cancelService.approvePrompt(cancelPrompts.single),
      throwsA(isA<SigningCancelledException>()),
    );
    expect(cancelEngine.rejectedRequests, [812]);
  });

  test('a reset tells a page that still listens that its session ended', () async {
    await service.reset();

    expect(errors.map((e) => e.type), [WalletConnectServiceErrorType.sessionEnded]);
  });

  test('a reset without a session reports nothing', () async {
    await service.reset();
    errors.clear();

    await service.reset();

    expect(errors, isEmpty);
  });

  test('a reset that leaves sessions behind is repeated by the next reset', () async {
    engine.resetClean = false;
    await service.reset();
    await service.reset();
    expect(engine.resetCalls, 2);

    engine.resetClean = true;
    await service.reset();
    await service.reset();
    expect(engine.resetCalls, 3);
  });
}
