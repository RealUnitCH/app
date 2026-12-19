import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/screens/pay/pay_quote_parts.dart';

void main() {
  test('payQuoteParts matches the quote figures for two shares', () {
    final parts = payQuoteParts(
      billChf: 2,
      shares: 2,
      proceedsChf: 2.4,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
    );

    expect(formatPayRealu(parts.billRealu), '1.66666667 REALU');
    expect(formatPayRealu(parts.feeRealu), '0.04166667 REALU');
    expect(formatPayFiat(parts.feeChf, 'CHF'), '0.05 CHF');
    expect(formatPayFiat(parts.roundingChf, 'CHF'), '0.35 CHF');
    expect(formatPayRealu(parts.roundingRealu), '0.29166667 REALU');
    expect(formatPayFiat(parts.totalChf, 'CHF'), '2.40 CHF');
    expect(formatWholeRealu(2), '2 REALU');
    expect(formatPayRealu(parts.totalRealu), '2.00 REALU');
  });

  test('formatPayFiat prints two decimals as the confirmation always did', () {
    final parts = payQuoteParts(
      billChf: 0.1,
      shares: 3,
      proceedsChf: 0.3,
      feeChf: 0.2,
      feeRealu: 2,
    );

    // The -0.00 of a remainder of binary noise is unchanged here; its fix is a
    // follow-up of its own.
    expect(parts.roundingChf, lessThan(0));
    expect(formatPayFiat(parts.roundingChf, 'CHF'), '-0.00 CHF');
    expect(formatPayFiat(-0.006, 'EUR'), '-0.01 EUR');
    expect(formatPayFiat(2, 'CHF'), '2.00 CHF');
    expect(formatPayRealu(parts.roundingRealu), '0.00 REALU');
  });

  test('formatPayRealu pads one decimal to two', () {
    expect(formatPayRealu(1.5), '1.50 REALU');
  });
}
