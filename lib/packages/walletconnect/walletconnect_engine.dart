enum WalletConnectVerifyStatus { valid, invalid, unknown, scam }

/// Maps Reown Verify fields without importing reown.
///
/// [validationName] must be the Dart enum `.name` (`VALID` / `INVALID` /
/// `SCAM` / `UNKNOWN`), not `toString()` (`Validation.VALID`), so a substring
/// match on `valid` cannot promote `SCAM` to [WalletConnectVerifyStatus.valid].
WalletConnectVerifyStatus mapWalletConnectVerify({
  required bool isScam,
  required String? validationName,
}) {
  if (isScam) return WalletConnectVerifyStatus.scam;
  switch (validationName?.toUpperCase()) {
    case 'VALID':
      return WalletConnectVerifyStatus.valid;
    case 'INVALID':
      return WalletConnectVerifyStatus.invalid;
    case 'SCAM':
      return WalletConnectVerifyStatus.scam;
    default:
      return WalletConnectVerifyStatus.unknown;
  }
}

final _eip155ChainId = RegExp(r'^eip155:([1-9][0-9]{0,17})$');

/// The chain of a CAIP-2 id such as `eip155:1`. Only a decimal `eip155` chain
/// counts; any other namespace or spelling (`eip155:0x1`, `eip155:01`,
/// `solana:…`) is null, and the service rejects a request without a chain.
int? parseEip155ChainId(String chainId) {
  final match = _eip155ChainId.firstMatch(chainId);
  return match == null ? null : int.parse(match.group(1)!);
}

/// Allowlist input is the Verify-attested origin only.
///
/// [verifyOrigin] is `verifyContext.origin`. Do not pass `metadata.url`
/// (attacker-controlled proposer URL).
String? attestedOriginUrl(String? verifyOrigin) {
  final attested = verifyOrigin?.trim();
  if (attested == null || attested.isEmpty) return null;
  return attested;
}

abstract class WalletConnectEngine {
  Future<void> init({required String address, required List<int> chainIds});
  Future<void> pair(String uri);
  /// Approves the proposal and returns the topic of the new session.
  Future<String> approveSession(String proposalId, {required String address});
  Future<void> rejectSession(String proposalId);
  Future<void> approveRequest(int requestId, String result);
  Future<void> rejectRequest(int requestId);
  Future<void> disconnect(String topic);
  /// Disconnects every stored session and pairing. Returns whether none is
  /// left afterwards; a disconnect needs the relay and can fail offline.
  Future<bool> reset();
  Stream<WalletConnectIncoming> get events;
}

sealed class WalletConnectIncoming {
  // Const ctor has no body for lcov.
  const WalletConnectIncoming(); // coverage:ignore-line
}

final class WalletConnectSessionProposal extends WalletConnectIncoming {
  final String proposalId;
  final String? originUrl;
  final WalletConnectVerifyStatus verifyStatus;
  final String proposerName;
  final String? proposerUrl;

  // Const ctor has no body for lcov.
  const WalletConnectSessionProposal({ // coverage:ignore-line
    required this.proposalId,
    required this.originUrl,
    required this.verifyStatus,
    required this.proposerName,
    this.proposerUrl,
  });
}

final class WalletConnectSessionRequest extends WalletConnectIncoming {
  final int requestId;
  final String topic;
  final String method;
  final dynamic params;
  final String? originUrl;
  final WalletConnectVerifyStatus verifyStatus;
  final int? chainId;

  // Const ctor has no body for lcov.
  const WalletConnectSessionRequest({ // coverage:ignore-line
    required this.requestId,
    required this.topic,
    required this.method,
    required this.params,
    required this.originUrl,
    required this.verifyStatus,
    this.chainId,
  });
}

/// WalletKit created the session of the proposal the app is approving. It
/// accepts requests of that session from this moment on, before the approval
/// call returns.
final class WalletConnectSessionConnected extends WalletConnectIncoming {
  final String topic;

  // Const ctor has no body for lcov.
  const WalletConnectSessionConnected({required this.topic}); // coverage:ignore-line
}

final class WalletConnectSessionDeleted extends WalletConnectIncoming {
  final String topic;

  // Const ctor has no body for lcov.
  const WalletConnectSessionDeleted({required this.topic}); // coverage:ignore-line
}
