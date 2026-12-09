import 'package:realunit_wallet/packages/service/dfx/delegation_caveat_check.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/eip7702/zchf_transfers_dto.dart';

/// The ZCHF transfers of a sell or pay delegation do not match the quote.
class BoundZchfTransfersMismatchException implements Exception {
  final String reason;

  const BoundZchfTransfersMismatchException(this.reason);

  @override
  String toString() => 'BoundZchfTransfersMismatchException: $reason';
}

const _zchfDecimals = 18;

/// Checks the ZCHF transfers of a software-wallet sell against the confirmed
/// quote before the delegation is signed.
///
/// The payout must go to the quote [depositAddress] and the fee to the
/// [relayerAddress]. The fee must be exactly the quoted [feeChf] (1 CHF is
/// 1 ZCHF), payout and fee together exactly the quoted proceeds in wei, and
/// those proceeds exactly the quoted [zchfAmount].
void checkSellZchfTransfers({
  required ZchfTransfersDto? transfers,
  required String depositAddress,
  required String relayerAddress,
  required double? zchfAmount,
  required double? feeChf,
}) {
  final bound = _require(transfers);
  _requireRecipient(bound.payout, depositAddress, 'payout', 'the quote deposit address');
  _requireRecipient(bound.fee, relayerAddress, 'fee', 'the relayer');
  final payout = _amount(bound.payout, 'payout');
  final fee = _amount(bound.fee, 'fee');
  final quotedFee = feeChf == null ? null : decimalToBaseUnits(feeChf, _zchfDecimals);
  if (quotedFee == null || fee != quotedFee) {
    _reject('fee $fee is not the quoted network fee');
  }
  _requireQuotedProceeds(payout + fee, bound.proceedsWei, zchfAmount);
}

/// Checks the ZCHF transfers of a software-wallet pay against the confirmed
/// quote before the delegation is signed.
///
/// The payout must be exactly the bill [billZchf] and the rest must go to the
/// [relayerAddress]; payout and fee together are exactly the quoted proceeds in
/// wei, and those proceeds exactly the quoted [proceedsZchf]. The payout
/// recipient is the payment deposit address the API names; the relayer
/// redeems the delegation only towards it.
void checkPayZchfTransfers({
  required ZchfTransfersDto? transfers,
  required String relayerAddress,
  required double? billZchf,
  required double proceedsZchf,
}) {
  final bound = _require(transfers);
  _requireRecipient(bound.fee, relayerAddress, 'fee', 'the relayer');
  if (_sameAddress(bound.payout.recipient, relayerAddress)) {
    _reject('payout goes to the relayer');
  }
  final payout = _amount(bound.payout, 'payout');
  final fee = _amount(bound.fee, 'fee');
  final bill = billZchf == null ? null : decimalToBaseUnits(billZchf, _zchfDecimals);
  if (bill == null || payout != bill) {
    _reject('payout $payout is not the bill');
  }
  _requireQuotedProceeds(payout + fee, bound.proceedsWei, proceedsZchf);
}

/// The exact base units of [value], or null when its shortest decimal form
/// does not fit in [decimals] places.
BigInt? decimalToBaseUnits(double value, int decimals) {
  if (!value.isFinite || value.isNegative) return null;
  final match = RegExp(r'^(\d+)(?:\.(\d+))?(?:e([+-]?\d+))?$').firstMatch(value.toString());
  if (match == null) return null;
  final fraction = match.group(2) ?? '';
  final shift = decimals - fraction.length + int.parse(match.group(3) ?? '0');
  if (shift < 0) return null;
  return BigInt.parse('${match.group(1)}$fraction') * BigInt.from(10).pow(shift);
}

/// [value] base units as the number the API derives from them (decimal string,
/// then parsed as a double).
double baseUnitsToDouble(BigInt value, int decimals) {
  final digits = value.toString().padLeft(decimals + 1, '0');
  final whole = digits.substring(0, digits.length - decimals);
  final fraction = digits.substring(digits.length - decimals);
  return double.parse('$whole.$fraction');
}

ZchfTransfersDto _require(ZchfTransfersDto? transfers) {
  if (transfers == null) {
    _reject('the quote has no bound ZCHF transfers');
  }
  return transfers;
}

void _requireRecipient(ZchfTransferDto transfer, String expected, String label, String name) {
  if (expected.isEmpty || !_sameAddress(transfer.recipient, expected)) {
    _reject('$label recipient is not $name');
  }
}

BigInt _amount(ZchfTransferDto transfer, String label) {
  final amount = parseZchfTransferAmount(transfer.amountWei);
  if (amount == null || amount == BigInt.zero) {
    _reject('$label amount is not a positive uint256');
  }
  return amount;
}

/// The transfers must add up to the quoted proceeds in wei, and those must be
/// the quoted ZCHF amount the screen shows.
void _requireQuotedProceeds(BigInt total, String? proceedsWei, double? quotedZchf) {
  final proceeds = proceedsWei == null ? null : parseZchfTransferAmount(proceedsWei);
  if (proceeds == null || total != proceeds) {
    _reject('transfers total $total is not the quoted proceeds');
  }
  if (quotedZchf == null || baseUnitsToDouble(proceeds, _zchfDecimals) != quotedZchf) {
    _reject('quoted proceeds $proceeds are not the quoted ZCHF amount');
  }
}

bool _sameAddress(String a, String b) => a.toLowerCase() == b.toLowerCase();

Never _reject(String reason) => throw BoundZchfTransfersMismatchException(reason);
