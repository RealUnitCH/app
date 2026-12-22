import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';

class AlreadyConfirmedException extends ApiException {
  const AlreadyConfirmedException({
    super.statusCode,
    required super.code,
    required super.message,
  });

  @override
  String toString() => 'AlreadyConfirmedException: $message';
}

/// HTTP 409 of the BitBox sell's unsigned-transactions or broadcast call: a
/// deposit relayed for the earlier transaction request
/// [transactionRequestId] is not confirmed yet. With [txHash] that request is
/// confirmed with it and the sell starts again; without it the sell is
/// retried later.
class SellDepositPendingException extends ApiException {
  final int? transactionRequestId;
  final String? txHash;

  const SellDepositPendingException({
    super.statusCode = 409,
    super.code = 'CONFLICT',
    super.message = '',
    this.transactionRequestId,
    this.txHash,
  });

  /// The earlier request can be confirmed with the deposit the API named.
  bool get canConfirmEarlierRequest => transactionRequestId != null && txHash != null;

  @override
  String toString() =>
      'SellDepositPendingException: earlier request $transactionRequestId, '
      'txHash ${txHash ?? 'none'}${message.isEmpty ? '' : ' ($message)'}';
}

/// A software-wallet sell quote carries no delegation to sign; nothing is
/// unlocked or signed.
class SellDelegationMissingException implements Exception {
  const SellDelegationMissingException();

  @override
  String toString() => 'SellDelegationMissingException: the sell quote has no delegation to sign';
}
