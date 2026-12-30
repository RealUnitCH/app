import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/account_sync.dart';

/// Hands the wallet transitions of the [HomeBloc] above it to [accountSync]:
/// a wallet opening ([AccountSync.onOpened]), one wallet replaced by another
/// without a closed gap ([AccountSync.onSwitched]) and the wallet closing
/// ([AccountSync.onClosed]).
///
/// Extracted from [WalletApp] so the wiring can be tested without pumping the
/// full app.
class AccountSyncListener extends StatelessWidget {
  const AccountSyncListener({super.key, required this.accountSync, required this.child});

  final AccountSync accountSync;
  final Widget child;

  @override
  Widget build(BuildContext context) => MultiBlocListener(
    listeners: [
      BlocListener<HomeBloc, HomeState>(
        listenWhen: (previous, current) =>
            previous.openWallet == null && current.openWallet != null,
        listener: (context, homeState) => accountSync.onOpened(homeState.openWallet),
      ),
      BlocListener<HomeBloc, HomeState>(
        listenWhen: (previous, current) =>
            previous.openWallet != null &&
            current.openWallet != null &&
            !identical(previous.openWallet, current.openWallet),
        listener: (context, homeState) => accountSync.onSwitched(homeState.openWallet),
      ),
      BlocListener<HomeBloc, HomeState>(
        listenWhen: (previous, current) =>
            previous.openWallet != null && current.openWallet == null,
        listener: (context, _) => accountSync.onClosed(),
      ),
    ],
    child: child,
  );
}
