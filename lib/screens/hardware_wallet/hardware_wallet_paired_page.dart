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
/// that cannot be read, a switch that fails or one that has not stored the
/// BitBox as the current wallet within [timeout] shows
/// [S.hardwareWalletSwitchFailed] instead of leaving the button without an
/// answer; the software wallet then stays current, because a timed-out switch
/// is withdrawn ([SwitchWalletEvent.mayStore]) and cannot store the BitBox
/// later. Once the BitBox is stored the switch is no longer timed out: the
/// page waits for it to finish and opens KYC. A BitBox that is open already is
/// not switched again: a switch clears its sign-in signature, and the device
/// would have to confirm the sign-in once more.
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
    if (homeBloc.state.openWallet?.id != bitbox.id) {
      await _switchToBitbox(homeBloc, bitbox.id, timeout);
    }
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
  unawaited(context.pushNamed(AppRoutes.kyc));
}

Future<void> _switchToBitbox(HomeBloc homeBloc, int id, Duration timeout) async {
  final switched = Completer<void>();
  var withdrawn = false;
  var stored = false;
  homeBloc.add(
    SwitchWalletEvent(
      id,
      completer: switched,
      // Runs synchronously right before the id is stored, so it and the
      // timeout below never interleave.
      mayStore: () {
        if (withdrawn) return false;
        stored = true;
        return true;
      },
    ),
  );
  try {
    await switched.future.timeout(timeout);
  } on TimeoutException {
    if (!stored) {
      withdrawn = true;
      // The withdrawn switch fails later; nobody waits for it any more.
      switched.future.ignore();
      rethrow;
    }
    await switched.future;
  }
}
