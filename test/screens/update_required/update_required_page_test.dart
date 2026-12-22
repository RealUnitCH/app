import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/io/installer_package_port.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/models/client_policy/real_unit_client_policy.dart';
import 'package:realunit_wallet/packages/utils/marketing_version.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/update_required/bloc/client_policy_cubit.dart';
import 'package:realunit_wallet/screens/update_required/update_required_page.dart';

import '../../helper/helper.dart';

class _MockClientPolicyCubit extends MockCubit<ClientPolicyState>
    implements ClientPolicyCubit {}

class _GatedInstallerPackage implements InstallerPackagePort {
  final answer = Completer<String?>();

  @override
  Future<String?> readInstallerPackage() => answer.future;
}

void main() {
  final AppStore appStore = MockAppStore();

  setUpAll(() => GetIt.instance.registerSingleton<AppStore>(appStore));
  tearDownAll(() async => GetIt.instance.reset());

  testWidgets('drops an installer answer that arrives after the page is gone', (tester) async {
    when(() => appStore.isWalletLoaded).thenReturn(false);
    final home = MockHomeBloc();
    when(() => home.state).thenReturn(const HomeState(hasWallet: false));
    final policy = _MockClientPolicyCubit();
    const loaded = ClientPolicyLoaded(
      RealUnitClientPolicy(severity: ClientPolicySeverity.hard),
    );
    when(() => policy.state).thenReturn(loaded);
    whenListen(policy, const Stream<ClientPolicyState>.empty(), initialState: loaded);
    final installer = _GatedInstallerPackage();

    await tester.pumpApp(
      MultiBlocProvider(
        providers: [
          BlocProvider<ClientPolicyCubit>.value(value: policy),
          BlocProvider<HomeBloc>.value(value: home),
        ],
        child: UpdateRequiredPage(installerPackage: installer),
      ),
    );
    expect(find.byType(UpdateRequiredPage), findsOneWidget);
    await tester.pumpApp(const Scaffold(body: SizedBox()));
    expect(find.byType(UpdateRequiredPage), findsNothing);

    installer.answer.complete('com.android.vending');
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
