import 'package:flutter/material.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/styles/colors.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';
import 'package:realunit_wallet/widgets/handlebars.dart';
import 'package:realunit_wallet/widgets/scrollable_actions_layout.dart';

/// Asks whether the pending buy quote should be cancelled. Pops `true` when
/// the customer confirms and `false` when they keep the quote.
Future<bool?> showCancelQuoteConfirmSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const CancelQuoteConfirmSheet(),
  );
}

class CancelQuoteConfirmSheet extends StatelessWidget {
  const CancelQuoteConfirmSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Handlebars.horizontal(
              context,
              margin: const EdgeInsets.only(top: 5),
              width: 36,
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.9,
              ),
              child: ScrollableActionsLayout(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
                body: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Text(
                    S.of(context).pendingTransactionDeactivateConfirm,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: RealUnitColors.neutral500,
                    ),
                  ),
                ),
                actions: [
                  AppFilledButton(
                    label: S.of(context).pendingTransactionDeactivate,
                    onPressed: () => Navigator.of(context).pop(true),
                  ),
                  AppFilledButton(
                    variant: FilledButtonVariant.secondary,
                    label: S.of(context).pendingTransactionKeepQuote,
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
