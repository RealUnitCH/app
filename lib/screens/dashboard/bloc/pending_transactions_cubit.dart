import 'dart:developer' as developer show log;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';

class PendingTransactionsCubit extends Cubit<List<TransactionDto>> {
  PendingTransactionsCubit(this._transactionHistoryService) : super([]) {
    _loadPendingTransactions();
  }

  final TransactionHistoryService _transactionHistoryService;
  int _loadGeneration = 0;

  Future<void> reload() => _loadPendingTransactions();

  /// Called when the detail page of a pending transaction closes.
  /// [cancelledQuoteId] is the buy quote the customer cancelled there; its row
  /// leaves the list at once, so a failed reload cannot bring it back.
  Future<void> applyDetailReturn(String? cancelledQuoteId) async {
    if (isClosed) return;
    if (cancelledQuoteId != null) {
      emit(
        state.where((t) => (t.id?.toString() ?? t.uid) != cancelledQuoteId).toList(),
      );
    }
    await reload();
  }

  /// A failed load keeps the rows already shown. Only the newest load may
  /// emit, so a slow earlier answer cannot restore a cancelled row.
  Future<void> _loadPendingTransactions() async {
    final generation = ++_loadGeneration;
    try {
      final transactions = await _transactionHistoryService.fetchPendingTransactions();
      if (isClosed || generation != _loadGeneration) return;
      emit(transactions);
    } catch (e) {
      developer.log('Failed to load pending transactions: $e', name: '$PendingTransactionsCubit');
    }
  }
}
