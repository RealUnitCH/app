import 'dart:async';
import 'dart:convert';

import 'package:convert/convert.dart';
import 'package:fake_async/fake_async.dart';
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
      originUrl: 'https://shares.realunit.ch',
      verifyStatus: WalletConnectVerifyStatus.valid,
      proposerName: 'RealUnit',
      proposerUrl: 'https://shares.realunit.ch',
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 10));
  await service.approvePrompt(seen.single);
  await listener.cancel();
  engine.approvedSessions.clear();
}

/// An EIP-2612 Permit, the typed data a dApp would ask for to move tokens.
const _permit =
    '{"domain":{"name":"Token","version":"1","chainId":1,"verifyingContract":"0x3333333333333333333333333333333333333333"},'
    '"types":{"Permit":[{"name":"owner","type":"address"},{"name":"spender","type":"address"},'
    '{"name":"value","type":"uint256"},{"name":"nonce","type":"uint256"},{"name":"deadline","type":"uint256"}]},'
    '"primaryType":"Permit","message":{"owner":"0x1111111111111111111111111111111111111111",'
    '"spender":"0x2222222222222222222222222222222222222222","value":"1","nonce":0,"deadline":1}}';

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
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.invalid,
        proposerName: 'Fake',
        proposerUrl: 'https://shares.realunit.ch',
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
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.unknown,
        proposerName: 'RealUnit',
        proposerUrl: 'https://shares.realunit.ch',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedSessions, ['7']);
    expect(errors.first.type, WalletConnectServiceErrorType.invalidVerification);
    expect(prompts, isEmpty);
  });

  group('a replayed attestation of an allowlisted origin', () {
    // reown_core 1.5.2 does not trust an attestation that belongs to another
    // message, and reown_sign 1.3.8 then reports UNKNOWN with the origin the
    // dApp claims for itself: the allowlisted website.
    test('rejects the proposal, disconnects its pairing and shows no prompt', () async {
      engine.emit(
        const WalletConnectSessionProposal(
          proposalId: 'replayed',
          originUrl: 'https://shares.realunit.ch',
          verifyStatus: WalletConnectVerifyStatus.unknown,
          proposerName: 'RealUnit',
          proposerUrl: 'https://shares.realunit.ch',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // The engine's rejectSession also disconnects the proposal's pairing.
      expect(engine.rejectedSessions, ['replayed']);
      expect(engine.approvedSessions, isEmpty);
      expect(prompts, isEmpty);
      expect(errors.single.type, WalletConnectServiceErrorType.invalidVerification);
    });

    test('rejects a request of the session and disconnects it', () async {
      engine.emit(
        const WalletConnectSessionRequest(
          requestId: 950,
          topic: 'topic',
          method: 'personal_sign',
          params: ['login', address],
          originUrl: 'https://app.dfx.swiss',
          verifyStatus: WalletConnectVerifyStatus.unknown,
          chainId: 1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(engine.rejectedRequests, [950]);
      expect(engine.disconnectedTopics, ['topic']);
      expect(engine.approvedRequests, isEmpty);
      expect(prompts, isEmpty);
    });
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
        chainId: 1,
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
        chainId: 1,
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
        chainId: 1,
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
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'RealUnit',
        proposerUrl: 'https://shares.realunit.ch',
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.scam,
        proposerName: 'RealUnit',
        proposerUrl: 'https://shares.realunit.ch',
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        proposerName: 'RealUnit',
        proposerUrl: 'https://shares.realunit.ch',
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
            originUrl: 'https://shares.realunit.ch',
            verifyStatus: WalletConnectVerifyStatus.valid,
            proposerName: 'RealUnit',
            proposerUrl: 'https://shares.realunit.ch',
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
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'RealUnit',
        proposerUrl: 'https://shares.realunit.ch',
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        params: <dynamic>[],
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        params: <dynamic>[],
        originUrl: 'https://app.dfx.swiss',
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        params: <dynamic>[],
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(engine.rejectedRequests, contains(34));
    expect(errors.first.type, WalletConnectServiceErrorType.unsupportedMethod);
  });

  test('personal_sign is the only signing method a session offers', () {
    expect(WalletConnectConfig.methods.where((m) => m.contains('sign')), ['personal_sign']);
    expect(WalletConnectConfig.methods, isNot(contains('eth_signTypedData_v4')));
  });

  test('every typed data method, a Permit among them, is rejected without a prompt', () async {
    final signed = <List<int>>[];
    final typedEngine = _FakeEngine();
    final typedService = WalletConnectService.forTesting(
      engine: typedEngine,
      address: address,
      signMessage: (message) async {
        signed.add(message);
        return '0xsig';
      },
    );
    final typedPrompts = <WalletConnectUserPrompt>[];
    final typedErrors = <WalletConnectServiceError>[];
    typedService.prompts.listen(typedPrompts.add);
    typedService.errors.listen(typedErrors.add);
    await typedService.ensureInitialized();
    await _connect(typedService, typedEngine);
    typedPrompts.clear();

    var id = 35;
    for (final method in [
      'eth_signTypedData',
      'eth_signTypedData_v1',
      'eth_signTypedData_v3',
      'eth_signTypedData_v4',
    ]) {
      id += 1;
      typedEngine.emit(
        WalletConnectSessionRequest(
          requestId: id,
          topic: 'topic',
          method: method,
          params: const [address, _permit],
          originUrl: 'https://app.dfx.swiss',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(typedPrompts, isEmpty, reason: method);
      expect(typedEngine.rejectedRequests.last, id, reason: method);
      expect(typedErrors.last.type, WalletConnectServiceErrorType.unsupportedMethod, reason: method);
    }
    expect(typedEngine.approvedRequests, isEmpty);
    expect(signed, isEmpty);
  });

  test('approvePrompt then rejectPrompt on a proposal', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '40',
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'RealUnit',
        proposerUrl: 'https://shares.realunit.ch',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await service.approvePrompt(prompts.first);
    expect(engine.approvedSessions, ['40']);

    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '41',
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'RealUnit',
        proposerUrl: 'https://shares.realunit.ch',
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      ),
      messagePreview: 'hello',
    );
    expect(prompt.originUrl, 'https://app.dfx.swiss');
  });

  test('proposal prompt exposes the attested origin', () async {
    engine.emit(
      const WalletConnectSessionProposal(
        proposalId: '50',
        originUrl: 'https://shares.realunit.ch',
        verifyStatus: WalletConnectVerifyStatus.valid,
        proposerName: 'RealUnit',
        proposerUrl: 'https://evil.example',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prompts.first.originUrl, 'https://shares.realunit.ch');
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

  group('chains', () {
    WalletConnectSessionRequest signOn(int chainId, int id) => WalletConnectSessionRequest(
      requestId: id,
      topic: 'topic',
      method: 'personal_sign',
      params: const ['hello', address],
      originUrl: 'https://app.dfx.swiss',
      verifyStatus: WalletConnectVerifyStatus.valid,
      chainId: chainId,
    );

    test('a session offers Ethereum and Sepolia and nothing else', () {
      expect(WalletConnectConfig.chainIds, [1, 11155111]);
    });

    test('a chain switch to Ethereum or Sepolia is accepted', () async {
      var id = 900;
      for (final chain in ['0x1', '1', '0xaa36a7', '11155111']) {
        id += 1;
        engine.emit(
          WalletConnectSessionRequest(
            requestId: id,
            topic: 'topic',
            method: 'wallet_switchEthereumChain',
            params: [
              {'chainId': chain},
            ],
            originUrl: 'https://app.dfx.swiss',
            verifyStatus: WalletConnectVerifyStatus.valid,
            chainId: 1,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(engine.approvedRequests[id], 'null', reason: chain);
      }
      expect(engine.rejectedRequests, isEmpty);
      expect(prompts, isEmpty);
    });

    test('a chain switch to any other chain is rejected', () async {
      var id = 910;
      for (final Object? chain in ['0xa', '0x89', '0x38', '0x5', '137', 'sepolia', '', 1, null]) {
        id += 1;
        engine.emit(
          WalletConnectSessionRequest(
            requestId: id,
            topic: 'topic',
            method: 'wallet_switchEthereumChain',
            params: [
              {'chainId': chain},
            ],
            originUrl: 'https://app.dfx.swiss',
            verifyStatus: WalletConnectVerifyStatus.valid,
            chainId: 1,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(engine.rejectedRequests.last, id, reason: '$chain');
      }
      for (final params in <Object>[<Object>[], 'x', <Object>['0x1']]) {
        id += 1;
        engine.emit(
          WalletConnectSessionRequest(
            requestId: id,
            topic: 'topic',
            method: 'wallet_switchEthereumChain',
            params: params,
            originUrl: 'https://app.dfx.swiss',
            verifyStatus: WalletConnectVerifyStatus.valid,
            chainId: 1,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(engine.rejectedRequests.last, id, reason: '$params');
      }
      expect(engine.approvedRequests, isEmpty);
    });

    test('a signing request on another chain is rejected without a prompt', () async {
      var id = 930;
      for (final chain in [10, 137, 56, 5]) {
        id += 1;
        engine.emit(signOn(chain, id));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(engine.rejectedRequests.last, id, reason: '$chain');
      }
      expect(prompts, isEmpty);
      expect(engine.approvedRequests, isEmpty);
    });

    test('a signing request on Sepolia is offered for signing', () async {
      engine.emit(signOn(11155111, 940));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(prompts, hasLength(1));
      await service.approvePrompt(prompts.single);
      expect(engine.approvedRequests[940], 'sig:hello');
    });

    test('eth_chainId on another chain is rejected, on Sepolia it is answered', () async {
      engine.emit(
        const WalletConnectSessionRequest(
          requestId: 941,
          topic: 'topic',
          method: 'eth_chainId',
          params: <dynamic>[],
          originUrl: 'https://app.dfx.swiss',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 137,
        ),
      );
      engine.emit(
        const WalletConnectSessionRequest(
          requestId: 942,
          topic: 'topic',
          method: 'eth_chainId',
          params: <dynamic>[],
          originUrl: 'https://app.dfx.swiss',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 11155111,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(engine.rejectedRequests, [941]);
      expect(engine.approvedRequests[942], '0xaa36a7');
    });
  });

  test('rejectPrompt rejects a sign request', () async {
    engine.emit(
      const WalletConnectSessionRequest(
        requestId: 53,
        topic: 'topic',
        method: 'personal_sign',
        params: ['hello', address],
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        params: <dynamic>[],
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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

  WalletConnectSessionRequest personalSign(Object message, {String topic = 'topic', int id = 500}) =>
      WalletConnectSessionRequest(
        requestId: id,
        topic: topic,
        method: 'personal_sign',
        params: [message, address],
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
      );

  const proposal = WalletConnectSessionProposal(
    proposalId: '900',
    originUrl: 'https://shares.realunit.ch',
    verifyStatus: WalletConnectVerifyStatus.valid,
    proposerName: 'RealUnit',
    proposerUrl: 'https://shares.realunit.ch',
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

    test('no request is answered for the dApp without a page', () async {
      var id = 510;
      for (final (method, params) in <(String, Object)>[
        ('eth_accounts', <Object>[]),
        ('eth_requestAccounts', <Object>[]),
        ('eth_chainId', <Object>[]),
        (
          'wallet_switchEthereumChain',
          <Object>[
            {'chainId': '0x1'},
          ],
        ),
      ]) {
        id += 1;
        quietEngine.emit(
          WalletConnectSessionRequest(
            requestId: id,
            topic: 'topic',
            method: method,
            params: params,
            originUrl: 'https://app.dfx.swiss',
            verifyStatus: WalletConnectVerifyStatus.valid,
            chainId: 1,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(quietEngine.rejectedRequests.last, id, reason: method);
      }
      expect(quietEngine.approvedRequests, isEmpty);
    });
  });

  test('a request whose chain cannot be read is rejected without a prompt', () async {
    for (final (id, method) in [(520, 'personal_sign'), (521, 'eth_chainId'), (522, 'eth_accounts')]) {
      engine.emit(
        WalletConnectSessionRequest(
          requestId: id,
          topic: 'topic',
          method: method,
          params: const ['hello', address],
          originUrl: 'https://app.dfx.swiss',
          verifyStatus: WalletConnectVerifyStatus.valid,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(engine.rejectedRequests.last, id, reason: method);
    }
    expect(prompts, isEmpty);
    expect(engine.approvedRequests, isEmpty);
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
            originUrl: 'https://app.dfx.swiss',
            verifyStatus: WalletConnectVerifyStatus.valid,
            chainId: 1,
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
          originUrl: 'https://app.dfx.swiss',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 1,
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
        originUrl: 'https://app.dfx.swiss',
        verifyStatus: WalletConnectVerifyStatus.valid,
        chainId: 1,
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

  group('a session that ends while a signature is prepared', () {
    late Completer<void> unlocking;
    late List<List<int>> signed;
    late _FakeEngine prepEngine;
    late WalletConnectService prepService;
    late List<WalletConnectUserPrompt> prepPrompts;

    setUp(() async {
      unlocking = Completer<void>();
      signed = [];
      prepEngine = _FakeEngine();
      prepService = WalletConnectService.forTesting(
        engine: prepEngine,
        address: address,
        unlock: () => unlocking.future,
        signMessage: (message) async {
          signed.add(message);
          return '0xsig';
        },
      );
      prepPrompts = [];
      prepService.prompts.listen(prepPrompts.add);
      prepService.errors.listen((_) {});
      await prepService.ensureInitialized();
      await _connect(prepService, prepEngine);
      prepPrompts.clear();
      prepEngine.emit(personalSign('login', id: 820));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });

    test('signs nothing when the dApp drops the session during the unlock', () async {
      final approving = prepService.approvePrompt(prepPrompts.single);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      prepEngine.emit(const WalletConnectSessionDeleted(topic: 'topic'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      unlocking.complete();

      await expectLater(approving, throwsA(isA<StateError>()));
      expect(signed, isEmpty);
      expect(prepEngine.approvedRequests, isEmpty);
      expect(prepEngine.rejectedRequests, [820]);
    });

    test('signs nothing when a reset runs during the unlock', () async {
      final approving = prepService.approvePrompt(prepPrompts.single);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await prepService.reset();
      unlocking.complete();

      await expectLater(approving, throwsA(isA<StateError>()));
      expect(signed, isEmpty);
      expect(prepEngine.approvedRequests, isEmpty);
      expect(prepEngine.rejectedRequests, [820]);
    });

    test('signs once the unlock finished and the session is still live', () async {
      unlocking.complete();
      await prepService.approvePrompt(prepPrompts.single);

      expect(signed.single, utf8.encode('login'));
      expect(prepEngine.approvedRequests[820], '0xsig');
    });
  });

  test('a prompt of a session that ended before the approval signs nothing', () async {
    final signed = <List<int>>[];
    final endEngine = _FakeEngine();
    final endService = WalletConnectService.forTesting(
      engine: endEngine,
      address: address,
      signMessage: (message) async {
        signed.add(message);
        return '0xsig';
      },
    );
    final endPrompts = <WalletConnectUserPrompt>[];
    endService.prompts.listen(endPrompts.add);
    endService.errors.listen((_) {});
    await endService.ensureInitialized();
    await _connect(endService, endEngine);
    endPrompts.clear();
    // Two approved sessions: the end of one keeps the service live but its
    // own prompt must not be signed.
    endEngine.sessionTopic = 'second';
    endEngine.emit(proposal);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await endService.approvePrompt(endPrompts.single);
    endPrompts.clear();
    endEngine.emit(personalSign('login', id: 830));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    endEngine.emit(const WalletConnectSessionDeleted(topic: 'topic'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    endEngine.emit(personalSign('other', topic: 'second', id: 831));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    await expectLater(endService.approvePrompt(endPrompts.first), throwsA(isA<StateError>()));
    expect(signed, isEmpty);
    expect(endEngine.rejectedRequests, contains(830));
  });

  test('every transaction method is rejected without a prompt', () async {
    var id = 840;
    for (final method in [
      'eth_sendTransaction',
      'eth_signTransaction',
      'eth_sendRawTransaction',
      'wallet_sendCalls',
    ]) {
      id += 1;
      engine.emit(
        WalletConnectSessionRequest(
          requestId: id,
          topic: 'topic',
          method: method,
          params: const [
            {'to': '0x2222222222222222222222222222222222222222', 'value': '0x1'},
          ],
          originUrl: 'https://app.dfx.swiss',
          verifyStatus: WalletConnectVerifyStatus.valid,
          chainId: 1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(engine.rejectedRequests.last, id, reason: method);
      expect(errors.last.type, WalletConnectServiceErrorType.sendTransactionUnsupported, reason: method);
    }
    expect(prompts, isEmpty);
    expect(engine.approvedRequests, isEmpty);
    for (final method in ['eth_sendTransaction', 'eth_signTransaction', 'eth_sendRawTransaction']) {
      expect(WalletConnectConfig.methods, isNot(contains(method)));
    }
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

  test('a relay that stops answering does not hold up the reset of a wiped wallet', () {
    fakeAsync((async) {
      final stuckEngine = _FakeEngine()..resetHold = Completer<void>();
      final stuck = WalletConnectService.forTesting(
        engine: stuckEngine,
        address: address,
        signMessage: (_) async => 'sig',
      );
      unawaited(stuck.pair(pairing));
      async.flushMicrotasks();
      expect(stuckEngine.pairCalls, 1);

      var resetDone = false;
      unawaited(stuck.reset().then((_) => resetDone = true));
      async.elapse(WalletConnectService.engineResetTimeout - const Duration(seconds: 1));
      expect(resetDone, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(resetDone, isTrue, reason: 'the wipe goes on after the timeout');

      // The next pairing waits for the engine reset that still runs.
      var paired = false;
      unawaited(stuck.pair(pairing).then((_) => paired = true));
      async.flushMicrotasks();
      expect(paired, isFalse);
      expect(stuckEngine.pairCalls, 1);

      stuckEngine.resetHold!.complete();
      async.flushMicrotasks();
      expect(paired, isTrue);
      expect(stuckEngine.pairCalls, 2);

      // The timed-out reset counted as not clean: the next one runs again.
      unawaited(stuck.reset());
      async.flushMicrotasks();
      expect(stuckEngine.resetCalls, 2);
    });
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
