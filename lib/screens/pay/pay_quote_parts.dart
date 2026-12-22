import 'package:realunit_wallet/packages/utils/default_assets.dart';

class PayQuoteParts {
  final double billChf;
  final double billRealu;
  final double feeChf;
  final double feeRealu;
  final double roundingChf;
  final double roundingRealu;
  final double totalChf;
  final double totalRealu;

  const PayQuoteParts({
    required this.billChf,
    required this.billRealu,
    required this.feeChf,
    required this.feeRealu,
    required this.roundingChf,
    required this.roundingRealu,
    required this.totalChf,
    required this.totalRealu,
  });
}

/// Splits the sold shares into the bill, the fee, and the whole-share round-up.
/// The round-up is the remainder, so the three REALU lines add up to [shares].
PayQuoteParts payQuoteParts({
  required double billChf,
  required double shares,
  required double proceedsChf,
  required double feeChf,
  required double feeRealu,
}) {
  final price = shares == 0 ? 0.0 : proceedsChf / shares;
  final billRealu = price == 0 ? 0.0 : billChf / price;
  final roundingChf = proceedsChf - billChf - feeChf;
  final roundingRealu = shares - billRealu - feeRealu;
  return PayQuoteParts(
    billChf: billChf,
    billRealu: billRealu,
    feeChf: feeChf,
    feeRealu: feeRealu,
    roundingChf: roundingChf,
    roundingRealu: roundingRealu,
    totalChf: billChf + feeChf + roundingChf,
    totalRealu: billRealu + feeRealu + roundingRealu,
  );
}

/// Two decimals, as the confirmation has always shown them. A remainder of
/// binary noise below zero still prints `-0.00`; that fix is a follow-up of
/// its own.
String formatPayFiat(double amount, String asset) => '${amount.toStringAsFixed(2)} $asset';

String formatWholeRealu(double shares) => '${shares.toStringAsFixed(0)} ${realUnitAsset.symbol}';

/// At least two decimals, up to eight, without a tail of zeros.
String formatPayRealu(double amount) {
  final rounded = (amount * 1e8).round() / 1e8;
  var text = rounded.toStringAsFixed(8);
  text = text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  if (!text.contains('.')) {
    text = '$text.00';
  } else if (text.split('.').last.length == 1) {
    text = '${text}0';
  }
  return '$text ${realUnitAsset.symbol}';
}
