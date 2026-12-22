import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/transfer/dto/real_unit_transfer_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_hardware_transfer_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_transfer_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/wallet/wallet_account.dart';
import 'package:realunit_wallet/screens/hardware_wallet/move_balance_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';

import '../../helper/fake_bitbox_credentials.dart';
import '../../helper/helper.dart';

class _MockTransferService extends Mock implements RealUnitTransferService {}

class _MockHardwareTransferService extends Mock implements RealUnitHardwareTransferService {}

class _MockFaucet extends Mock implements DfxFaucetService {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockAccount extends Mock implements BitboxWalletAccount {}

const _softwareAddr = '0x0000000000000000000000000000000000000001';
const _bitboxAddr = '0x0000000000000000000000000000000000000002';

// MoveBalancePage builds its cubit from getIt and the HomeBloc of its context;
// this test registers fakes for exactly those and pumps the page itself.
void main() {
  late MockWalletService walletService;
  late _MockTransferService transfer;
  late _MockBalanceService balanceService;
  late MockHomeBloc homeBloc;

  setUpAll(() {
    registerFallbackValue(const RealUnitTransferDto(toAddress: '0x', amount: 1));
    registerFallbackValue(const SwitchWalletEvent(0));
  });

  setUp(() async {
    await GetIt.instance.reset();
    walletService = MockWalletService();
    transfer = _MockTransferService();
    balanceService = _MockBalanceService();
    homeBloc = MockHomeBloc();
    whenListen(homeBloc, const Stream<HomeState>.empty(), initialState: const HomeState());

    final software = SoftwareViewWallet(1, 'Software', _softwareAddr);
    final bitbox = MockBitboxWallet();
    final account = _MockAccount();
    when(() => bitbox.walletType).thenReturn(WalletType.bitbox);
    when(() => bitbox.id).thenReturn(2);
    when(() => bitbox.currentAccount).thenReturn(account);
    when(() => account.primaryAddress).thenReturn(FakeBitboxCredentials(address: _bitboxAddr));

    when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);
    when(() => walletService.switchCurrentWallet(1)).thenAnswer((_) async => software);
    when(() => balanceService.freshShareBalance(_softwareAddr)).thenAnswer((_) async => 10);
    when(() => balanceService.freshShareBalance(_bitboxAddr)).thenAnswer((_) async => 4);
    // The HomeBloc of the context answers the switch like the real one.
    when(() => homeBloc.add(any())).thenAnswer((invocation) {
      final event = invocation.positionalArguments.single;
      if (event is SwitchWalletEvent) event.completer?.complete();
    });

    GetIt.instance
      ..registerSingleton<WalletService>(walletService)
      ..registerSingleton<RealUnitTransferService>(transfer)
      ..registerSingleton<RealUnitHardwareTransferService>(_MockHardwareTransferService())
      ..registerSingleton<DfxFaucetService>(_MockFaucet())
      ..registerSingleton<AppStore>(MockAppStore())
      ..registerSingleton<BalanceService>(balanceService);
  });

  tearDown(() async => GetIt.instance.reset());

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      BlocProvider<HomeBloc>.value(
        value: homeBloc,
        child: MaterialApp(
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: S.delegate.supportedLocales,
          home: const MoveBalancePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('loads both balances through the services of getIt', (tester) async {
    await pumpPage(tester);

    expect(find.text('${S.current.moveBalanceSoftwareToBitbox} · 10 REALU'), findsOneWidget);
    expect(find.text('${S.current.moveBalanceBitboxToSoftware} · 4 REALU'), findsOneWidget);
    verify(() => walletService.listWallets()).called(1);
    verify(() => balanceService.freshShareBalance(_softwareAddr)).called(1);
    verify(() => balanceService.freshShareBalance(_bitboxAddr)).called(1);
  });

  testWidgets('switches through the HomeBloc of its context and shows a failed prepare '
      'without the BitBox registration', (tester) async {
    when(() => transfer.prepareTransfer(any())).thenThrow(
      const ApiException(code: 'X', message: 'Recipient is not registered'),
    );
    await pumpPage(tester);

    await tester.tap(find.text('${S.current.moveBalanceSoftwareToBitbox} · 10 REALU'));
    await tester.pumpAndSettle();

    verify(() => homeBloc.add(const SwitchWalletEvent(1))).called(1);
    verify(() => transfer.prepareTransfer(any())).called(1);
    expect(find.text('Recipient is not registered'), findsOneWidget);
    expect(find.text(S.current.hardwareWalletRegisterAddress), findsNothing);
  });
}
