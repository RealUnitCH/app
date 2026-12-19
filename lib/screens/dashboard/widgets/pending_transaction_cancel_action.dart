import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/screens/dashboard/cubits/pending_transaction_detail/pending_transaction_detail_cubit.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/cancel_quote_confirm_sheet.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

/// The reference to cancel [transaction] with, or `null` when it is no quote
/// the customer can withdraw: only a buy that still waits for the bank payment
/// and carries a `TransactionDto.quoteReference` qualifies.
///
/// This is a local rule: the API exposes no capability for cancelling, and it
/// stays the authority by refusing every other quote (400, shown as
/// `pendingTransactionDeactivateNotEligible`).
String? cancellableQuoteReference(TransactionDto transaction) {
  if (transaction.type != TransactionType.buy ||
      transaction.state != TransactionState.waitingForPayment) {
    return null;
  }
  return transaction.quoteReference;
}

/// The `Angebot stornieren` button of a pending buy quote.
///
/// No page mounts it yet: it becomes visible only once the builds know their
/// environment and the pending transaction detail page shows it behind
/// `AppFeature.cancelBuyQuote`.
///
/// Asks for confirmation in [CancelQuoteConfirmSheet], then lets
/// [PendingTransactionDetailCubit] call the API. On success the page pops with
/// [quoteId], so the dashboard drops that row; on failure a snackbar shows one
/// localized sentence per [CancelQuoteFailureReason], never the API's own
/// text. The page cannot be left while the call is running.
class PendingTransactionCancelAction extends StatelessWidget {
  const PendingTransactionCancelAction({super.key, required this.quoteId});

  /// The quote's reference, see `TransactionDto.quoteReference`.
  final String quoteId;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<PendingTransactionDetailCubit, PendingTransactionDetailState>(
      listener: (context, state) {
        if (state is PendingTransactionDetailSuccess) {
          context.pop(quoteId);
        }
        if (state is PendingTransactionDetailFailure) {
          final s = S.of(context);
          final text = switch (state.reason) {
            CancelQuoteFailureReason.alreadyPaid => s.pendingTransactionDeactivateAlreadyPaid,
            CancelQuoteFailureReason.alreadyCancelled => s.pendingTransactionDeactivateAlreadyCancelled,
            CancelQuoteFailureReason.notEligible => s.pendingTransactionDeactivateNotEligible,
            CancelQuoteFailureReason.notFound => s.pendingTransactionDeactivateNotFound,
            CancelQuoteFailureReason.unknown => s.pendingTransactionDeactivateFailed,
          };
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
        }
      },
      builder: (context, state) {
        final loading = state is PendingTransactionDetailLoading;
        return PopScope(
          canPop: !loading,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: AppFilledButton(
              variant: FilledButtonVariant.secondary,
              label: S.of(context).pendingTransactionDeactivate,
              state: loading ? .loading : .idle,
              onPressed: () => _confirmAndCancel(context),
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmAndCancel(BuildContext context) async {
    final cubit = context.read<PendingTransactionDetailCubit>();
    final confirmed = await showCancelQuoteConfirmSheet(context);
    if (confirmed != true) return;
    await cubit.deactivate(quoteId);
  }
}
