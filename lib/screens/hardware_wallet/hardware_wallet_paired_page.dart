import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';
import 'package:realunit_wallet/widgets/scrollable_actions_layout.dart';

class HardwareWalletPairedPage extends StatelessWidget {
  const HardwareWalletPairedPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.hardwareWalletPairedTitle)),
      body: SafeArea(
        child: Padding(
          padding: const .symmetric(horizontal: 20, vertical: 16),
          child: ScrollableActionsLayout(
            body: Text(
              s.hardwareWalletPairedBody,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            actions: [
              AppFilledButton(
                label: s.hardwareWalletRegisterAddress,
                onPressed: () => registerBitboxAddress(context),
              ),
              AppFilledButton(
                label: s.next,
                variant: FilledButtonVariant.secondary,
                onPressed: () => context.goNamed(AppRoutes.dashboard),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How long the switch to the BitBox may take before the user sees that it
/// failed.
const registerBitboxSwitchTimeout = Duration(seconds: 20);

/// Makes the paired BitBox the current wallet and opens KYC for it. A list
/// that cannot be read, a switch that fails or one that does not finish within
/// [timeout] shows [S.hardwareWalletSwitchFailed] instead of leaving the
/// button without an answer.
Future<void> registerBitboxAddress(
  BuildContext context, {
  Duration timeout = registerBitboxSwitchTimeout,
}) async {
  final homeBloc = context.read<HomeBloc>();
  try {
    final wallets = await getIt<WalletService>().listWallets();
    AWallet? bitbox;
    for (final wallet in wallets) {
      if (wallet.walletType == WalletType.bitbox) {
        bitbox = wallet;
        break;
      }
    }
    if (bitbox == null) {
      throw StateError('No paired BitBox');
    }
    final switched = Completer<void>();
    homeBloc.add(SwitchWalletEvent(bitbox.id, completer: switched));
    await switched.future.timeout(timeout);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context).hardwareWalletSwitchFailed)),
      );
    }
    return;
  }
  if (!context.mounted) {
    return;
  }
  context.pushNamed(AppRoutes.kyc);
}
