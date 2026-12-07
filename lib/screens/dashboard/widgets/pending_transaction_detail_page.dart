import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_cancel_action.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/styles/colors.dart';
import 'package:realunit_wallet/widgets/pending_transaction_status_label.dart';
import 'package:realunit_wallet/widgets/scrollable_actions_layout.dart';
import 'package:realunit_wallet/widgets/transaction_date_label.dart';

class PendingTransactionDetailArgs {
  final TransactionDto transaction;
  const PendingTransactionDetailArgs({required this.transaction});
}

/// Opens the page of a pending transaction. Completes with the id of the buy
/// quote the customer cancelled there, or with `null` when nothing was
/// cancelled.
Future<String?> openPendingTransactionDetail(
  BuildContext context,
  TransactionDto transaction,
) {
  return context.pushNamed<String>(
    AppRoutes.transactionDetail,
    extra: PendingTransactionDetailArgs(transaction: transaction),
  );
}

class PendingTransactionDetailPage extends StatelessWidget {
  const PendingTransactionDetailPage({super.key, required this.args});
  final PendingTransactionDetailArgs args;

  @override
  Widget build(BuildContext context) {
    final transaction = args.transaction;
    final amountText = _amountText();
    final fieldRows = _fieldRows(context);
    final cancelQuoteId = _cancelQuoteId();
    return Scaffold(
      appBar: AppBar(title: Text(_title(context))),
      body: SafeArea(
        child: ScrollableActionsLayout(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          body: Column(
            crossAxisAlignment: .start,
            spacing: 16,
            children: [
              Column(
                crossAxisAlignment: .start,
                children: [
                  if (amountText != null)
                    Text(
                      amountText,
                      style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  if (transaction.date != null)
                    Text(
                      transactionDateLabel(transaction.date!),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: RealUnitColors.neutral500,
                      ),
                    ),
                  Text(
                    pendingTransactionStatusLabel(context, transaction),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: RealUnitColors.neutral500,
                    ),
                  ),
                ],
              ),
              if (fieldRows.isNotEmpty)
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: RealUnitColors.basic.white,
                    border: Border.all(
                      width: 1,
                      color: RealUnitColors.neutral200,
                    ),
                    borderRadius: .circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: .start,
                    children: fieldRows,
                  ),
                ),
            ],
          ),
          actions: [
            if (cancelQuoteId != null)
              PendingTransactionCancelAction(quoteId: cancelQuoteId),
          ],
        ),
      ),
    );
  }

  /// The id to cancel this quote with, or `null` when the page offers no
  /// cancellation: only a buy that still waits for the bank payment is a quote
  /// the customer can withdraw. The API takes the `id`, and the `uid` for a
  /// quote that has no `id` yet.
  String? _cancelQuoteId() {
    final transaction = args.transaction;
    if (transaction.type != TransactionType.buy ||
        transaction.state != TransactionState.waitingForPayment) {
      return null;
    }
    final quoteId = transaction.id?.toString() ?? transaction.uid;
    if (quoteId == null || quoteId.isEmpty) return null;
    return quoteId;
  }

  String _title(BuildContext context) {
    final s = S.of(context);
    return switch (args.transaction.type) {
      .buy => s.transactionBuy,
      .sell => s.transactionSell,
      .swap => s.transactionSwap,
      .referral => s.referralPayout,
      null => s.transactionPending,
    };
  }

  String? _amountText() {
    final transaction = args.transaction;
    if (transaction.inputAmount != null && transaction.inputAsset != null) {
      return '${transaction.inputAmount!.toStringAsFixed(2)} ${transaction.inputAsset}';
    }
    if (transaction.outputAmount != null && transaction.outputAsset != null) {
      return '${transaction.outputAmount!.toStringAsFixed(2)} ${transaction.outputAsset}';
    }
    return null;
  }

  List<Widget> _fieldRows(BuildContext context) {
    final transaction = args.transaction;
    final s = S.of(context);
    final rows = <Widget>[];

    void addField(String label, String value) {
      rows.add(_TransactionDetailField(label: label, value: value));
    }

    final inputComplete =
        transaction.inputAmount != null && transaction.inputAsset != null;
    final outputComplete =
        transaction.outputAmount != null && transaction.outputAsset != null;
    if (inputComplete || outputComplete) {
      final primaryIsInput = inputComplete;
      final otherAmount = primaryIsInput
          ? transaction.outputAmount
          : transaction.inputAmount;
      final otherAsset = primaryIsInput
          ? transaction.outputAsset
          : transaction.inputAsset;
      final primaryAsset = primaryIsInput
          ? transaction.inputAsset
          : transaction.outputAsset;
      if (otherAmount != null &&
          otherAsset != null &&
          otherAsset != primaryAsset) {
        // The counter amount of a pending transaction is not final before it is executed.
        // A sale pays out its counter amount, so it carries the same label as the finished sale.
        final isPayout = transaction.type == .sell && primaryIsInput;
        addField(
          '${isPayout ? s.payoutIn : s.amountIn} $otherAsset',
          '${s.approximately} ${otherAmount.toStringAsFixed(2)}',
        );
      }
    }

    return rows;
  }
}

class _TransactionDetailField extends StatelessWidget {
  const _TransactionDetailField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: RealUnitColors.realUnitBlue,
            ),
          ),
          SelectableText(
            value,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
