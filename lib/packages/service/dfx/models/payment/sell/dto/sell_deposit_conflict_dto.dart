import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';

/// The 409 body of `PUT /v1/realunit/sell/{id}/unsigned-transactions` and of
/// the deposit `broadcast` while a deposit relayed for an earlier transaction
/// request of the same sell route is unconfirmed (DFXswiss/backend#6998).
///
/// [transactionRequestId] names the earlier request, [txHash] its live
/// deposit. Without [txHash] the API asks for a retry later; a body with only
/// `message` means another deposit check of the route is running.
class SellDepositConflictDto {
  final String? message;
  final int? transactionRequestId;
  final String? txHash;

  const SellDepositConflictDto({
    this.message,
    this.transactionRequestId,
    this.txHash,
  });

  factory SellDepositConflictDto.fromJson(Map<String, dynamic> json) {
    final txHash = json['txHash'] as String?;
    return SellDepositConflictDto(
      message: ApiException.userFacingMessageFromJson(json['message']),
      transactionRequestId: json['transactionRequestId'] as int?,
      txHash: txHash == null || txHash.isEmpty ? null : txHash,
    );
  }
}
