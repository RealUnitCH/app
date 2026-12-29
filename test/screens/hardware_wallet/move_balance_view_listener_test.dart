import 'dart:async';

import 'package:flutter/material.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/connect_bitbox_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/cubit/move_balance_cubit.dart';
import 'package:realunit_wallet/screens/hardware_wallet/move_balance_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';

import '../../helper/helper.dart';

class _MockMoveBalanceCubit extends MockCubit<MoveBalanceState> implements MoveBalanceCubit {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockDfxKycService extends Mock implements DfxKycService {}

void main() {
  late _MockMoveBalanceCubit cubit;
  late MockHomeBloc homeBloc;
  late MockWalletService walletService;
  late StreamController<MoveBalanceState> states;

  setUpAll(() {
    registerFallbackValue(const DeleteCurrentWalletEvent());
  });

  setUp(() async {
    await GetIt.instance.reset();
    walletService = MockWalletService();
    final bitboxService = _MockBitboxService();
    when(() => bitboxService.getAllUsbDevices()).thenAnswer((_) async => []);
    when(() => bitboxService.startScan()).thenAnswer((_) async => true);
    GetIt.instance.registerSingleton<WalletService>(walletService);
    GetIt.instance.registerSingleton<BitboxService>(bitboxService);
    GetIt.instance.registerSingleton<DfxKycService>(_MockDfxKycService());

    homeBloc = MockHomeBloc();
    whenListen(homeBloc, const Stream<HomeState>.empty(), initialState: const HomeState());

    cubit = _MockMoveBalanceCubit();
    states = StreamController<MoveBalanceState>.broadcast();
    addTearDown(states.close);
    const initial = MoveBalanceInitial(softwareBalance: 10, bitboxBalance: 4);
    when(() => cubit.state).thenReturn(initial);
    whenListen(cubit, states.stream, initialState: initial);
    when(() => cubit.retryAfterConnection()).thenAnswer((_) async {});
    when(() => cubit.continueAfterRegistration()).thenAnswer((_) async {});
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  Future<GoRouter> pumpView(WidgetTester tester, {bool settle = true}) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => BlocProvider<MoveBalanceCubit>.value(
            value: cubit,
            child: const MoveBalanceView(),
          ),
        ),
        GoRoute(
          path: '/kyc',
          name: AppRoutes.kyc,
          builder: (_, _) => const Scaffold(body: Text('route:kyc')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      BlocProvider<HomeBloc>.value(
        value: homeBloc,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: S.delegate.supportedLocales,
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
    return router;
  }

  Future<void> emit(WidgetTester tester, MoveBalanceState state) async {
    when(() => cubit.state).thenReturn(state);
    states.add(state);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('a dropped BitBox opens the reconnect sheet that reuses the paired row, '
      'and a finished pairing retries', (tester) async {
    final bitbox = MockBitboxWallet();
    when(() => cubit.reattachBitbox()).thenAnswer((_) async => bitbox);
    await pumpView(tester);

    await emit(tester, const MoveBalanceDisconnected());

    final page = tester.widget<ConnectBitboxPage>(find.byType(ConnectBitboxPage));
    expect(await page.acquireWallet!(), same(bitbox));
    verify(() => cubit.reattachBitbox()).called(1);
    verifyNever(() => walletService.existingBitboxWallet());
    verifyNever(() => cubit.retryAfterConnection());

    page.onFinish(bitbox);
    await tester.pumpAndSettle();

    verify(() => cubit.retryAfterConnection()).called(1);
    expect(find.byType(ConnectBitboxPage), findsNothing);
  });

  testWidgets('a reconnect sheet closed without pairing does not retry, '
      'and the page offers to open it again', (tester) async {
    await pumpView(tester);

    await emit(tester, const MoveBalanceDisconnected());
    Navigator.of(tester.element(find.byType(ConnectBitboxPage))).pop();
    await tester.pumpAndSettle();

    verifyNever(() => cubit.retryAfterConnection());
    expect(find.byType(ConnectBitboxPage), findsNothing);
    expect(find.text(S.current.bitboxDisconnectedTitle), findsOneWidget);
    expect(find.text(S.current.bitboxDisconnectedDescription), findsOneWidget);

    await tester.tap(find.text(S.current.bitboxReconnect));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    tester
        .widget<ConnectBitboxPage>(find.byType(ConnectBitboxPage))
        .onFinish(MockBitboxWallet());
    await tester.pumpAndSettle();

    verify(() => cubit.retryAfterConnection()).called(1);
  });

  Future<void> pumpWithState(WidgetTester tester, MoveBalanceState state) async {
    when(() => cubit.state).thenReturn(state);
    whenListen(cubit, const Stream<MoveBalanceState>.empty(), initialState: state);
    // The activity indicator never settles.
    await pumpView(tester, settle: false);
  }

  testWidgets('confirming a move to the BitBox says the shares are being sent', (tester) async {
    await pumpWithState(
      tester,
      const MoveBalanceConfirming(MoveBalanceDirection.softwareToBitbox),
    );

    expect(find.text(S.current.moveBalanceConfirmingSoftware), findsOneWidget);
    expect(find.text(S.current.moveBalanceConfirmingBitbox), findsNothing);
  });

  testWidgets('confirming a move from the BitBox asks to confirm on the device', (tester) async {
    await pumpWithState(
      tester,
      const MoveBalanceConfirming(MoveBalanceDirection.bitboxToSoftware),
    );

    expect(find.text(S.current.moveBalanceConfirmingBitbox), findsOneWidget);
    expect(find.text(S.current.moveBalanceConfirmingSoftware), findsNothing);
  });

  testWidgets('a required registration shows the app text, not the raw API message', (
    tester,
  ) async {
    await pumpWithState(tester, const MoveBalanceRegistrationRequired('Please register first'));

    expect(find.text(S.current.moveBalanceRegistrationRequired), findsOneWidget);
    expect(find.text('Please register first'), findsNothing);
  });

  testWidgets('a required registration opens KYC and continues after it', (tester) async {
    final router = await pumpView(tester);

    await emit(tester, const MoveBalanceRegistrationRequired('Register first'));
    await tester.pumpAndSettle();

    expect(find.text('route:kyc'), findsOneWidget);
    verifyNever(() => cubit.continueAfterRegistration());

    router.pop();
    await tester.pumpAndSettle();

    verify(() => cubit.continueAfterRegistration()).called(1);
  });

  group('quote', () {
    MoveBalanceQuoteReady quote({required bool ethPaysGas}) => MoveBalanceQuoteReady(
      direction: ethPaysGas
          ? MoveBalanceDirection.bitboxToSoftware
          : MoveBalanceDirection.softwareToBitbox,
      recipient: '0x0000000000000000000000000000000000000001',
      amount: 4,
      networkFeeRealu: ethPaysGas ? 0 : 1,
      ethPaysGas: ethPaysGas,
      softwareBalance: 10,
      bitboxBalance: 4,
    );

    testWidgets('from the BitBox says ETH pays the gas and shows no REALU fee', (tester) async {
      await pumpWithState(tester, quote(ethPaysGas: true));

      expect(find.text(S.current.moveBalanceEthPaysGas), findsOneWidget);
      expect(find.text('${S.current.fee}: 0 REALU'), findsNothing);
    });

    testWidgets('from the software wallet shows the REALU fee', (tester) async {
      await pumpWithState(tester, quote(ethPaysGas: false));

      expect(find.text('${S.current.fee}: 1 REALU'), findsOneWidget);
      expect(find.text(S.current.moveBalanceEthPaysGas), findsNothing);
    });
  });

  group('register BitBox address', () {
    for (final (name, state, offered) in [
      ('a failed load', const MoveBalanceFailure('Network error'), false),
      (
        'a failed prepare from the software wallet',
        const MoveBalanceFailure('nope', direction: MoveBalanceDirection.softwareToBitbox),
        false,
      ),
      (
        'a failed move from the software wallet',
        const MoveBalanceFailure(
          'relay failed',
          canRetry: true,
          direction: MoveBalanceDirection.softwareToBitbox,
        ),
        false,
      ),
      (
        'a failed prepare from the BitBox',
        const MoveBalanceFailure('blocked', direction: MoveBalanceDirection.bitboxToSoftware),
        true,
      ),
      (
        'a failed broadcast from the BitBox',
        const MoveBalanceFailure(
          'broadcast failed',
          canRetry: true,
          direction: MoveBalanceDirection.bitboxToSoftware,
        ),
        true,
      ),
      (
        'a local failure from the BitBox side',
        const MoveBalanceFailure('', reason: MoveBalanceFailureReason.bitboxEmpty),
        false,
      ),
    ]) {
      testWidgets('${offered ? 'is offered' : 'is not offered'} after $name', (tester) async {
        await pumpWithState(tester, state);

        expect(
          find.text(S.current.hardwareWalletRegisterAddress),
          offered ? findsOneWidget : findsNothing,
        );
        expect(find.text(S.current.retry), state.canRetry ? findsOneWidget : findsNothing);
      });
    }
  });
}
