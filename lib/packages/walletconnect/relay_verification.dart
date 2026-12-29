import 'dart:async';

import 'package:reown_core/pairing/pairing.dart';
import 'package:reown_core/verify/i_verify.dart';
import 'package:reown_walletkit/reown_walletkit.dart';

/// WalletKit on [core], with the relay verification bound before WalletKit
/// registers its sign handlers in `init()`.
ReownWalletKit createVerifiedWalletKit({
  required ReownCore core,
  required PairingMetadata metadata,
}) {
  bindRelayVerification(core);
  return ReownWalletKit(core: core, metadata: metadata);
}

/// Install before WalletKit registers handlers. Remove when reown_sign can
/// move to 1.4.3, which passes encryptedId directly to Verify.
void bindRelayVerification(ReownCore core) {
  final pairing = core.pairing as Pairing;
  core.pairing = _RelayPairing(
    core: core,
    pairings: pairing.pairings,
    history: pairing.history,
    topicToReceiverPublicKey: pairing.topicToReceiverPublicKey,
  );
  core.verify = _RelayVerify(core.verify);
}

final _encryptedId = Object();

class _RelayPairing extends Pairing {
  _RelayPairing({
    required super.core,
    required super.pairings,
    required super.history,
    required super.topicToReceiverPublicKey,
  });

  @override
  void register({
    required String method,
    required dynamic Function(String, JsonRpcRequest, [String?, TransportType]) function,
    required ProtocolType type,
  }) {
    if (type != ProtocolType.sign) {
      super.register(method: method, function: function, type: type);
      return;
    }

    // Core supplies the original wire message only to five-argument handlers.
    // Keep its digest local to this async call, including overlapping requests.
    dynamic handler(
      String topic,
      JsonRpcRequest request, [
      String? attestation,
      TransportType transport = TransportType.relay,
      String? message,
    ]) {
      final digest = message == null || message.isEmpty
          ? null
          : core.crypto.getUtils().hashMessage(message);
      return runZoned(
        () => function(topic, request, attestation, transport),
        zoneValues: {_encryptedId: digest},
      );
    }

    super.register(method: method, function: handler, type: type);
  }
}

class _RelayVerify implements IVerify {
  _RelayVerify(this._delegate);

  final IVerify _delegate;

  @override
  Future<void> init() => _delegate.init();

  @override
  Validation getValidation(AttestationResponse? attestation, Uri? metadataUri) =>
      _delegate.getValidation(attestation, metadataUri);

  @override
  Future<AttestationResponse?> resolve({
    required String attestationId,
    required String? attestationJWT,
    String? encryptedId,
  }) => _delegate.resolve(
    attestationId: attestationId,
    attestationJWT: attestationJWT,
    encryptedId: encryptedId ?? Zone.current[_encryptedId] as String?,
  );
}
