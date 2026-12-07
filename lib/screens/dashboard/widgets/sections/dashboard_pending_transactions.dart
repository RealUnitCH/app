import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/screens/dashboard/bloc/pending_transactions_cubit.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_detail_page.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_row.dart';
import 'package:realunit_wallet/styles/colors.dart';

class DashboardPendingTransactionsView extends StatelessWidget {
  const DashboardPendingTransactionsView({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<PendingTransactionsCubit, List<TransactionDto>>(
      builder: (context, transactions) {
        if (transactions.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: .start,
          spacing: 8.0,
          children: [
            Text(
              S.of(context).pendingTransactions,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: RealUnitColors.neutral500,
              ),
            ),
            Container(
              padding: const .all(12),
              decoration: BoxDecoration(
                color: RealUnitColors.basic.white,
                borderRadius: .circular(16.0),
              ),
              child: Column(
                spacing: 12.0,
                children: transactions
                    .map(
                      (t) => PendingTransactionRow(
                        transaction: t,
                        onTap: () async {
                          // Read before the await: the list can unmount while
                          // the detail page is open, the cubit outlives it.
                          final pending = context.read<PendingTransactionsCubit>();
                          final cancelledQuoteId = await openPendingTransactionDetail(context, t);
                          await pending.applyDetailReturn(cancelledQuoteId);
                        },
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        );
      },
    );
  }
}
