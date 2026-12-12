part of 'pending_transaction_detail_cubit.dart';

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
  /// The API's own error text. Empty when the failure carries none (transport
  /// error, non-JSON body); the page then shows its generic sentence.
  final String message;

  const PendingTransactionDetailFailure({required this.message});

  @override
  List<Object?> get props => [message];
}
