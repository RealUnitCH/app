import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';
import 'package:realunit_wallet/screens/pay/pay_quote_parts.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/styles/colors.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/widgets/pay_quote_amount_row.dart';
import 'package:realunit_wallet/widgets/pay_quote_receipt_card.dart';

/// The recipient and the confirmed pay quote (requested amount, fee, round-up,
/// total) of a completed payment.
///
/// No page mounts this widget yet: the transaction detail page renders as
/// before until the pull request that wires the feature configuration into
/// every build mounts it behind a feature switch.
class PaymentQuoteBreakdown extends StatelessWidget {
  const PaymentQuoteBreakdown({super.key, required this.breakdown});

  final PayQuoteDto breakdown;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsBloc>().state;
    final hideAmounts = settings.hideAmounts;
    // Same rule as the confirmation: the euro figures it stored replace the
    // francs when the user chose euro; the bill stays in francs as well.
    final useEur = settings.currency == Currency.eur && breakdown.hasEur;
    final parts = payQuoteParts(
      billChf: breakdown.billChf,
      shares: breakdown.shares,
      proceedsChf: breakdown.proceedsChf,
      feeChf: breakdown.feeChf ?? 0,
      feeRealu: breakdown.feeRealu ?? 0,
    );
    String figure(String formatted) => hideAmounts ? '***.**' : formatted;
    final merchant = breakdown.merchantName?.trim();
    // Same rule as the confirmation: a fee row when the quote carried a fee.
    final showFee = breakdown.hasFee;
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: .stretch,
        spacing: 20,
        children: [
          if (merchant != null && merchant.isNotEmpty)
            Column(
              spacing: 2,
              children: [
                Text(
                  S.of(context).payQuoteMerchant,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: RealUnitColors.neutral500,
                  ),
                ),
                Text(
                  merchant,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          PayQuoteReceiptCard(
            children: [
              PayQuoteAmountRow(
                label: S.of(context).payQuoteRequested,
                realu: figure(formatPayRealu(parts.billRealu)),
                chf: figure(formatPayFiat(parts.billChf, 'CHF')),
                also: useEur ? figure(formatPayFiat(breakdown.billEur!, 'EUR')) : null,
              ),
              if (showFee)
                PayQuoteAmountRow(
                  label: S.of(context).payQuoteRealuFees,
                  realu: figure(formatPayRealu(parts.feeRealu)),
                  chf: figure(
                    useEur
                        ? formatPayFiat(breakdown.feeEur!, 'EUR')
                        : formatPayFiat(parts.feeChf, 'CHF'),
                  ),
                ),
              PayQuoteAmountRow(
                label: S.of(context).payQuoteRounding,
                realu: figure(formatPayRealu(parts.roundingRealu)),
                chf: figure(
                  useEur
                      ? formatPayFiat(breakdown.roundingEur!, 'EUR')
                      : formatPayFiat(parts.roundingChf, 'CHF'),
                ),
              ),
              PayQuoteAmountRow(
                label: S.of(context).payQuoteTotal,
                realu: figure(formatPayRealu(parts.totalRealu)),
                chf: figure(
                  useEur
                      ? formatPayFiat(breakdown.totalEur!, 'EUR')
                      : formatPayFiat(parts.totalChf, 'CHF'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
