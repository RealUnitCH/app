import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/connect_bitbox_page.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/show_bitbox_reconnect_sheet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';

import '../../helper/helper.dart';

class _MockBitboxService extends Mock implements BitboxService {}

class _MockDfxKycService extends Mock implements DfxKycService {}

void main() {
  late MockWalletService walletService;
  late MockHomeBloc homeBloc;
  late MockBitboxWallet bitbox;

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
    bitbox = MockBitboxWallet();
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  Future<Future<bool>> openSheet(
    WidgetTester tester, {
    Future<BitboxWallet> Function()? acquireWallet,
  }) async {
    late Future<bool> result;
    await tester.pumpApp(
      BlocProvider<HomeBloc>.value(
        value: homeBloc,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                result = showBitboxReconnectSheet(context, acquireWallet: acquireWallet);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return result;
  }

  testWidgets('by default the pairing reuses the stored BitBox, never a new row', (tester) async {
    when(() => walletService.existingBitboxWallet()).thenAnswer((_) async => bitbox);
    final result = await openSheet(tester);

    final page = tester.widget<ConnectBitboxPage>(find.byType(ConnectBitboxPage));
    expect(await page.acquireWallet!(), same(bitbox));
    verify(() => walletService.existingBitboxWallet()).called(1);
    verifyNever(() => walletService.createBitboxWallet(any()));
    verifyNever(() => walletService.addBitboxWallet(any()));

    page.onFinish(bitbox);
    await tester.pumpAndSettle();

    verify(() => homeBloc.add(any(that: isA<SyncWalletServicesEvent>()))).called(1);
    verifyNever(() => homeBloc.add(any(that: isA<LoadWalletEvent>())));
    expect(await result, isTrue);
    expect(find.byType(ConnectBitboxPage), findsNothing);
  });

  testWidgets('a given pairing step replaces the default', (tester) async {
    var calls = 0;
    await openSheet(
      tester,
      acquireWallet: () async {
        calls++;
        return bitbox;
      },
    );

    final page = tester.widget<ConnectBitboxPage>(find.byType(ConnectBitboxPage));
    await page.acquireWallet!();

    expect(calls, 1);
    verifyNever(() => walletService.existingBitboxWallet());

    Navigator.of(tester.element(find.byType(ConnectBitboxPage))).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('closing the sheet without pairing returns false', (tester) async {
    final result = await openSheet(tester);

    Navigator.of(tester.element(find.byType(ConnectBitboxPage))).pop();
    await tester.pumpAndSettle();

    expect(await result, isFalse);
    verifyNever(() => homeBloc.add(any()));
  });
}
