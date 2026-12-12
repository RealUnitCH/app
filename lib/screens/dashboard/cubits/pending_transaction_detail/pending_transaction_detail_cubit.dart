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
  /// [PendingTransactionDetailFailure] with the API's own message.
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
      emit(
        PendingTransactionDetailFailure(
          message: e is ApiException ? ApiException.userFacingMessage(e) : '',
        ),
      );
    }
  }
}
