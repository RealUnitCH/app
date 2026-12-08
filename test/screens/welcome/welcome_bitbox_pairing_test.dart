import 'package:bitbox_flutter/bitbox_flutter.dart' as sdk;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox_credentials.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/wallet_already_exists_exception.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/wallet/wallet_account.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/bloc/connect_bitbox_cubit.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/welcome/welcome_page.dart';
import 'package:realunit_wallet/screens/welcome/widgets/welcome_card.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

import '../../helper/helper.dart';

class _MockBitboxService extends Mock implements BitboxService {}

class _MockWalletService extends Mock implements WalletService {}

class _MockKycService extends Mock implements DfxKycService {}

class _MockBitboxWallet extends Mock implements BitboxWallet {}

class _MockWalletRepository extends Mock implements WalletRepository {}

class _MockSettingsRepository extends Mock implements SettingsRepository {}

class _MockAppStore extends Mock implements AppStore {}

class _MockBalanceService extends Mock implements BalanceService {}

class _FakeBitboxDevice extends Fake implements sdk.BitboxDevice {}

class _FakeBitboxWalletAccount extends Fake implements BitboxWalletAccount {}

const _address = '0x0000000000000000000000000000000000000001';

void main() {
  late _MockBitboxService bitbox;
  late _MockKycService kyc;
  late MockHomeBloc homeBloc;
  late _FakeBitboxDevice device;

  setUpAll(() {
    registerFallbackValue(_FakeBitboxDevice());
    registerFallbackValue(_FakeBitboxWalletAccount());
    registerFallbackValue(WalletType.bitbox);
    registerFallbackValue(const CheckWalletExistsEvent());
  });

  setUp(() {
    bitbox = _MockBitboxService();
    kyc = _MockKycService();
    homeBloc = MockHomeBloc();
    device = _FakeBitboxDevice();
    when(() => homeBloc.state).thenReturn(const HomeState());
    when(() => bitbox.startScan()).thenAnswer((_) async => true);
    when(() => bitbox.getAllUsbDevices()).thenAnswer((_) async => [device]);
    when(() => bitbox.init(any())).thenAnswer((_) async => true);
    // The first read is the "prior session" snapshot; the pairing waits for a
    // different, non-empty hash.
    var hashReads = 0;
    when(() => bitbox.getChannelHash()).thenAnswer((_) async {
      hashReads++;
      return hashReads.isOdd ? '' : 'HASH-$hashReads';
    });
    when(() => bitbox.confirmPairing()).thenAnswer((_) async {});
    when(() => bitbox.getDeviceStatus()).thenAnswer((_) async => 'initialized');
    when(() => bitbox.startConnectionStatusObserver()).thenReturn(null);
    when(() => kyc.ensureSignatureFor(any())).thenAnswer((_) async {});
  });

  tearDown(() => GetIt.instance.reset());

  group('pairing a BitBox on the welcome screen', () {
    testWidgets('creates the first wallet through createInitialBitboxWallet', (tester) async {
      final walletService = _MockWalletService();
      final wallet = _MockBitboxWallet();
      when(() => wallet.currentAccount).thenReturn(_FakeBitboxWalletAccount());
      when(() => walletService.createInitialBitboxWallet(any())).thenAnswer((_) async => wallet);
      when(() => walletService.createBitboxWallet(any())).thenAnswer((_) async => wallet);
      GetIt.instance
        ..registerSingleton<BitboxService>(bitbox)
        ..registerSingleton<WalletService>(walletService)
        ..registerSingleton<DfxKycService>(kyc);

      await tester.pumpApp(
        BlocProvider<HomeBloc>.value(value: homeBloc, child: const WelcomePage()),
      );
      await tester.tap(
        find.byWidgetPredicate((w) => w is WelcomeCard && w.title == S.current.bitbox),
      );
      // Scan tick, init and channel-hash polling of the pairing ceremony.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.tap(find.byType(AppFilledButton).first);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      verify(
        () => walletService.createInitialBitboxWallet(ConnectBitboxCubit.walletName),
      ).called(1);
      verifyNever(() => walletService.createBitboxWallet(any()));

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('acquireInitialBitboxWallet', () {
    test('pairing interrupted after the wallet row was written, then retried', () async {
      final repo = _MockWalletRepository();
      final settings = _MockSettingsRepository();
      int? currentWalletId;
      when(() => settings.currentWalletId).thenAnswer((_) => currentWalletId);
      when(() => settings.saveCurrentWalletId(any())).thenAnswer((invocation) async {
        currentWalletId = invocation.positionalArguments.single as int;
        return true;
      });
      when(() => repo.createViewWallet(any(), any(), any())).thenAnswer((_) async => 11);
      when(() => bitbox.getEthAddress()).thenAnswer((_) async => _address);
      when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_address));
      final walletService = WalletService(
        bitbox,
        repo,
        settings,
        _MockAppStore(),
        _MockBalanceService(),
      );

      // First attempt: the wallet row is written and marked current, then the
      // pairing ends before the app took the wallet over (sheet dismissed
      // during the signature step).
      final first = ConnectBitboxCubit(
        bitbox,
        walletService,
        kyc,
        acquireWallet: () => acquireInitialBitboxWallet(walletService, homeBloc),
      );
      final signature = Future<void>.delayed(const Duration(days: 1));
      when(() => kyc.ensureSignatureFor(any())).thenAnswer((_) => signature);
      await first.stream.firstWhere((s) => s is BitboxCheckHash);
      final interrupted = first.confirmPairing();
      await first.stream.firstWhere((s) => s is BitboxCapturingSignature);
      await first.close();
      interrupted.ignore();
      expect(currentWalletId, 11);
      verifyNever(() => homeBloc.add(any()));

      // Retry: no second wallet, the stored one is taken over, and the
      // pairing stops instead of scanning again.
      final retry = ConnectBitboxCubit(
        bitbox,
        walletService,
        kyc,
        acquireWallet: () => acquireInitialBitboxWallet(walletService, homeBloc),
      );
      addTearDown(retry.close);
      await retry.stream.firstWhere((s) => s is BitboxCheckHash);
      await retry.confirmPairing();

      expect(retry.state, isA<BitboxNotConnected>());
      verify(() => homeBloc.add(const CheckWalletExistsEvent())).called(1);
      verify(() => repo.createViewWallet(any(), any(), any())).called(1);

      clearInteractions(bitbox);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      verifyNever(() => bitbox.getAllUsbDevices());
      expect(retry.state, isA<BitboxNotConnected>());
    });

    test('rethrows after it handed the stored wallet to HomeBloc', () async {
      final walletService = _MockWalletService();
      when(
        () => walletService.createInitialBitboxWallet(any()),
      ).thenThrow(const WalletAlreadyExistsException());

      await expectLater(
        acquireInitialBitboxWallet(walletService, homeBloc),
        throwsA(isA<WalletAlreadyExistsException>()),
      );
      verify(() => homeBloc.add(const CheckWalletExistsEvent())).called(1);
    });
  });
}
