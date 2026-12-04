/// The quote the server returned is not the share count this app requested.
class SellShareCountMismatchException implements Exception {
  const SellShareCountMismatchException();

  @override
  String toString() =>
      'SellShareCountMismatchException: returned share count does not match the request';
}

/// A sell quote may open only when the returned share count is exactly the
/// whole number this app sent and, when the quote carries a delegation, its
/// signed base units [amountWei] are exactly that number too. A quote without
/// a delegation ([amountWei] null) has no signed base units to compare.
void requireSellQuoteMatchesRequestedShares({
  required int requestedShares,
  required double returnedAmount,
  required String? amountWei,
  required int decimals,
}) {
  if (returnedAmount != requestedShares.toDouble()) {
    throw const SellShareCountMismatchException();
  }
  if (amountWei == null) return;
  final expectedWei = BigInt.from(requestedShares) * BigInt.from(10).pow(decimals);
  if (BigInt.tryParse(amountWei) != expectedWei) {
    throw const SellShareCountMismatchException();
  }
}
