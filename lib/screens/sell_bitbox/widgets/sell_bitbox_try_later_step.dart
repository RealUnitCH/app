import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/screens/sell_bitbox/cubit/sell_bitbox_cubit.dart';
import 'package:realunit_wallet/styles/colors.dart';

/// The API refused the sell with a 409 the flow cannot resolve itself (see
/// [SellBitboxTryLater]): the seller is asked to try again later.
class SellBitboxTryLaterStep extends StatelessWidget {
  const SellBitboxTryLaterStep({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: .center,
      spacing: 24,
      children: [
        const Icon(Icons.schedule_rounded, size: 48, color: RealUnitColors.realUnitBlue),
        Text(
          S.of(context).sellBitboxTryLaterTitle,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: .bold),
          textAlign: .center,
        ),
        Text(
          S.of(context).sellBitboxTryLaterDescription,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: RealUnitColors.neutral500),
          textAlign: .center,
        ),
        FilledButton(
          onPressed: () => context.read<SellBitboxCubit>().retryLater(),
          child: Text(S.of(context).retry),
        ),
      ],
    );
  }
}
