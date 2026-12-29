import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_buy_payment_info_service.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_cancel_action.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_detail_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/routing/router_config.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

class _MockBuyPaymentInfoService extends Mock implements RealUnitBuyPaymentInfoService {}

const _waitingBuy = TransactionDto(
  uid: 'Q186C06388387A6FD',
  type: TransactionType.buy,
  inputAmount: 5000,
  inputAsset: 'CHF',
  state: TransactionState.waitingForPayment,
);

void main() {
  late _MockHomeBloc homeBloc;
  late _MockBuyPaymentInfoService service;

  setUpAll(() {
    // The router's PIN check reads the session state; these tests run unlocked.
    final pinAuthCubit = _MockPinAuthCubit();
    when(
      () => pinAuthCubit.state,
    ).thenReturn(const PinAuthState(isPinSetup: true, isPinVerified: true));
    getIt.registerSingleton<PinAuthCubit>(pinAuthCubit);
  });

  tearDownAll(() => getIt.unregister<PinAuthCubit>());

  setUp(() {
    homeBloc = _MockHomeBloc();
    whenListen(
      homeBloc,
      const Stream<HomeState>.empty(),
      initialState: const HomeState(),
    );
    service = _MockBuyPaymentInfoService();
    when(() => service.deactivateQuote(any())).thenAnswer((_) async {});
    getIt.registerSingleton<RealUnitBuyPaymentInfoService>(service);
  });

  tearDown(() => getIt.unregister<RealUnitBuyPaymentInfoService>());

  // Mirrors the production wiring in main.dart (see pay_route_test.dart): the
  // real `routerConfig` builds the transactionDetail GoRoute under test.
  Future<void> pumpRouter(WidgetTester tester) async {
    await tester.pumpWidget(
      BlocProvider<HomeBloc>.value(
        value: homeBloc,
        child: MaterialApp.router(
          routerConfig: routerConfig,
          locale: const Locale('de'),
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
    addTearDown(() => routerConfig.goNamed(AppRoutes.home));
  }

  // The API does not mark which quotes can be cancelled yet, so the routed
  // page must not offer the cancel action.
  testWidgets('the routed page of a buy quote that waits for the payment offers no cancel', (
    tester,
  ) async {
    await pumpRouter(tester);
    // The push completes only when the page is popped, so it is not awaited.
    unawaited(
      routerConfig.pushNamed(
        AppRoutes.transactionDetail,
        extra: const PendingTransactionDetailArgs(transaction: _waitingBuy),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PendingTransactionDetailPage), findsOneWidget);
    expect(find.text('Warte auf Zahlung'), findsOneWidget);
    expect(find.text('Angebot stornieren'), findsNothing);
    expect(find.byType(PendingTransactionCancelAction), findsNothing);
    verifyNever(() => service.deactivateQuote(any()));
  });
}
