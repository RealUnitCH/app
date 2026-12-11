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

/// A software-wallet sell quote carries no delegation to sign; nothing is
/// unlocked or signed.
class SellDelegationMissingException implements Exception {
  const SellDelegationMissingException();

  @override
  String toString() => 'SellDelegationMissingException: the sell quote has no delegation to sign';
}
