import 'package:realunit_wallet/packages/service/dfx/eip1559_unsigned_tx_decoder.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/payment/pay_exceptions.dart';

/// Whether [unsignedTx] is exactly the BitBox transfer the user confirms in
/// the app: an unsigned EIP-1559 transaction on [chainId] that calls
/// `transfer([recipient], [amount] shares)` on the token contract
/// [tokenAddress] and sends no ETH. [amount] is in whole shares and is scaled
/// by [tokenDecimals] before it is compared with the calldata.
///
/// The API builds the transaction and the BitBox signs whatever it is given.
/// This check keeps the device from signing a transaction whose destination
/// or amount differs from the one the app shows, whatever the API answered
/// in its `toAddress` and `amount` fields. It reads the transaction with the
/// same decoders as the sell check (`Eip1559UnsignedTxDecoder`,
/// `Erc20TransferCalldataDecoder`); anything they refuse is refused here.
///
/// The gas is not checked: the API answer carries no gas quote to compare the
/// transaction's maximum fee with, so the fee the BitBox shows before the user
/// confirms on the device is the only protection against an excessive fee.
bool isExpectedHardwareTransferTx(
  String unsignedTx, {
  required int chainId,
  required String tokenAddress,
  required int tokenDecimals,
  required String recipient,
  required int amount,
}) {
  final DecodedEip1559Transaction tx;
  final DecodedErc20Transfer call;
  try {
    tx = Eip1559UnsignedTxDecoder.decode(unsignedTx);
    call = Erc20TransferCalldataDecoder.decode(tx.data);
  } on PayUnsignedTxMismatchException {
    return false;
  }
  if (tx.chainId != BigInt.from(chainId)) return false;
  if (tx.value != BigInt.zero) return false;
  if (tx.to != tokenAddress.toLowerCase()) return false;
  if (call.recipient != recipient.toLowerCase()) return false;
  return call.amountWei == BigInt.from(amount) * BigInt.from(10).pow(tokenDecimals);
}
