part of 'pending_transaction_detail_cubit.dart';

/// Why the API refused or the call failed. The page shows one localized
/// sentence per reason and never the API's own text.
enum CancelQuoteFailureReason {
  /// 409: the quote is already paid (the payment arrived first) or already
  /// cancelled (for example by an earlier attempt whose answer did not
  /// arrive). The API does not yet tell the two apart by an error code.
  alreadyClosed,

  /// 400: the quote is not a REALU bank-buy quote.
  notEligible,

  /// 403 or 404: the API does not find the quote for this account.
  notFound,

  /// Anything else: a network error, a timeout, another status.
  unknown,
}

sealed class PendingTransactionDetailState extends Equatable {
  const PendingTransactionDetailState();

  @override
  List<Object?> get props => [];
}

final class PendingTransactionDetailInitial extends PendingTransactionDetailState {
  const PendingTransactionDetailInitial();
}

final class PendingTransactionDetailLoading extends PendingTransactionDetailState {
  const PendingTransactionDetailLoading();
}

final class PendingTransactionDetailSuccess extends PendingTransactionDetailState {
  const PendingTransactionDetailSuccess();
}

final class PendingTransactionDetailFailure extends PendingTransactionDetailState {
  final CancelQuoteFailureReason reason;

  const PendingTransactionDetailFailure({required this.reason});

  @override
  List<Object?> get props => [reason];
}
