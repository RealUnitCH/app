import 'package:flutter/material.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_cancel_action.dart';
import 'package:realunit_wallet/widgets/scrollable_actions_layout.dart';

/// Hosts [PendingTransactionCancelAction] as a page under the title `Kauf`
/// with the action in its sticky action block.
///
/// The pending transaction detail page does not mount the action yet (it
/// waits for the `FEATURE_ENV` wiring of `AppFeature.cancelBuyQuote`), so the
/// tests and baselines of the action, its confirm sheet and its messages
/// render it in this host.
class PendingTransactionCancelHost extends StatelessWidget {
  const PendingTransactionCancelHost({super.key, required this.quoteId});

  final String quoteId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).transactionBuy)),
      body: SafeArea(
        child: ScrollableActionsLayout(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          body: const SizedBox.shrink(),
          actions: [PendingTransactionCancelAction(quoteId: quoteId)],
        ),
      ),
    );
  }
}
