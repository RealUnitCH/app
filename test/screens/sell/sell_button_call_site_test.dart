// Guards the two `showModalBottomSheet(isScrollControlled: true)` call sites in
// sell_button.dart (SellConfirmSheet and SellExecutedSheet). No existing test mounts the real
// SellButton and drives its BlocConsumer listener, so dropping either flag would regress
// silently. See sell_sheets_responsive_matrix_test.dart's own note that its matrix "does NOT
// exercise the real SellButton widget, so it cannot detect a regression at that call site
// itself — only the behavior the call site depends on." This test closes that gap.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/bank_account/bank_account.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/eip7702/eip7702_data_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/real_unit_sell_payment_info_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/sell_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_sell_payment_info_service.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/sell/cubits/sell_converter/sell_converter_cubit.dart';
import 'package:realunit_wallet/screens/sell/cubits/sell_payment_info/sell_payment_info_cubit.dart';
import 'package:realunit_wallet/screens/sell/widgets/sell_button.dart';
import 'package:realunit_wallet/screens/sell/widgets/sell_confirm_sheet.dart';
import 'package:realunit_wallet/screens/sell/widgets/sell_executed_sheet.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/styles/themes.dart';

import '../../helper/bitbox_reconnect_sheet.dart';

class _MockSellPaymentInfoCubit extends MockCubit<SellPaymentInfoState>
    implements SellPaymentInfoCubit {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState> implements SettingsBloc {}

class _MockSellConverterCubit extends MockCubit<SellConverterState>
    implements SellConverterCubit {}

class _MockRealUnitSellPaymentInfoService extends Mock
    implements RealUnitSellPaymentInfoService {}

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

/// Records every route pushed onto the navigator it observes, in order, so the test can
/// inspect the concrete [ModalBottomSheetRoute] instances `SellButton` pushes and pin their
/// `isScrollControlled` literal directly — the only reliable way to catch a regression at the
/// call site itself (rather than at some helper the call site merely depends on).
class _RouteCapturingObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushed = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    pushed.add(route);
  }
}

SellPaymentInfo _paymentInfoFixture() => const SellPaymentInfo(
  id: 42,
  eip7702: Eip7702Data(
    relayerAddress: '0x1',
    delegationManagerAddress: '0x2',
    delegatorAddress: '0x3',
    userNonce: 0,
    domain: Eip7702Domain(
      name: 'RealUnit',
      version: '1',
      chainId: 1,
      verifyingContract: '0x4',
    ),
    types: Eip7702Types(delegation: [], caveat: []),
    message: Eip7702Message(
      delegate: '0x5',
      delegator: '0x6',
      authority: '0x7',
      caveats: [],
      salt: 0,
    ),
    tokenAddress: '0x8',
    amountWei: '0',
    depositAddress: '0x9',
  ),
  amount: 100,
  exchangeRate: 1.0,
  rate: 1.0,
  beneficiary: BeneficiaryDto(iban: 'CH9300762011623852957'),
  estimatedAmount: 100.0,
  currency: Currency.chf,
  depositAddress: '0xA',
  tokenAddress: '0xB',
  chainId: 1,
  ethBalance: 0.01,
  requiredGasEth: 0.001,
);

void main() {
  late _MockSellPaymentInfoCubit sellPaymentInfoCubit;
  late _MockSellConverterCubit sellConverterCubit;
  late _MockSettingsBloc settingsBloc;

  late _MockHomeBloc homeBloc;

  setUpAll(() {
    registerFallbackValue(Currency.chf);
    GetIt.instance.registerSingleton<RealUnitSellPaymentInfoService>(
      _MockRealUnitSellPaymentInfoService(),
    );
    registerBitboxReconnectSheetDependencies();
  });

  tearDownAll(() async => GetIt.instance.reset());

  setUp(() {
    homeBloc = _MockHomeBloc();
    whenListen(homeBloc, const Stream<HomeState>.empty(), initialState: const HomeState());
    sellPaymentInfoCubit = _MockSellPaymentInfoCubit();
    sellConverterCubit = _MockSellConverterCubit();
    settingsBloc = _MockSettingsBloc();
    when(() => settingsBloc.state).thenReturn(const SettingsState());
    when(() => sellPaymentInfoCubit.state).thenReturn(const SellPaymentInfoInitial());
    when(() => sellConverterCubit.state).thenReturn(const SellConverterState());
  });

  Future<_RouteCapturingObserver> pumpSellButton(
    WidgetTester tester, {
    ValueChanged<String?>? onKycPushed,
    ValueChanged<Object?>? onSellBitboxPushed,
    BankAccount? bankAccount,
    String amount = '10',
  }) async {
    final observer = _RouteCapturingObserver();
    final router = GoRouter(
      observers: [observer],
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Center(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<HomeBloc>.value(value: homeBloc),
                  BlocProvider<SellPaymentInfoCubit>.value(value: sellPaymentInfoCubit),
                  BlocProvider<SellConverterCubit>.value(value: sellConverterCubit),
                ],
                child: SellButton(amount: amount, bankAccount: bankAccount),
              ),
            ),
          ),
        ),
        GoRoute(
          name: AppRoutes.sellBitbox,
          path: '/sellBitbox',
          builder: (_, state) {
            onSellBitboxPushed?.call(state.extra);
            return const Scaffold(body: Text('sell bitbox'));
          },
        ),
        GoRoute(
          name: AppRoutes.kyc,
          path: '/kyc',
          builder: (_, state) {
            onKycPushed?.call(state.uri.queryParameters['context']);
            return const Scaffold(body: Text('kyc'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: settingsBloc,
        child: MaterialApp.router(
          theme: realUnitTheme,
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
    await tester.pumpAndSettle();
    return observer;
  }

  group('$SellButton call sites', () {
    testWidgets(
      'shows SellConfirmSheet with isScrollControlled: true on SellPaymentInfoSuccess',
      (tester) async {
        whenListen(
          sellPaymentInfoCubit,
          Stream.value(SellPaymentInfoSuccess(_paymentInfoFixture(), isBitbox: false)),
          initialState: const SellPaymentInfoInitial(),
        );

        final observer = await pumpSellButton(tester);

        expect(find.byType(SellConfirmSheet), findsOneWidget);

        final modalRoutes = observer.pushed.whereType<ModalBottomSheetRoute<dynamic>>().toList();
        expect(
          modalRoutes,
          hasLength(1),
          reason: 'Expected exactly one modal bottom sheet (SellConfirmSheet) to have been '
              'pushed.',
        );
        expect(
          modalRoutes.first.isScrollControlled,
          isTrue,
          reason: 'sell_button.dart must push SellConfirmSheet with isScrollControlled: true.',
        );
      },
    );

    testWidgets(
      'shows SellExecutedSheet with isScrollControlled: true after the confirm sheet '
      'resolves with true',
      (tester) async {
        whenListen(
          sellPaymentInfoCubit,
          Stream.value(SellPaymentInfoSuccess(_paymentInfoFixture(), isBitbox: false)),
          initialState: const SellPaymentInfoInitial(),
        );

        final observer = await pumpSellButton(tester);

        final confirmRoute = observer.pushed.whereType<ModalBottomSheetRoute<dynamic>>().single;

        // Resolve the confirm sheet's route with `true` directly on the Navigator that owns
        // it — equivalent to the user completing the real SellConfirmCubit flow
        // (SellConfirmSuccess -> context.pop(true)) without depending on that internal flow
        // (which needs a live response from RealUnitSellPaymentInfoService.confirmPayment).
        // This isolates the assertion to the call-site literal in sell_button.dart, which is
        // the only thing this test is meant to guard.
        confirmRoute.navigator!.pop(true);
        await tester.pumpAndSettle();

        expect(find.byType(SellExecutedSheet), findsOneWidget);

        final modalRoutes = observer.pushed.whereType<ModalBottomSheetRoute<dynamic>>().toList();
        expect(
          modalRoutes,
          hasLength(2),
          reason: 'Expected a second modal bottom sheet (SellExecutedSheet) to have been '
              'pushed after the confirm sheet resolved with true.',
        );
        expect(
          modalRoutes.last.isScrollControlled,
          isTrue,
          reason: 'sell_button.dart must push SellExecutedSheet with isScrollControlled: true.',
        );
      },
    );
  });

  group('$SellButton BitBox', () {
    testWidgets('a BitBox quote opens the sell BitBox route with that quote, no confirm sheet', (
      tester,
    ) async {
      final info = _paymentInfoFixture();
      whenListen(
        sellPaymentInfoCubit,
        Stream.value(SellPaymentInfoSuccess(info, isBitbox: true)),
        initialState: const SellPaymentInfoInitial(),
      );

      Object? pushedExtra;
      final observer = await pumpSellButton(
        tester,
        onSellBitboxPushed: (extra) => pushedExtra = extra,
      );

      expect(pushedExtra, same(info));
      expect(find.text('sell bitbox'), findsOneWidget);
      expect(find.byType(SellConfirmSheet), findsNothing);
      expect(observer.pushed.whereType<ModalBottomSheetRoute<dynamic>>(), isEmpty);
    });

    group('a disconnected BitBox', () {
      const account = BankAccount(id: 7, iban: 'CH9300762011623852957');

      setUp(() {
        when(() => sellConverterCubit.state).thenReturn(
          const SellConverterState(currency: Currency.eur),
        );
        when(
          () => sellPaymentInfoCubit.getPaymentInfo(
            amount: any(named: 'amount'),
            iban: any(named: 'iban'),
            currency: any(named: 'currency'),
          ),
        ).thenAnswer((_) async {});
        whenListen(
          sellPaymentInfoCubit,
          Stream.value(const SellPaymentInfoFailure(.bitboxDisconnected)),
          initialState: const SellPaymentInfoInitial(),
        );
      });

      testWidgets('opens the reconnect sheet and, once it is closed, fetches the quote again', (
        tester,
      ) async {
        await pumpSellButton(tester, bankAccount: account, amount: '12');
        verifyNever(
          () => sellPaymentInfoCubit.getPaymentInfo(
            amount: any(named: 'amount'),
            iban: any(named: 'iban'),
            currency: any(named: 'currency'),
          ),
        );

        await closeBitboxReconnectSheet(tester, connected: true);

        verify(
          () => sellPaymentInfoCubit.getPaymentInfo(
            amount: '12',
            iban: account.iban,
            currency: Currency.eur,
          ),
        ).called(1);
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('without a bank account it does not fetch a quote after the sheet', (
        tester,
      ) async {
        await pumpSellButton(tester);

        await closeBitboxReconnectSheet(tester, connected: false);

        verifyNever(
          () => sellPaymentInfoCubit.getPaymentInfo(
            amount: any(named: 'amount'),
            iban: any(named: 'iban'),
            currency: any(named: 'currency'),
          ),
        );
      });
    });
  });

  group('$SellButton KYC context forwarding', () {
    testWidgets(
      'forwards the API-supplied context to the KYC route on kycRequired',
      (tester) async {
        whenListen(
          sellPaymentInfoCubit,
          Stream.value(
            const SellPaymentInfoFailure(.kycRequired, context: 'RealunitSell'),
          ),
          initialState: const SellPaymentInfoInitial(),
        );

        String? pushedContext;
        await pumpSellButton(tester, onKycPushed: (context) => pushedContext = context);

        expect(pushedContext, 'RealunitSell');
      },
    );

    testWidgets(
      'forwards the API-supplied context to the KYC route on registrationRequired',
      (tester) async {
        whenListen(
          sellPaymentInfoCubit,
          Stream.value(
            const SellPaymentInfoFailure(.registrationRequired, context: 'RealunitSell'),
          ),
          initialState: const SellPaymentInfoInitial(),
        );

        String? pushedContext;
        await pumpSellButton(tester, onKycPushed: (context) => pushedContext = context);

        expect(pushedContext, 'RealunitSell');
      },
    );
  });

  group('$SellButton failure text', () {
    Future<void> pumpFailure(WidgetTester tester, SellPaymentInfoFailure failure) async {
      whenListen(
        sellPaymentInfoCubit,
        Stream<SellPaymentInfoState>.value(failure),
        initialState: const SellPaymentInfoInitial(),
      );
      await pumpSellButton(tester);
    }

    testWidgets('shows the API message when the API sent one', (tester) async {
      await pumpFailure(tester, const SellPaymentInfoFailure(.unknown, message: 'bad'));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('bad'), findsOneWidget);
    });

    testWidgets('shows the app text when there is no API message', (tester) async {
      await pumpFailure(tester, const SellPaymentInfoFailure(.unknown));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text(S.current.sellFailureGeneric), findsOneWidget);
    });

    testWidgets('a share count mismatch stays in place without a snackbar', (tester) async {
      await pumpFailure(tester, const SellPaymentInfoFailure(.shareCountMismatch));

      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
