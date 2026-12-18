import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:reown_core/relay_client/websocket/i_http_client.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:realunit_wallet/packages/walletconnect/relay_verification.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_config.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_http_client.dart';

// @no-integration-test: Reown WalletKit plugin/relay boundary; covered by
//   FakeEngine unit tests — no device harness for live relay sessions.
// Reown WalletKit plugin/relay boundary; FakeEngine unit tests cover the port.
// coverage:ignore-file
class ReownWalletConnectEngine implements WalletConnectEngine {
  /// [createCore] stands in for the relay connection in tests.
  ReownWalletConnectEngine({ReownCore Function()? createCore})
    : _createCore = createCore ?? createProductionCore;

  final ReownCore Function() _createCore;

  /// The core factory this engine starts WalletKit on.
  @visibleForTesting
  ReownCore Function() get createCore => _createCore;

  /// The core WalletKit runs on: the app's project, no SDK logging, and
  /// HTTP only through [WalletConnectHttpClient]. [build] stands in for the
  /// core constructor in tests.
  @visibleForTesting
  static ReownCore createProductionCore({
    ReownCore Function({
          required String projectId,
          required LogLevel logLevel,
          required IHttpClient httpClient,
        })
        build =
        ReownCore.new,
  }) => build(
    projectId: WalletConnectConfig.projectId,
    logLevel: LogLevel.nothing,
    httpClient: const WalletConnectHttpClient(),
  );

  static const _metadata = PairingMetadata(
    name: WalletConnectConfig.metadataName,
    description: WalletConnectConfig.metadataName,
    url: WalletConnectConfig.metadataUrl,
    icons: ['https://realunit.app/favicon.ico'],
    redirect: Redirect(native: WalletConnectConfig.redirectNative),
  );

  /// WalletKit on a new core, with the relay verification bound and started.
  Future<ReownWalletKit> _startWalletKit() async {
    final walletKit = createVerifiedWalletKit(core: _createCore(), metadata: _metadata);
    await walletKit.init();
    return walletKit;
  }

  /// How long one disconnect of a session or pairing may take on the relay.
  static const _disconnectTimeout = Duration(seconds: 5);

  /// How long the relay stays open after a session delete was sent.
  static const _deliveryGrace = Duration(milliseconds: 750);

  final _events = StreamController<WalletConnectIncoming>.broadcast();
  final _requestTopics = <int, String>{};
  final _proposalPairings = <String, String>{};

  ReownWalletKit? _walletKit;

  @override
  Stream<WalletConnectIncoming> get events => _events.stream;

  @override
  Future<void> init({
    required String address,
    required List<int> chainIds,
  }) async {
    if (_walletKit != null) return;

    final walletKit = await _startWalletKit();
    _subscribe(walletKit);
    for (final chainId in chainIds) {
      walletKit.registerAccount(
        chainId: 'eip155:$chainId',
        accountAddress: address,
      );
    }
    _walletKit = walletKit;
  }

  /// Pairing topic of the proposal [approveSession] is approving right now.
  String? _approvingPairingTopic;

  void _subscribe(ReownWalletKit walletKit) {
    // WalletKit stores the new session, and accepts its requests, before
    // approveSession returns; report it at that moment.
    walletKit.onSessionConnect.subscribe((event) {
      final session = event.session;
      final approving = _approvingPairingTopic;
      if (approving == null || session.pairingTopic != approving) return;
      _events.add(WalletConnectSessionConnected(topic: session.topic));
    });
    walletKit.onSessionProposal.subscribe((event) {
      final metadata = event.params.proposer.metadata;
      final verifyContext = event.verifyContext;
      _proposalPairings[event.id.toString()] = event.params.pairingTopic;
      _events.add(
        WalletConnectSessionProposal(
          proposalId: event.id.toString(),
          originUrl: attestedOriginUrl(verifyContext?.origin),
          verifyStatus: _mapVerify(verifyContext),
          proposerName: metadata.name,
          proposerUrl: metadata.url,
        ),
      );
    });

    walletKit.onSessionRequest.subscribe((event) {
      _requestTopics[event.id] = event.topic;

      SessionRequest? pending;
      for (final request in walletKit.getPendingSessionRequests().values) {
        if (request.id == event.id && request.topic == event.topic) {
          pending = request;
          break;
        }
      }

      final verifyContext = pending?.verifyContext;
      _events.add(
        WalletConnectSessionRequest(
          requestId: event.id,
          topic: event.topic,
          method: event.method,
          params: event.params,
          originUrl: attestedOriginUrl(verifyContext?.origin),
          verifyStatus: _mapVerify(verifyContext),
          chainId: parseEip155ChainId(event.chainId),
        ),
      );
    });

    walletKit.onSessionDelete.subscribe((event) {
      _events.add(WalletConnectSessionDeleted(topic: event.topic));
    });
  }

  WalletConnectVerifyStatus _mapVerify(VerifyContext? context) {
    return mapWalletConnectVerify(
      isScam: context?.isScam == true,
      validationName: context?.validation.name,
    );
  }

  ReownWalletKit get _kit {
    final walletKit = _walletKit;
    if (walletKit == null) throw StateError('WalletConnect is not initialized.');
    return walletKit;
  }

  @override
  Future<void> pair(String uri) => _kit.pair(uri: Uri.parse(uri));

  @override
  Future<String> approveSession(
    String proposalId, {
    required String address,
  }) async {
    _approvingPairingTopic = _proposalPairings[proposalId];
    final ApproveResponse approved;
    try {
      approved = await _kit.approveSession(
        id: int.parse(proposalId),
        namespaces: {
          'eip155': Namespace(
            accounts: [
              for (final chainId in WalletConnectConfig.chainIds)
                'eip155:$chainId:$address',
            ],
            methods: WalletConnectConfig.methods,
            events: WalletConnectConfig.events,
          ),
        },
      );
    } finally {
      _approvingPairingTopic = null;
    }
    // The proposal is answered; its pairing lives on with the session. A
    // failed approval keeps the entry, so a later reject still drops the
    // pairing.
    _proposalPairings.remove(proposalId);
    return approved.topic;
  }

  @override
  Future<void> rejectSession(String proposalId) async {
    try {
      await _kit.rejectSession(
        id: int.parse(proposalId),
        reason: const ReownSignError(code: 5000, message: 'User rejected.'),
      );
    } finally {
      final pairingTopic = _proposalPairings.remove(proposalId);
      if (pairingTopic != null && pairingTopic.isNotEmpty) {
        try {
          await _kit.core.pairing.disconnect(topic: pairingTopic);
        } catch (_) {
          // Pairing may already be gone after rejectSession.
        }
      }
    }
  }

  @override
  Future<void> approveRequest(int requestId, String result) async {
    final topic = _requestTopics[requestId];
    if (topic == null) throw StateError('Unknown WalletConnect request.');
    await _kit.respondSessionRequest(
      topic: topic,
      response: JsonRpcResponse(id: requestId, result: _decodeResult(result)),
    );
    _requestTopics.remove(requestId);
  }

  dynamic _decodeResult(String result) {
    if (result == 'null' || result.startsWith('[') || result.startsWith('{')) {
      return jsonDecode(result);
    }
    return result;
  }

  @override
  Future<void> rejectRequest(int requestId) async {
    final topic = _requestTopics[requestId];
    if (topic == null) return;
    await _kit.respondSessionRequest(
      topic: topic,
      response: JsonRpcResponse(
        id: requestId,
        error: const JsonRpcError(code: 5000, message: 'User rejected.'),
      ),
    );
    _requestTopics.remove(requestId);
  }

  @override
  Future<void> disconnect(String topic) => _kit.disconnectSession(
        topic: topic,
        reason: const ReownSignError(code: 6000, message: 'User disconnected.'),
      );

  @override
  Future<bool> reset() async {
    // Cold start after Delete Wallet / Forgot PIN: `_walletKit` is null but
    // WalletKit may still have persisted sessions in its default store.
    // Opening the kit without registerAccount loads that state so we can
    // disconnect it. Not boot init — only runs on wipe.
    var walletKit = _walletKit;
    if (walletKit == null) {
      try {
        walletKit = await ReownWalletKit.createInstance(
          projectId: WalletConnectConfig.projectId,
          metadata: const PairingMetadata(
            name: WalletConnectConfig.metadataName,
            description: WalletConnectConfig.metadataName,
            url: WalletConnectConfig.metadataUrl,
            icons: ['https://realunit.app/favicon.ico'],
            redirect: Redirect(native: WalletConnectConfig.redirectNative),
          ),
          logLevel: LogLevel.nothing,
          httpClient: const WalletConnectHttpClient(),
        );
        _walletKit = walletKit;
      } catch (_) {
        _walletKit = null;
        _requestTopics.clear();
        _proposalPairings.clear();
        return false;
      }
    }

    var disconnected = false;
    try {
      final sessions = walletKit.getActiveSessions();
      for (final session in sessions.values) {
        try {
          // A relay that does not answer must not hold up the wipe.
          await walletKit
              .disconnectSession(
                topic: session.topic,
                reason: const ReownSignError(
                  code: 6000,
                  message: 'User disconnected.',
                ),
              )
              .timeout(_disconnectTimeout);
          disconnected = true;
        } catch (_) {
          // Session may already be gone, or the relay did not answer.
        }
      }
    } catch (_) {
      // Listing active sessions must not block clearing the kit.
    }

    try {
      final pairings = walletKit.core.pairing.getPairings();
      for (final pairing in pairings) {
        try {
          await walletKit.core.pairing.disconnect(topic: pairing.topic).timeout(_disconnectTimeout);
        } catch (_) {
          // Pairing may already be gone, or the relay did not answer.
        }
      }
    } catch (_) {
      // Listing pairings must not block clearing the kit.
    }

    // WalletKit sends the session delete to the dApp without waiting for it.
    // Give it a moment on the relay before the relay connection is closed, so
    // the website learns that the wallet disconnected.
    if (disconnected) await Future<void>.delayed(_deliveryGrace);

    // Only sessions and pairings are removed, one by one. Never clear
    // WalletKit's whole store: it is the secure store the app keeps its PIN,
    // mnemonic key and database key in.
    var clean = false;
    try {
      clean = walletKit.getActiveSessions().isEmpty &&
          walletKit.core.pairing.getPairings().isEmpty;
    } catch (_) {
      clean = false;
    }

    await _shutDown(walletKit);
    _walletKit = null;
    _requestTopics.clear();
    _proposalPairings.clear();
    return clean;
  }

  /// Stops everything a dropped WalletKit instance would keep doing: its
  /// reconnects on app resume, on a network change and on the heartbeat, its
  /// events, and the relay connection itself. Without this the relay stays
  /// connected with zero sessions for the rest of the process.
  Future<void> _shutDown(ReownWalletKit walletKit) async {
    WidgetsBinding.instance.removeObserver(walletKit);
    walletKit.onSessionProposal.unsubscribeAll();
    walletKit.onSessionRequest.unsubscribeAll();
    walletKit.onSessionDelete.unsubscribeAll();
    walletKit.onSessionConnect.unsubscribeAll();
    try {
      await walletKit.core.connectivity.dispose();
    } catch (_) {
      // Already disposed.
    }
    try {
      walletKit.core.heartbeat.stop();
    } catch (_) {
      // Not started.
    }
    try {
      await walletKit.core.relayClient.disconnect();
    } catch (_) {
      // Not connected.
    }
  }
}
