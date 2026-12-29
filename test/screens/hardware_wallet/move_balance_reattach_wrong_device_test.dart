import 'package:flutter/foundation.dart';
import 'package:bitbox_flutter/bitbox_flutter.dart' as sdk;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox_credentials.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_auth_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_hardware_transfer_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_transfer_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/wallet/wallet_account.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/bloc/connect_bitbox_cubit.dart';
import 'package:realunit_wallet/screens/hardware_wallet/cubit/move_balance_cubit.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';

class _MockWalletRepository extends Mock implements WalletRepository {}

class _MockSettingsRepository extends Mock implements SettingsRepository {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockAuthService extends Mock implements DFXAuthService {}

class _MockTransferService extends Mock implements RealUnitTransferService {}

class _MockHardwareTransferService extends Mock implements RealUnitHardwareTransferService {}

class _MockFaucet extends Mock implements DfxFaucetService {}

class _MockHomeBloc extends Mock implements HomeBloc {}

class _FakeBitboxDevice extends Fake implements sdk.BitboxDevice {}

class _FakeBitboxWalletAccount extends Fake implements BitboxWalletAccount {}

const _softwareAddress = '0x0000000000000000000000000000000000000001';
const _bitboxAddress = '0x0000000000000000000000000000000000000002';
const _otherDeviceAddress = '0x0000000000000000000000000000000000000003';

WalletInfo _row(int id, WalletType type, String address) =>
    WalletInfo(id: id, name: 'W$id', seed: '', address: address, type: type.index);

/// The hidden Move-balance reconnect: [MoveBalanceCubit.reattachBitbox] is the
/// pairing step of a real [ConnectBitboxCubit], and the real [WalletService]
/// resolves the paired BitBox. No wallet step is stubbed.
void main() {
  late _MockWalletRepository repo;
  late _MockSettingsRepository settings;
  late _MockBitboxService bitboxService;
  late _MockAuthService authService;
  late _MockBalanceService balanceService;
  late WalletService walletService;
  late MoveBalanceCubit moveCubit;

  setUpAll(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    registerFallbackValue(_FakeBitboxDevice());
    registerFallbackValue(_FakeBitboxWalletAccount());
    registerFallbackValue(WalletType.bitbox);
  });

  tearDownAll(() {
    debugDefaultTargetPlatformOverride = null;
  });

  setUp(() async {
    repo = _MockWalletRepository();
    settings = _MockSettingsRepository();
    bitboxService = _MockBitboxService();
    authService = _MockAuthService();
    balanceService = _MockBalanceService();
    final appStore = _MockAppStore();

    when(() => settings.currentWalletId).thenReturn(2);
    when(() => settings.pairedBitboxAddress).thenReturn(_bitboxAddress);
    when(() => repo.hasSeedKey()).thenAnswer((_) async => true);
    when(() => repo.listWalletInfos()).thenAnswer(
      (_) async => [
        _row(1, WalletType.software, _softwareAddress),
        _row(2, WalletType.bitbox, _bitboxAddress),
      ],
    );
    when(() => repo.getWalletInfo(1)).thenAnswer(
      (_) async => _row(1, WalletType.software, _softwareAddress),
    );
    when(() => repo.getWalletInfo(2)).thenAnswer(
      (_) async => _row(2, WalletType.bitbox, _bitboxAddress),
    );
    when(() => balanceService.freshShareBalance(any())).thenAnswer((_) async => 0);

    // The device: found, paired, set up; its address is decided per test.
    final device = _FakeBitboxDevice();
    var polls = 0;
    when(() => bitboxService.getCredentials(any())).thenReturn(BitboxCredentials(_bitboxAddress));
    when(() => bitboxService.startScan()).thenAnswer((_) async => true);
    when(() => bitboxService.getAllUsbDevices()).thenAnswer((_) async => [device]);
    when(() => bitboxService.init(any())).thenAnswer((_) async => true);
    when(() => bitboxService.getChannelHash()).thenAnswer((_) async {
      polls++;
      return polls < 3 ? '' : 'HASH-ok';
    });
    when(() => bitboxService.confirmPairing()).thenAnswer((_) async {});
    when(() => bitboxService.getDeviceStatus()).thenAnswer((_) async => 'initialized');
    when(() => bitboxService.startConnectionStatusObserver()).thenReturn(null);
    when(() => bitboxService.detachConnectedDevice()).thenAnswer((_) async {});
    when(() => authService.ensureSignatureFor(any())).thenAnswer((_) async {});

    walletService = WalletService(bitboxService, repo, settings, appStore, balanceService);
    moveCubit = MoveBalanceCubit(
      walletService: walletService,
      transferService: _MockTransferService(),
      hardwareTransferService: _MockHardwareTransferService(),
      faucetService: _MockFaucet(),
      appStore: appStore,
      homeBloc: _MockHomeBloc(),
      balanceService: balanceService,
    );
    addTearDown(moveCubit.close);
    await moveCubit.load();
    expect(moveCubit.state, const MoveBalanceInitial(softwareBalance: 0, bitboxBalance: 0));
  });

  ConnectBitboxCubit buildPairing() {
    final cubit = ConnectBitboxCubit(
      bitboxService,
      walletService,
      authService,
      confirmPairingTimeout: const Duration(milliseconds: 500),
      createWalletTimeout: const Duration(milliseconds: 500),
      pairingPinTimeout: const Duration(milliseconds: 500),
      acquireWallet: moveCubit.reattachBitbox,
    );
    addTearDown(cubit.close);
    return cubit;
  }

  Future<void> pairThroughHash(ConnectBitboxCubit cubit) async {
    if (cubit.state is! BitboxCheckHash) {
      await cubit.stream
          .firstWhere((s) => s is BitboxCheckHash)
          .timeout(const Duration(seconds: 5));
    }
    await cubit.confirmPairing();
  }

  void expectNoWalletWrite() {
    verifyNever(() => repo.createViewWallet(any(), any(), any()));
    verifyNever(() => settings.saveCurrentWalletId(any()));
  }

  test('another BitBox is detached and shows BitboxWrongDevice', () async {
    when(() => bitboxService.getEthAddress()).thenAnswer((_) async => _otherDeviceAddress);
    final cubit = buildPairing();

    await pairThroughHash(cubit);

    expect(cubit.state, isA<BitboxWrongDevice>());
    verify(() => bitboxService.detachConnectedDevice()).called(1);
    verifyNever(() => authService.ensureSignatureFor(any()));
    expectNoWalletWrite();
  });

  test(
    'another BitBox while the software wallet is current also shows BitboxWrongDevice',
    () async {
      when(() => settings.currentWalletId).thenReturn(1);
      when(() => bitboxService.getEthAddress()).thenAnswer((_) async => _otherDeviceAddress);
      final cubit = buildPairing();

      await pairThroughHash(cubit);

      expect(cubit.state, isA<BitboxWrongDevice>());
      verify(() => bitboxService.detachConnectedDevice()).called(1);
      expectNoWalletWrite();
    },
  );

  test('the paired BitBox reconnects to the row the move loaded', () async {
    when(() => bitboxService.getEthAddress()).thenAnswer((_) async => _bitboxAddress);
    final cubit = buildPairing();

    await pairThroughHash(cubit);

    final state = cubit.state;
    expect(state, isA<BitboxConnected>());
    expect((state as BitboxConnected).wallet.id, 2);
    verifyNever(() => bitboxService.detachConnectedDevice());
    expectNoWalletWrite();
  });

  test('a paired row that is not the one the move loaded is no reconnect', () async {
    when(() => bitboxService.getEthAddress()).thenAnswer((_) async => _bitboxAddress);
    // The rows changed after the move loaded them.
    when(() => settings.currentWalletId).thenReturn(7);
    when(() => repo.listWalletInfos()).thenAnswer(
      (_) async => [
        _row(1, WalletType.software, _softwareAddress),
        _row(7, WalletType.bitbox, _bitboxAddress),
      ],
    );
    final cubit = buildPairing();

    await pairThroughHash(cubit);

    expect(cubit.state, isA<BitboxNotConnected>());
    verifyNever(() => bitboxService.detachConnectedDevice());
    verifyNever(() => authService.ensureSignatureFor(any()));
    expectNoWalletWrite();
  });
}
