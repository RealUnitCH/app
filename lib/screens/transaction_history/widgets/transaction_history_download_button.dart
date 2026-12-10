import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/models/transaction.dart';
import 'package:realunit_wallet/packages/io/pdf_document.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_pdf_service.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/transaction_history/cubits/multi_receipt/transaction_history_multi_receipt_cubit.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/styles/colors.dart';

class TransactionHistoryDownloadButton extends StatelessWidget {
  final List<Transaction> transactions;

  const TransactionHistoryDownloadButton({super.key, required this.transactions});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) => TransactionHistoryMultiReceiptCubit(
        getIt<RealUnitPdfService>(),
      ),
      child: TransactionHistoryDownloadButtonView(
        transactions: transactions,
      ),
    );
  }
}

/// DFX Beleg PDF is buy/sell only. Prize rows already show Anzahl, Datum
/// and frozen CHF on the history line (Offerte Punkt 2) and have no DFX id.
List<String> receiptTxIdsForDownload(Iterable<Transaction> transactions) {
  final seen = <String>{};
  final hashes = <String>[];
  for (final t in transactions) {
    if (t.type == TransactionTypes.referralPayout) continue;
    final hash = t.onChainTxHash;
    if (seen.add(hash.toLowerCase())) hashes.add(hash);
  }
  return hashes;
}

/// History event ids of the selected rows for the multi receipt, each once.
/// Prize rows are left out like in [receiptTxIdsForDownload]; rows without
/// an id add nothing, so their hash falls back to its first event.
List<String> receiptEventIdsForDownload(Iterable<Transaction> transactions) {
  final ids = <String>{};
  for (final transaction in transactions) {
    if (transaction.type == TransactionTypes.referralPayout) continue;
    final id = transaction.eventId;
    if (id != null) ids.add(id);
  }
  return ids.toList();
}

class TransactionHistoryDownloadButtonView extends StatelessWidget {
  final List<Transaction> transactions;

  const TransactionHistoryDownloadButtonView({super.key, required this.transactions});

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<TransactionHistoryMultiReceiptCubit, TransactionHistoryMultiReceiptState>(
      listener: (context, state) async {
        if (state is TransactionHistoryMultiReceiptFailure) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.message),
              backgroundColor: RealUnitColors.status.red600,
            ),
          );
        }
        if (state is TransactionHistoryMultiReceiptSuccess) {
          await openPdfDocument(state.receiptPath);
        }
      },
      builder: (context, state) {
        final transactionsIds = receiptTxIdsForDownload(transactions);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Text(
                S.of(context).pdf,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  height: 16 / 12,
                  color: RealUnitColors.neutral500,
                ),
              ),
            ),
            state is TransactionHistoryMultiReceiptLoading
                ? Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: RealUnitColors.realUnitBlue,
                      borderRadius: BorderRadius.circular(12.0),
                    ),
                    child: CircularProgressIndicator(
                      padding: const EdgeInsets.all(12.0),
                      strokeWidth: 1.5,
                      color: RealUnitColors.basic.white,
                    ),
                  )
                : transactionsIds.isNotEmpty
                ? GestureDetector(
                    onTap: () =>
                        context.read<TransactionHistoryMultiReceiptCubit>().generateReceipt(
                          transactionsIds,
                          eventIds: receiptEventIdsForDownload(transactions),
                          currency: context.read<SettingsBloc>().state.currency,
                          language: context.read<SettingsBloc>().state.language,
                        ),
                    child: Container(
                      height: 44,
                      width: 44,
                      decoration: BoxDecoration(
                        color: RealUnitColors.realUnitBlue,
                        borderRadius: BorderRadius.circular(12.0),
                      ),
                      child: Icon(
                        Icons.file_download_outlined,
                        color: RealUnitColors.basic.white,
                      ),
                    ),
                  )
                : Container(
                    height: 44,
                    width: 44,
                    decoration: BoxDecoration(
                      color: RealUnitColors.neutral300,
                      borderRadius: BorderRadius.circular(12.0),
                    ),
                    child: Icon(
                      Icons.file_download_outlined,
                      color: RealUnitColors.basic.white,
                    ),
                  ),
          ],
        );
      },
    );
  }
}
