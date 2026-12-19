import 'dart:developer' as developer;

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_buy_payment_info_service.dart';

part 'pending_transaction_detail_state.dart';

class PendingTransactionDetailCubit extends Cubit<PendingTransactionDetailState> {
  final RealUnitBuyPaymentInfoService _buyPaymentInfoService;

  PendingTransactionDetailCubit(RealUnitBuyPaymentInfoService buyPaymentInfoService)
    : _buyPaymentInfoService = buyPaymentInfoService,
      super(const PendingTransactionDetailInitial());

  /// Asks the API to cancel the buy quote [idOrUid]. The API decides whether
  /// the quote can still be cancelled; a refusal ends in
  /// [PendingTransactionDetailFailure] with the reason the API gave.
  Future<void> deactivate(String idOrUid) async {
    if (state is PendingTransactionDetailLoading) return;

    emit(const PendingTransactionDetailLoading());
    try {
      await _buyPaymentInfoService.deactivateQuote(idOrUid);
      if (isClosed) return;
      emit(const PendingTransactionDetailSuccess());
    } catch (e) {
      developer.log(e.toString(), name: '$PendingTransactionDetailCubit');
      if (isClosed) return;
      emit(PendingTransactionDetailFailure(reason: failureReasonOf(e)));
    }
  }

  /// The reason of a failed `PUT /v1/realunit/buy/:id/deactivate`, from the
  /// API's status code. Its two 409 answers differ only in their text:
  /// `Transaction request is already completed` and `... already deactivated`.
  static CancelQuoteFailureReason failureReasonOf(Object error) {
    if (error is! ApiException) return CancelQuoteFailureReason.unknown;
    return switch (error.statusCode) {
      409 when error.message.toLowerCase().contains('completed') => CancelQuoteFailureReason.alreadyPaid,
      409 => CancelQuoteFailureReason.alreadyCancelled,
      400 => CancelQuoteFailureReason.notEligible,
      403 || 404 => CancelQuoteFailureReason.notFound,
      _ => CancelQuoteFailureReason.unknown,
    };
  }
}
