import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/service/settings_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';

class _MockWalletService extends Mock implements WalletService {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockTransactionHistoryService extends Mock implements TransactionHistoryService {}

class _MockSettingsService extends Mock implements SettingsService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockSessionCache extends Mock implements SessionCache {}

class _MockBitboxWallet extends Mock implements BitboxWallet {}

class _FakeWallet extends Fake implements AWallet {}

const _debugAddress = '0x0000000000000000000000000000000000000001';
const _primary = '0x00000000000000000000000000000000deadbeef';

void main() {
  late _MockWalletService walletService;
  late _MockBalanceService balanceService;
  late _MockTransactionHistoryService transactionHistoryService;
  late _MockSettingsService settingsService;
  late _MockAppStore appStore;
  late _MockBitboxService bitboxService;
  late _MockSessionCache sessionCache;

  setUpAll(() {
    registerFallbackValue(_FakeWallet());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    walletService = _MockWalletService();
    balanceService = _MockBalanceService();
    transactionHistoryService = _MockTransactionHistoryService();
    settingsService = _MockSettingsService();
    appStore = _MockAppStore();
    bitboxService = _MockBitboxService();
    when(() => bitboxService.detachConnectedDevice()).thenAnswer((_) async {});
    sessionCache = _MockSessionCache();

    when(() => walletService.hasWallet()).thenReturn(true);
    when(() => walletService.currentWalletNeedsAddressRecovery()).thenAnswer((_) async => false);
    when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
    when(() => settingsService.isTermsAccepted).thenReturn(true);
    when(() => settingsService.setTermsAccepted(any())).thenReturn(null);
    when(() => appStore.primaryAddress).thenReturn(_primary);
    when(() => appStore.sessionCache).thenReturn(sessionCache);
    when(() => sessionCache.clear()).thenAnswer((_) async {});
    when(() => balanceService.updateBalance(any())).thenAnswer((_) async {});
    when(() => balanceService.startSync(any())).thenReturn(null);
    when(() => transactionHistoryService.apiBasedSync()).thenAnswer((_) async {});
    when(() => bitboxService.stopConnectionStatusObserver()).thenReturn(null);
  });

  HomeBloc build() => HomeBloc(
    walletService,
    balanceService,
    transactionHistoryService,
    settingsService,
    appStore,
    bitboxService,
  );

  group('SwitchWalletEvent', () {
    test('always reloads even when openWallet is already set', () async {
      final first = DebugWallet(1, 'Software', _debugAddress);
      final second = DebugWallet(2, 'BitBox', _debugAddress);
      when(() => walletService.getCurrentWallet()).thenAnswer((_) async => first);
      when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);

      final bloc = build();
      await bloc.stream.firstWhere((s) => s.hasWallet);
      bloc.add(const LoadCurrentWalletEvent());
      await bloc.stream.firstWhere((s) => s.openWallet == first);

      bloc.add(const SwitchWalletEvent(2));
      await bloc.stream.firstWhere((s) => s.openWallet == second);

      expect(bloc.state.openWallet, same(second));
      verify(() => walletService.switchCurrentWallet(2)).called(1);
      verify(() => appStore.wallet = second).called(1);
      await bloc.close();
    });
  });

  // A delete waits, e.g. up to seconds for WalletConnect, before it reads the
  // current wallet. Whatever the user does meanwhile, only the confirmed wallet
  // may go: the wrong one would take the software wallet's seed along.
  group('changes of the current wallet run one after the other', () {
    final software = SoftwareViewWallet(1, 'Software', _debugAddress);
    final other = DebugWallet(2, 'BitBox', _debugAddress);

    Future<HomeBloc> buildOpen() async {
      AWallet current = software;
      when(() => walletService.getCurrentWallet()).thenAnswer((_) async => current);
      when(() => walletService.getWalletById(2)).thenAnswer((_) async => other);
      when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => current = other);
      when(
        () => walletService.deleteCurrentWallet(hardwareWalletEntries: true, walletId: 1),
      ).thenAnswer((_) async {
        current = other;
        return 2;
      });
      final bloc = build();
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((s) => s.hasWallet);
      bloc.add(const LoadCurrentWalletEvent());
      await bloc.stream.firstWhere((s) => s.openWallet == software);
      return bloc;
    }

    DeleteCurrentWalletEvent delete(Completer<void> done) =>
        DeleteCurrentWalletEvent(hardwareWalletEntries: true, walletId: 1, completer: done);

    test('a switch during a delete waits for it', () async {
      final bloc = await buildOpen();
      final gate = Completer<void>();
      when(() => sessionCache.clear()).thenAnswer((_) => gate.future);

      final deleted = Completer<void>();
      final switched = Completer<void>();
      bloc.add(delete(deleted));
      await pumpEventQueue();
      bloc.add(SwitchWalletEvent(2, completer: switched));
      await pumpEventQueue();
      expect(switched.isCompleted, isFalse);

      gate.complete();
      await deleted.future;
      await switched.future;

      verify(
        () => walletService.deleteCurrentWallet(hardwareWalletEntries: true, walletId: 1),
      ).called(1);
      // The delete has opened that wallet already.
      verifyNever(() => walletService.switchCurrentWallet(2));
      expect(bloc.state.openWallet, same(other));
    });

    test('a delete confirmed before a running switch ended deletes nothing', () async {
      final bloc = await buildOpen();
      final gate = Completer<AWallet>();
      when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) => gate.future);

      final deleted = Completer<void>();
      bloc.add(const SwitchWalletEvent(2));
      await pumpEventQueue();
      bloc.add(delete(deleted));
      await pumpEventQueue();
      when(() => walletService.getCurrentWallet()).thenAnswer((_) async => other);
      gate.complete(other);

      await expectLater(deleted.future, throwsStateError);
      verifyNever(
        () => walletService.deleteCurrentWallet(
          hardwareWalletEntries: any(named: 'hardwareWalletEntries'),
          walletId: any(named: 'walletId'),
        ),
      );
      expect(bloc.state.openWallet, same(other));
      expect(bloc.state.isLoadingWallet, isFalse);
    });

    test('a second delete of the same wallet leaves the other one', () async {
      final bloc = await buildOpen();
      final first = Completer<void>();
      final second = Completer<void>();
      final secondFails = expectLater(second.future, throwsStateError);
      bloc
        ..add(delete(first))
        ..add(delete(second));
      await first.future;
      await secondFails;

      verify(
        () => walletService.deleteCurrentWallet(
          hardwareWalletEntries: any(named: 'hardwareWalletEntries'),
          walletId: any(named: 'walletId'),
        ),
      ).called(1);
      expect(bloc.state.openWallet, same(other));
    });

    test('a second cancel of the address recovery leaves the other wallet', () async {
      final bloc = await buildOpen();
      var needsRecovery = true;
      when(
        () => walletService.currentWalletNeedsAddressRecovery(),
      ).thenAnswer((_) async => needsRecovery);
      when(
        () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
      ).thenAnswer((_) async {
        needsRecovery = false;
        return 2;
      });

      bloc
        ..add(const DiscardUnrecoverableBitboxWalletEvent(hardwareWalletEntries: true))
        ..add(const DiscardUnrecoverableBitboxWalletEvent(hardwareWalletEntries: true));
      await pumpEventQueue();

      verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: true)).called(1);
      expect(bloc.state.openWallet, same(other));
    });
  });

  group('DeleteCurrentWalletEvent when another wallet remains', () {
    test('loads the remaining wallet and does not clear terms or the deeplink', () async {
      addTearDown(clearPendingPaymentDeeplink);
      stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
      final remaining = DebugWallet(2, 'BitBox', _debugAddress);
      when(
        () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
      ).thenAnswer((_) async => 2);
      when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);

      final bloc = build();
      await bloc.stream.firstWhere((s) => s.hasWallet);

      bloc.add(const DeleteCurrentWalletEvent(hardwareWalletEntries: true));
      await bloc.stream.firstWhere(
        (s) => s.openWallet == remaining && s.hasWallet && !s.isLoadingWallet,
      );
      verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: true)).called(1);

      expect(bloc.state.hasWallet, isTrue);
      expect(bloc.state.openWallet, same(remaining));
      verifyNever(() => settingsService.setTermsAccepted(false));
      expect(peekPendingPaymentDeeplink(), isNotNull);
      verifyNever(() => bitboxService.stopConnectionStatusObserver());
      await bloc.close();
    });

    test('keeps the onboarding state when another wallet remains', () async {
      final remaining = DebugWallet(2, 'BitBox', _debugAddress);
      when(
        () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
      ).thenAnswer((_) async => 2);
      when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);

      final bloc = build();
      await bloc.stream.firstWhere((s) => s.hasWallet);

      bloc.add(const DeleteCurrentWalletEvent(hardwareWalletEntries: true));
      await bloc.stream.firstWhere(
        (s) => s.openWallet == remaining && s.hasWallet && !s.isLoadingWallet,
      );
      verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: true)).called(1);

      verifyNever(() => bitboxService.stopConnectionStatusObserver());
      await bloc.close();
    });

    test('detaches the BitBox when the deleted wallet is a BitBox and another remains', () async {
      final deleted = _MockBitboxWallet();
      when(() => deleted.walletType).thenReturn(WalletType.bitbox);
      when(() => deleted.id).thenReturn(1);
      final remaining = SoftwareViewWallet(2, 'Software', _debugAddress);
      when(() => walletService.getCurrentWallet()).thenAnswer((_) async => deleted);
      when(
        () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
      ).thenAnswer((_) async => 2);
      when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);

      final bloc = build();
      await bloc.stream.firstWhere((s) => s.hasWallet);
      bloc.add(const LoadCurrentWalletEvent());
      await bloc.stream.firstWhere((s) => s.openWallet == deleted);

      when(() => bitboxService.detachConnectedDevice()).thenAnswer((_) async {});
      bloc.add(const DeleteCurrentWalletEvent(hardwareWalletEntries: true));
      await bloc.stream.firstWhere(
        (s) => s.openWallet == remaining && s.hasWallet && !s.isLoadingWallet,
      );
      verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: true)).called(1);

      verify(() => bitboxService.detachConnectedDevice()).called(1);
      verifyNever(() => bitboxService.stopConnectionStatusObserver());
      await bloc.close();
    });

    test('returns to onboarding when the last wallet is deleted', () async {
      when(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false)).thenAnswer((_) async => null);

      final bloc = build();
      await bloc.stream.firstWhere((s) => s.hasWallet);

      bloc.add(const DeleteCurrentWalletEvent());
      await bloc.stream.firstWhere(
        (s) => s.isLoadingWallet == false && s.hasWallet == false,
      );

      expect(bloc.state.hasWallet, isFalse);
      verify(() => bitboxService.stopConnectionStatusObserver()).called(1);
      await bloc.close();
    });

    test('returns to onboarding when no wallet is present', () async {
      when(() => walletService.hasWallet()).thenReturn(false);

      final bloc = build();
      await bloc.stream.firstWhere((s) => s.hasWallet == false);

      bloc.add(const DeleteCurrentWalletEvent());
      await bloc.stream.firstWhere(
        (s) => s.isLoadingWallet == false && s.hasWallet == false,
      );

      verifyNever(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false));
      verify(() => bitboxService.stopConnectionStatusObserver()).called(1);
      await bloc.close();
    });
  });
}
