import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/repository/cache_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/service/settings_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';

class _MockWalletService extends Mock implements WalletService {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockTransactionHistoryService extends Mock implements TransactionHistoryService {}

class _MockSettingsService extends Mock implements SettingsService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockSessionCache extends Mock implements SessionCache {}

class _MockCacheRepository extends Mock implements CacheRepository {}

class _MockBitboxWallet extends Mock implements BitboxWallet {}

class _MockWalletConnectService extends Mock implements WalletConnectService {}

class _FakeWallet extends Fake implements AWallet {}

class _RecordingObserver extends BlocObserver {
  _RecordingObserver(this.errors);

  final List<Object> errors;

  @override
  void onError(BlocBase<dynamic> bloc, Object error, StackTrace stackTrace) {
    errors.add(error);
    super.onError(bloc, error, stackTrace);
  }
}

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
    // The wallet-reset paths clear the pending referral code, which is
    // persisted, so the store must exist in tests.
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    walletService = _MockWalletService();
    balanceService = _MockBalanceService();
    transactionHistoryService = _MockTransactionHistoryService();
    settingsService = _MockSettingsService();
    appStore = _MockAppStore();
    bitboxService = _MockBitboxService();
    when(() => bitboxService.detachConnectedDevice()).thenAnswer((_) async {});
    sessionCache = _MockSessionCache();

    // Sensible defaults so the auto-fired CheckWalletExistsEvent doesn't crash
    // and the AppStore-driven side effects (`primaryAddress`, `sessionCache`,
    // `wallet =`) all resolve without throwing.
    when(() => walletService.hasWallet()).thenReturn(false);
    // Default: a healthy wallet does not need address recovery, so
    // LoadCurrentWalletEvent falls through to the normal load path.
    when(() => walletService.currentWalletNeedsAddressRecovery()).thenAnswer((_) async => false);
    when(() => settingsService.isSoftwareTermsAccepted).thenReturn(false);
    when(() => settingsService.isTermsAccepted).thenReturn(false);
    when(() => settingsService.setTermsAccepted(any())).thenReturn(null);
    when(() => settingsService.setSoftwareTermsAccepted(any())).thenReturn(null);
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

  group('$HomeBloc', () {
    group('initial CheckWalletExistsEvent', () {
      test('no wallet present → hasWallet=false, onboardingCompleted=false', () async {
        when(() => walletService.hasWallet()).thenReturn(false);
        when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
        when(() => settingsService.isTermsAccepted).thenReturn(true);

        final bloc = build();
        await bloc.stream.firstWhere(
          (s) => s.softwareTermsAccepted == true && s.hasWallet == false,
        );

        expect(bloc.state.hasWallet, isFalse);
        // Without a wallet, onboardingCompleted is forced false regardless of
        // the persisted termsAccepted flag.
        expect(bloc.state.onboardingCompleted, isFalse);
        expect(bloc.state.softwareTermsAccepted, isTrue);
      });

      test('wallet present + terms accepted → onboardingCompleted=true', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
        when(() => settingsService.isTermsAccepted).thenReturn(true);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        expect(bloc.state.hasWallet, isTrue);
        expect(bloc.state.onboardingCompleted, isTrue);
        expect(bloc.state.softwareTermsAccepted, isTrue);
      });

      test('wallet present + terms NOT yet accepted → onboardingCompleted=false', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
        when(() => settingsService.isTermsAccepted).thenReturn(false);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        expect(bloc.state.hasWallet, isTrue);
        expect(bloc.state.onboardingCompleted, isFalse);
      });
    });

    group('LoadCurrentWalletEvent', () {
      test('no wallet persisted → early return, no service calls', () async {
        when(() => walletService.hasWallet()).thenReturn(false);

        final bloc = build();
        await bloc.stream.firstWhere((s) => true); // drain initial check
        clearInteractions(walletService);

        bloc.add(const LoadCurrentWalletEvent());
        await Future<void>.delayed(Duration.zero);

        verifyNever(() => walletService.getCurrentWallet());
        verifyNever(() => balanceService.updateBalance(any()));
        verifyNever(() => balanceService.startSync(any()));
        verifyNever(() => transactionHistoryService.apiBasedSync());
        expect(bloc.state.isLoadingWallet, isFalse);
        expect(bloc.state.openWallet, isNull);
      });

      test(
        'wallet exists → populates openWallet, sets appStore.wallet, kicks balance + history sync',
        () async {
          final wallet = DebugWallet(1, 'Test', _debugAddress);
          when(() => walletService.hasWallet()).thenReturn(true);
          when(() => walletService.getCurrentWallet()).thenAnswer((_) async => wallet);

          final bloc = build();
          // Drain initial CheckWalletExistsEvent.
          await bloc.stream.firstWhere((s) => s.hasWallet);

          bloc.add(const LoadCurrentWalletEvent());
          await bloc.stream.firstWhere(
            (s) => s.openWallet == wallet && !s.isLoadingWallet,
          );

          expect(bloc.state.openWallet, same(wallet));
          expect(bloc.state.isLoadingWallet, isFalse);
          verify(() => appStore.wallet = wallet).called(1);
          // startSync fetches at once itself; a separate eager updateBalance
          // would latch the missing-account gate of the poll it just armed.
          verify(() => balanceService.startSync(_primary)).called(1);
          verifyNever(() => balanceService.updateBalance(any()));
          verify(() => transactionHistoryService.apiBasedSync()).called(1);
        },
      );

      test('historySyncFailed is set when apiBasedSync throws', () async {
        final wallet = DebugWallet(1, 'Test', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => wallet);
        when(() => transactionHistoryService.apiBasedSync()).thenAnswer(
          (_) => Future<void>.error(const FormatException('payout')),
        );

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.historySyncFailed);
        expect(bloc.state.historySyncFailed, isTrue);
        await bloc.close();
      });

      test('historySyncFailed clears on the next sync so a later failure can surface', () async {
        final wallet = DebugWallet(1, 'Test', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => wallet);
        when(() => transactionHistoryService.apiBasedSync()).thenAnswer(
          (_) => Future<void>.error(const FormatException('payout')),
        );

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.historySyncFailed);
        expect(bloc.state.historySyncFailed, isTrue);

        bloc.add(const HistorySyncStartedEvent());
        await bloc.stream.firstWhere((s) => !s.historySyncFailed);
        expect(bloc.state.historySyncFailed, isFalse);
        bloc.add(const HistorySyncFailedEvent());
        await bloc.stream.firstWhere((s) => s.historySyncFailed);
        expect(bloc.state.historySyncFailed, isTrue);
        await bloc.close();
      });

      test('openWallet already set → early return, no second fetch', () async {
        final wallet = DebugWallet(1, 'Test', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => wallet);

        final bloc = build();
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.openWallet == wallet);
        clearInteractions(walletService);
        clearInteractions(balanceService);
        clearInteractions(transactionHistoryService);

        bloc.add(const LoadCurrentWalletEvent());
        await Future<void>.delayed(Duration.zero);

        verifyNever(() => walletService.getCurrentWallet());
        verifyNever(() => balanceService.updateBalance(any()));
        verifyNever(() => transactionHistoryService.apiBasedSync());
      });

      test(
        'BitBox address recovery needed → emits bitboxAddressRecoveryNeeded, does NOT load wallet',
        () async {
          when(() => walletService.hasWallet()).thenReturn(true);
          when(
            () => walletService.currentWalletNeedsAddressRecovery(),
          ).thenAnswer((_) async => true);

          final bloc = build();
          await bloc.stream.firstWhere((s) => s.hasWallet);

          bloc.add(const LoadCurrentWalletEvent());
          await bloc.stream.firstWhere(
            (s) => s.bitboxAddressRecoveryNeeded && !s.isLoadingWallet,
          );

          expect(bloc.state.bitboxAddressRecoveryNeeded, isTrue);
          expect(bloc.state.isLoadingWallet, isFalse);
          expect(bloc.state.openWallet, isNull);
          // The corrupt wallet must never be loaded into the AppStore — that is
          // the exact path that crashes the dashboard build.
          verifyNever(() => walletService.getCurrentWallet());
          verifyNever(() => balanceService.updateBalance(any()));
          verifyNever(() => transactionHistoryService.apiBasedSync());
        },
      );

      test(
        'getCurrentWallet throws → isLoadingWallet flips back to false, no sync side effects',
        () async {
          when(() => walletService.hasWallet()).thenReturn(true);
          when(() => walletService.getCurrentWallet()).thenThrow(Exception('boom'));

          final bloc = build();
          await bloc.stream.firstWhere((s) => s.hasWallet);

          bloc.add(const LoadCurrentWalletEvent());
          // The handler emits isLoadingWallet=true then false on the catch branch.
          await bloc.stream.firstWhere(
            (s) => s.isLoadingWallet == false && s.openWallet == null,
          );

          expect(bloc.state.openWallet, isNull);
          expect(bloc.state.isLoadingWallet, isFalse);
          verifyNever(() => balanceService.updateBalance(any()));
          verifyNever(() => balanceService.startSync(any()));
          verifyNever(() => transactionHistoryService.apiBasedSync());
        },
      );

      test(
        'recovery gate throws → caught as load failure, spinner cleared, recovery flag stays off',
        () async {
          when(() => walletService.hasWallet()).thenReturn(true);
          // The gate runs inside the load try/catch, so an unexpected throw
          // (e.g. a corrupt wallet-type index) is handled as a load failure
          // instead of leaving isLoadingWallet stuck true — and must NOT divert
          // the app into the recovery flow.
          when(
            () => walletService.currentWalletNeedsAddressRecovery(),
          ).thenThrow(Exception('gate boom'));

          final bloc = build();
          await bloc.stream.firstWhere((s) => s.hasWallet);

          bloc.add(const LoadCurrentWalletEvent());
          await bloc.stream.firstWhere(
            (s) => s.isLoadingWallet == false && s.openWallet == null,
          );

          expect(bloc.state.isLoadingWallet, isFalse);
          expect(bloc.state.bitboxAddressRecoveryNeeded, isFalse);
          expect(bloc.state.openWallet, isNull);
          verifyNever(() => walletService.getCurrentWallet());
          verifyNever(() => balanceService.updateBalance(any()));
          verifyNever(() => transactionHistoryService.apiBasedSync());
        },
      );
    });

    group('LoadWalletEvent', () {
      test('updates appStore.wallet, triggers sync side effects, emits openWallet', () async {
        final wallet = DebugWallet(1, 'Restored', _debugAddress);
        when(() => appStore.wallet).thenReturn(wallet);

        final bloc = build();
        await bloc.stream.firstWhere((s) => true);

        bloc.add(LoadWalletEvent(wallet));
        await bloc.stream.firstWhere(
          (s) => s.openWallet == wallet && s.hasWallet,
        );

        expect(bloc.state.hasWallet, isTrue);
        expect(bloc.state.openWallet, same(wallet));
        expect(bloc.state.isLoadingWallet, isFalse);
        verify(() => appStore.wallet = wallet).called(1);
        verify(() => balanceService.startSync(_primary)).called(1);
        verifyNever(() => balanceService.updateBalance(any()));
        verify(() => transactionHistoryService.apiBasedSync()).called(1);
      });

      test('clears bitboxAddressRecoveryNeeded once a wallet loads cleanly', () async {
        // Drive the bloc into the recovery state first, then prove that loading
        // the healed wallet via LoadWalletEvent flips the flag back off so
        // `_navigate` routes to the dashboard instead of back to recovery.
        final wallet = DebugWallet(1, 'Healed', _debugAddress);
        when(() => appStore.wallet).thenReturn(wallet);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.currentWalletNeedsAddressRecovery(),
        ).thenAnswer((_) async => true);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.bitboxAddressRecoveryNeeded);

        bloc.add(LoadWalletEvent(wallet));
        await bloc.stream.firstWhere((s) => s.openWallet == wallet);

        expect(bloc.state.bitboxAddressRecoveryNeeded, isFalse);
      });

      group('KYC after onboarding marker', () {
        setUp(clearKycAfterOnboarding);
        tearDown(clearKycAfterOnboarding);

        test('a newly created wallet marks the next dashboard landing for KYC', () async {
          final wallet = DebugWallet(1, 'Created', _debugAddress);
          when(() => appStore.wallet).thenReturn(wallet);

          final bloc = build();
          await bloc.stream.firstWhere((s) => true);

          bloc.add(LoadWalletEvent(wallet, isNewWallet: true));
          await bloc.stream.firstWhere((s) => s.openWallet == wallet);

          expect(peekKycAfterOnboarding(), isTrue);
        });

        test('a restored wallet does not mark it', () async {
          final wallet = DebugWallet(1, 'Restored', _debugAddress);
          when(() => appStore.wallet).thenReturn(wallet);

          final bloc = build();
          await bloc.stream.firstWhere((s) => true);

          bloc.add(LoadWalletEvent(wallet));
          await bloc.stream.firstWhere((s) => s.openWallet == wallet);

          expect(peekKycAfterOnboarding(), isFalse);
        });

        test('a later non-new load drops an earlier marker', () async {
          final created = DebugWallet(1, 'Created', _debugAddress);
          final other = DebugWallet(2, 'Other', _debugAddress);
          when(() => appStore.wallet).thenReturn(created);

          final bloc = build();
          await bloc.stream.firstWhere((s) => true);

          bloc.add(LoadWalletEvent(created, isNewWallet: true));
          await bloc.stream.firstWhere((s) => s.openWallet == created);
          expect(peekKycAfterOnboarding(), isTrue);

          when(() => appStore.wallet).thenReturn(other);
          bloc.add(LoadWalletEvent(other));
          await bloc.stream.firstWhere((s) => s.openWallet == other);

          expect(peekKycAfterOnboarding(), isFalse);
        });

        test('boot load of an existing wallet never marks it', () async {
          final wallet = DebugWallet(1, 'Existing', _debugAddress);
          when(() => walletService.hasWallet()).thenReturn(true);
          when(() => walletService.getCurrentWallet()).thenAnswer((_) async => wallet);
          when(() => appStore.wallet).thenReturn(wallet);

          final bloc = build();
          await bloc.stream.firstWhere((s) => s.hasWallet);
          bloc.add(const LoadCurrentWalletEvent());
          await bloc.stream.firstWhere((s) => s.openWallet == wallet);

          expect(peekKycAfterOnboarding(), isFalse);
        });
      });
    });

    group('SyncWalletServicesEvent', () {
      test(
        'triggers _updateWallet side effects but does not emit a new state',
        () async {
          final wallet = DebugWallet(1, 'Sync', _debugAddress);
          final bloc = build();
          await bloc.stream.firstWhere((s) => true);
          final before = bloc.state;

          // Subscribe so we can assert that no new state lands.
          final emitted = <HomeState>[];
          final sub = bloc.stream.listen(emitted.add);

          bloc.add(SyncWalletServicesEvent(wallet));
          await Future<void>.delayed(Duration.zero);
          await sub.cancel();

          verify(() => appStore.wallet = wallet).called(1);
          verify(() => balanceService.startSync(_primary)).called(1);
          verifyNever(() => balanceService.updateBalance(any()));
          verify(() => transactionHistoryService.apiBasedSync()).called(1);
          // The handler is the arrow-form `_onSyncWalletServices` that does
          // not call `emit`. Documented contract: no state change.
          expect(emitted, isEmpty);
          expect(bloc.state, same(before));
        },
      );
    });

    group('SwitchWalletEvent', () {
      test('always reloads even when openWallet is already set', () async {
        final first = DebugWallet(1, 'Software', _debugAddress);
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => first);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.openWallet == first);

        bloc.add(const SwitchWalletEvent(2));
        await bloc.stream.firstWhere((s) => s.openWallet == second);

        expect(bloc.state.openWallet, same(second));
        expect(bloc.state.hasWallet, isTrue);
        verify(() => walletService.switchCurrentWallet(2)).called(1);
        verify(() => appStore.wallet = second).called(1);
        verifyNever(() => balanceService.updateBalance(any()));
        verify(() => balanceService.startSync(_primary)).called(greaterThanOrEqualTo(2));
        verify(() => transactionHistoryService.apiBasedSync()).called(greaterThanOrEqualTo(2));
        await bloc.close();
      });

      test('completes the caller once the switched wallet is open', () async {
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));
        await done.future;

        expect(bloc.state.openWallet, same(second));
        await bloc.close();
      });

      test('a failed switch keeps the open wallet and reports the error to the caller',
          () async {
        final first = DebugWallet(1, 'Software', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => first);
        when(() => walletService.switchCurrentWallet(2)).thenThrow(StateError('db'));

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.openWallet == first);
        clearInteractions(appStore);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));

        await expectLater(done.future, throwsStateError);
        expect(bloc.state.openWallet, same(first));
        verifyNever(() => appStore.wallet = any(that: isA<AWallet>()));
        await bloc.close();
      });

      test('a WalletConnect reset that fails does not undo the switch', () async {
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        final walletConnectService = _MockWalletConnectService();
        when(() => walletConnectService.reset()).thenThrow(StateError('relay'));
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);

        final bloc = HomeBloc(
          walletService,
          balanceService,
          transactionHistoryService,
          settingsService,
          appStore,
          bitboxService,
          walletConnectService: walletConnectService,
        );
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));
        await done.future;

        expect(bloc.state.openWallet, same(second));
        verify(() => walletConnectService.reset()).called(1);
        await bloc.close();
      });

      test('a sign-in of the left wallet that ends during the switch leaves no token behind',
          () async {
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        final session = SessionCache(_MockCacheRepository());
        final walletConnectService = _MockWalletConnectService();
        when(() => appStore.sessionCache).thenReturn(session);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);
        // The switch has cleared the session; the left wallet is still in the
        // AppStore, so its sign-in stores the token it just got.
        when(() => walletConnectService.reset()).thenAnswer((_) async {
          session.setAuthToken('token-of-the-left-wallet');
        });

        final bloc = HomeBloc(
          walletService,
          balanceService,
          transactionHistoryService,
          settingsService,
          appStore,
          bitboxService,
          walletConnectService: walletConnectService,
        );
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));
        await done.future;

        verify(() => walletConnectService.reset()).called(1);
        expect(session.authToken, isNull);
        await bloc.close();
      });

      test('drops a pending unlock before the new wallet is set and its token after', () async {
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));
        await done.future;

        verifyInOrder([
          () => walletService.switchCurrentWallet(2),
          () => walletService.forceLockCurrentWallet(),
          () => appStore.wallet = second,
          () => sessionCache.clearAuthToken(),
        ]);
        await bloc.close();
      });

      test('a switch back while the first one waits for WalletConnect is not lost', () async {
        final first = DebugWallet(1, 'Software', _debugAddress);
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        final relay = Completer<void>();
        final walletConnectService = _MockWalletConnectService();
        when(() => walletConnectService.reset()).thenAnswer((_) => relay.future);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => first);
        when(() => walletService.switchCurrentWallet(1)).thenAnswer((_) async => first);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);
        final bloc = HomeBloc(
          walletService,
          balanceService,
          transactionHistoryService,
          settingsService,
          appStore,
          bitboxService,
          walletConnectService: walletConnectService,
        );
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.openWallet == first);
        final there = Completer<void>();
        final back = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: there));
        await pumpEventQueue();
        expect(bloc.state.openWallet, same(first));
        bloc.add(SwitchWalletEvent(1, completer: back));
        await pumpEventQueue();
        expect(back.isCompleted, isFalse);
        relay.complete();
        await there.future;
        await back.future;

        verifyInOrder([
          () => walletService.switchCurrentWallet(2),
          () => walletService.switchCurrentWallet(1),
        ]);
        expect(bloc.state.openWallet, same(first));
        await bloc.close();
      });

      test('leaves the open wallet and its WalletConnect session as they are', () async {
        final first = DebugWallet(1, 'Software', _debugAddress);
        final walletConnectService = _MockWalletConnectService();
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => first);
        final bloc = HomeBloc(
          walletService,
          balanceService,
          transactionHistoryService,
          settingsService,
          appStore,
          bitboxService,
          walletConnectService: walletConnectService,
        );
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.openWallet == first);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(1, completer: done));
        await done.future;

        expect(bloc.state.openWallet, same(first));
        verifyNever(() => walletService.switchCurrentWallet(any()));
        verifyNever(() => walletConnectService.reset());
        await bloc.close();
      });

      test('opens the wallet also when the referral confirmation cannot be revoked', () async {
        addTearDown(() => debugPendingReferralBeforePrefs = null);
        debugPendingReferralBeforePrefs = () async => throw StateError('prefs');
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);
        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));
        await done.future;

        expect(bloc.state.openWallet, same(second));
        await bloc.close();
      });

      test('keeps a confirmed referral code but asks again for the other wallet', () async {
        addTearDown(clearPendingReferralCode);
        await stashPendingReferralCode('AB12CD', confirmed: true);
        final second = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => second);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));
        await done.future;

        expect(await peekPendingReferral(), const PendingReferral(code: 'AB12CD'));
        await bloc.close();
      });

      test('a failed switch keeps the confirmation of a referral code', () async {
        addTearDown(clearPendingReferralCode);
        await stashPendingReferralCode('AB12CD', confirmed: true);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenThrow(StateError('db'));

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final done = Completer<void>();

        bloc.add(SwitchWalletEvent(2, completer: done));
        await expectLater(done.future, throwsStateError);

        expect(
          await peekPendingReferral(),
          const PendingReferral(code: 'AB12CD', confirmed: true),
        );
        await bloc.close();
      });

      test('a failed switch without a caller is logged, not thrown', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenThrow(StateError('db'));
        final errors = <Object>[];

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        final previous = Bloc.observer;
        Bloc.observer = _RecordingObserver(errors);
        addTearDown(() => Bloc.observer = previous);

        bloc.add(const SwitchWalletEvent(2));
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        expect(errors, isEmpty);
        await bloc.close();
      });
    });

    group('DeleteCurrentWalletEvent', () {
      test('with wallet present → clears wallet, terms, session cache', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false)).thenAnswer((_) async => null);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        bloc.add(const DeleteCurrentWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        expect(bloc.state.hasWallet, isFalse);
        expect(bloc.state.openWallet, isNull);
        expect(bloc.state.isLoadingWallet, isFalse);
        verify(() => bitboxService.stopConnectionStatusObserver()).called(1);
        verify(() => sessionCache.clear()).called(1);
        verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false)).called(1);
        verify(() => settingsService.setTermsAccepted(false)).called(1);
      });

      test('with no wallet → still clears session, does NOT call deleteCurrentWallet', () async {
        when(() => walletService.hasWallet()).thenReturn(false);

        final bloc = build();
        await bloc.stream.firstWhere((s) => true);

        bloc.add(const DeleteCurrentWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        verify(() => bitboxService.stopConnectionStatusObserver()).called(1);
        verify(() => sessionCache.clear()).called(1);
        // hasWallet() was false on entry → the delete branch is skipped, and
        // termsAccepted is NOT cleared again (it was never true to begin with).
        verifyNever(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false));
        verifyNever(() => settingsService.setTermsAccepted(false));
      });

      test('preserves softwareTermsAccepted in the final HomeState', () async {
        when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.softwareTermsAccepted);

        bloc.add(const DeleteCurrentWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        // The handler builds a fresh HomeState(...) but explicitly carries
        // softwareTermsAccepted forward — the user already accepted the
        // disclaimer, deleting the wallet must not force them to accept it
        // again.
        expect(bloc.state.softwareTermsAccepted, isTrue);
        verify(() => bitboxService.stopConnectionStatusObserver()).called(1);
      });

      test('when another wallet remains, loads it and keeps terms and deeplink', () async {
        addTearDown(clearPendingPaymentDeeplink);
        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        final remaining = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
        ).thenAnswer((_) async => 2);
        when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);
        when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
        when(() => settingsService.isTermsAccepted).thenReturn(true);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        bloc.add(const DeleteCurrentWalletEvent(hardwareWalletEntries: true));
        await bloc.stream.firstWhere(
          (s) => s.openWallet == remaining && s.hasWallet && !s.isLoadingWallet,
        );

        expect(bloc.state.hasWallet, isTrue);
        expect(bloc.state.openWallet, same(remaining));
        verify(() => appStore.wallet = remaining).called(1);
        verifyNever(() => settingsService.setTermsAccepted(false));
        expect(peekPendingPaymentDeeplink(), isNotNull);
        verifyNever(() => balanceService.updateBalance(any()));
        verify(() => balanceService.startSync(_primary)).called(1);
        verifyNever(() => bitboxService.stopConnectionStatusObserver());
        await bloc.close();
      });

      test('detaches the BitBox when the deleted wallet is a BitBox and another remains', () async {
        final deleted = _MockBitboxWallet();
        when(() => deleted.walletType).thenReturn(WalletType.bitbox);
        when(() => deleted.id).thenReturn(1);
        final remaining = SoftwareViewWallet(2, 'Software', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.getCurrentWallet()).thenAnswer((_) async => deleted);
        when(
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
        ).thenAnswer((_) async => 2);
        when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);
        when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
        when(() => settingsService.isTermsAccepted).thenReturn(true);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.openWallet == deleted);

        when(() => bitboxService.detachConnectedDevice()).thenAnswer((_) async {});
        bloc.add(const DeleteCurrentWalletEvent(hardwareWalletEntries: true));
        await bloc.stream.firstWhere(
          (s) => s.openWallet == remaining && s.hasWallet && !s.isLoadingWallet,
        );

        verify(() => bitboxService.detachConnectedDevice()).called(1);
        verifyNever(() => bitboxService.stopConnectionStatusObserver());
        await bloc.close();
      });

      test('a sign-in of the deleted wallet that ends late leaves no token for the other wallet',
          () async {
        final remaining = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
        ).thenAnswer((_) async => 2);
        when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        bloc.add(const DeleteCurrentWalletEvent(hardwareWalletEntries: true));
        await bloc.stream.firstWhere((s) => s.openWallet == remaining);

        verifyInOrder([
          () => sessionCache.clear(),
          () => walletService.getWalletById(2),
          () => walletService.forceLockCurrentWallet(),
          () => appStore.wallet = remaining,
          () => sessionCache.clearAuthToken(),
        ]);
        await bloc.close();
      });

      group('that fails while another wallet remains', () {
        final deleted = SoftwareViewWallet(1, 'Software', _debugAddress);

        Future<HomeBloc> buildOpen() async {
          when(() => walletService.hasWallet()).thenReturn(true);
          when(() => walletService.getCurrentWallet()).thenAnswer((_) async => deleted);
          final bloc = build();
          await bloc.stream.firstWhere((s) => s.hasWallet);
          bloc.add(const LoadCurrentWalletEvent());
          await bloc.stream.firstWhere((s) => s.openWallet == deleted);
          clearInteractions(balanceService);
          return bloc;
        }

        Future<void> expectError(HomeBloc bloc) async {
          final completer = Completer<void>();
          bloc.add(DeleteCurrentWalletEvent(hardwareWalletEntries: true, completer: completer));
          await expectLater(completer.future, throwsStateError);
        }

        test('ends loading and keeps the wallet that is still current, so a lock shows the PIN',
            () async {
          final bloc = await buildOpen();
          when(
            () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
          ).thenThrow(StateError('disk error'));

          await expectError(bloc);

          expect(bloc.state.openWallet, same(deleted));
          expect(bloc.state.isLoadingWallet, isFalse);
          verifyNever(() => balanceService.startSync(any()));
          final locked = resolveBootNavigation(
            isLoadingWallet: bloc.state.isLoadingWallet,
            softwareTermsAccepted: true,
            hasWallet: bloc.state.hasWallet,
            onboardingCompleted: true,
            isPinSetup: true,
            isPinVerified: false,
            bitboxAddressRecoveryNeeded: bloc.state.bitboxAddressRecoveryNeeded,
            walletLoaded: true,
            currentLocation: '/settings',
            resumeLocation: null,
          );
          expect(
            locked,
            isA<BootNavGoNamed>().having((a) => a.routeName, 'routeName', PinRoutes.verify),
          );
          await bloc.close();
        });

        test('opens the other wallet when the failed delete made it current', () async {
          final other = DebugWallet(2, 'BitBox', _debugAddress);
          final bloc = await buildOpen();
          when(
            () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
          ).thenThrow(StateError('key delete failed'));
          when(() => walletService.getCurrentWallet()).thenAnswer((_) async => other);

          await expectError(bloc);

          expect(bloc.state.openWallet, same(other));
          expect(bloc.state.isLoadingWallet, isFalse);
          verify(() => appStore.wallet = other).called(1);
          verify(() => sessionCache.clearAuthToken()).called(1);
          verify(() => balanceService.startSync(_primary)).called(1);
          await bloc.close();
        });

        test('ends loading when no wallet can be read', () async {
          final bloc = await buildOpen();
          when(
            () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
          ).thenThrow(StateError('disk error'));
          when(
            () => walletService.getCurrentWallet(),
          ).thenAnswer((_) async => throw StateError('database closed'));

          await expectError(bloc);

          expect(bloc.state.isLoadingWallet, isFalse);
          expect(bloc.state.openWallet, same(deleted));
          await bloc.close();
        });
      });

      test('a switch whose wallet cannot be opened answers the caller with the error', () async {
        final target = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.switchCurrentWallet(2)).thenAnswer((_) async => target);
        when(() => balanceService.startSync(any())).thenThrow(StateError('no address'));
        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        final completer = Completer<void>();
        bloc.add(SwitchWalletEvent(2, completer: completer));

        await expectLater(completer.future, throwsStateError);
        await bloc.close();
      });

      test('keeps a confirmed referral code but asks again for the remaining wallet', () async {
        addTearDown(clearPendingReferralCode);
        await stashPendingReferralCode('AB12CD', confirmed: true);
        final remaining = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
        ).thenAnswer((_) async => 2);
        when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);
        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        final completer = Completer<void>();
        bloc.add(DeleteCurrentWalletEvent(hardwareWalletEntries: true, completer: completer));
        await completer.future;

        expect(await peekPendingReferral(), const PendingReferral(code: 'AB12CD'));
        await bloc.close();
      });

      test('completes the caller once the wallet is deleted', () async {
        final remaining = DebugWallet(2, 'BitBox', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
        ).thenAnswer((_) async => 2);
        when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);
        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        final completer = Completer<void>();
        bloc.add(DeleteCurrentWalletEvent(hardwareWalletEntries: true, completer: completer));
        await completer.future;

        expect(bloc.state.openWallet, same(remaining));
        await bloc.close();
      });

      test('clears a stashed payment deeplink so it cannot replay into a re-onboarded wallet', () async {
        addTearDown(clearPendingPaymentDeeplink);
        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');

        final bloc = build();
        await bloc.stream.firstWhere((s) => true);

        bloc.add(const DeleteCurrentWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        expect(peekPendingPaymentDeeplink(), isNull);
        verify(() => bitboxService.stopConnectionStatusObserver()).called(1);
      });

      test('drops the KYC-after-onboarding marker of the deleted wallet', () async {
        addTearDown(clearKycAfterOnboarding);
        markKycAfterOnboarding();

        final bloc = build();
        await bloc.stream.firstWhere((s) => true);

        bloc.add(const DeleteCurrentWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        expect(peekKycAfterOnboarding(), isFalse);
      });

      test('clears a stashed WalletConnect pairing so it cannot replay into a re-onboarded wallet', () async {
        addTearDown(clearPendingWalletConnect);
        stashPendingWalletConnectPairing('wc:test-pairing');

        final bloc = build();
        await bloc.stream.firstWhere((s) => true);

        bloc.add(const DeleteCurrentWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        expect(peekPendingWalletConnect(), isNull);
      });

      test('resets WalletConnect sessions after stash clears', () async {
        final walletConnectService = _MockWalletConnectService();
        when(() => walletConnectService.reset()).thenAnswer((_) async {});

        final bloc = HomeBloc(
          walletService,
          balanceService,
          transactionHistoryService,
          settingsService,
          appStore,
          bitboxService,
          walletConnectService: walletConnectService,
        );
        await bloc.stream.firstWhere((s) => true);

        bloc.add(const DeleteCurrentWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        verify(() => walletConnectService.reset()).called(1);
        await bloc.close();
      });
    });

    group('DiscardUnrecoverableBitboxWalletEvent', () {
      test('keeps a wallet that does not need the BitBox address recovery', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false)).thenAnswer((_) async => null);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        bloc.add(const DiscardUnrecoverableBitboxWalletEvent());
        await pumpEventQueue();

        expect(bloc.state.hasWallet, isTrue);
        verify(() => walletService.currentWalletNeedsAddressRecovery()).called(1);
        verifyNever(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false));
        verifyNever(() => sessionCache.clear());
        verifyNever(() => settingsService.setTermsAccepted(false));
      });

      test('clears a stale recovery flag without deleting the wallet', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        var needsRecovery = true;
        when(
          () => walletService.currentWalletNeedsAddressRecovery(),
        ).thenAnswer((_) async => needsRecovery);

        final bloc = build();
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.bitboxAddressRecoveryNeeded);

        needsRecovery = false;
        bloc.add(const DiscardUnrecoverableBitboxWalletEvent());
        await bloc.stream.firstWhere((s) => !s.bitboxAddressRecoveryNeeded);

        expect(bloc.state.hasWallet, isTrue);
        verifyNever(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false));
      });

      test('keeps the wallet when the check fails', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.currentWalletNeedsAddressRecovery(),
        ).thenAnswer((_) async => throw Exception('storage unavailable'));

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        bloc.add(const DiscardUnrecoverableBitboxWalletEvent());
        await pumpEventQueue();

        expect(bloc.state.hasWallet, isTrue);
        verifyNever(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false));
      });

      test('removes a BitBox wallet that needs the address recovery', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.currentWalletNeedsAddressRecovery(),
        ).thenAnswer((_) async => true);
        when(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false)).thenAnswer((_) async => null);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        bloc.add(const DiscardUnrecoverableBitboxWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        await pumpEventQueue();
        verifyInOrder([
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: false),
          () => bitboxService.detachConnectedDevice(),
        ]);
        expect(bloc.state.bitboxAddressRecoveryNeeded, isFalse);
        verify(() => sessionCache.clear()).called(1);
      });

      // A device can hold a leftover row beside the BitBox to recover. Without
      // the hidden entries the cancel asks for the delete of the app before
      // the feature, which keeps no other wallet (WalletService tests cover
      // that the service then returns null for leftover rows).
      test('without the hidden entries asks for the delete that keeps no other wallet', () async {
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.currentWalletNeedsAddressRecovery(),
        ).thenAnswer((_) async => true);
        when(
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: false),
        ).thenAnswer((_) async => null);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);

        bloc.add(const DiscardUnrecoverableBitboxWalletEvent());
        await bloc.stream.firstWhere(
          (s) => s.isLoadingWallet == false && s.hasWallet == false,
        );

        verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false)).called(1);
        verifyNever(() => walletService.deleteCurrentWallet(hardwareWalletEntries: true));
        verify(() => settingsService.setTermsAccepted(false)).called(1);
      });

      test('with the hidden entries keeps the software wallet beside the BitBox', () async {
        final remaining = SoftwareViewWallet(2, 'Software', _debugAddress);
        when(() => walletService.hasWallet()).thenReturn(true);
        when(
          () => walletService.currentWalletNeedsAddressRecovery(),
        ).thenAnswer((_) async => true);
        when(
          () => walletService.deleteCurrentWallet(hardwareWalletEntries: true),
        ).thenAnswer((_) async => 2);
        when(() => walletService.getWalletById(2)).thenAnswer((_) async => remaining);

        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet);
        bloc.add(const LoadCurrentWalletEvent());
        await bloc.stream.firstWhere((s) => s.bitboxAddressRecoveryNeeded);

        bloc.add(const DiscardUnrecoverableBitboxWalletEvent(hardwareWalletEntries: true));
        await bloc.stream.firstWhere(
          (s) => s.openWallet == remaining && s.hasWallet && !s.isLoadingWallet,
        );

        // The flag belonged to the deleted BitBox: kept, it would lead back to
        // the recovery page with the software wallet as the current one.
        expect(bloc.state.bitboxAddressRecoveryNeeded, isFalse);
        verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: true)).called(1);
        verifyNever(() => settingsService.setTermsAccepted(false));
      });
    });

    group('CompleteOnboardingEvent', () {
      test('writes termsAccepted=true and emits onboardingCompleted=true', () async {
        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet == false);

        bloc.add(const CompleteOnboardingEvent());
        await bloc.stream.firstWhere((s) => s.onboardingCompleted);

        expect(bloc.state.onboardingCompleted, isTrue);
        verify(() => settingsService.setTermsAccepted(true)).called(1);
      });
    });

    group('AcceptSoftwareTermsEvent', () {
      test('writes softwareTermsAccepted=true and emits the new state', () async {
        final bloc = build();
        await bloc.stream.firstWhere((s) => s.hasWallet == false);

        bloc.add(const AcceptSoftwareTermsEvent());
        await bloc.stream.firstWhere((s) => s.softwareTermsAccepted);

        expect(bloc.state.softwareTermsAccepted, isTrue);
        verify(() => settingsService.setSoftwareTermsAccepted(true)).called(1);
      });
    });

    group('DebugAuthCompleteEvent', () {
      test(
        'creates debug wallet, sets appStore.wallet, emits hasWallet=true with openWallet',
        () async {
          final wallet = DebugWallet(7, 'Debug', _debugAddress);
          when(
            () => walletService.createDebugWallet(_debugAddress),
          ).thenAnswer((_) async => wallet);

          final bloc = build();
          await bloc.stream.firstWhere((s) => true);

          bloc.add(const DebugAuthCompleteEvent(address: _debugAddress));
          await bloc.stream.firstWhere(
            (s) => s.openWallet == wallet && s.hasWallet,
          );

          expect(bloc.state.hasWallet, isTrue);
          expect(bloc.state.openWallet, same(wallet));
          verify(() => walletService.createDebugWallet(_debugAddress)).called(1);
          verify(() => appStore.wallet = wallet).called(1);
          // Unlike LoadCurrentWalletEvent / LoadWalletEvent, the debug-auth
          // handler does not kick balance/history sync. Pinned because the
          // debug build path is for offline/dev use and must not touch the
          // network.
          verifyNever(() => balanceService.updateBalance(any()));
          verifyNever(() => balanceService.startSync(any()));
          verifyNever(() => transactionHistoryService.apiBasedSync());
        },
      );
    });
  });

  group('HomeEvent equality (sealed class props)', () {
    test('parameterless events are const-equal to themselves', () {
      expect(const CheckWalletExistsEvent(), const CheckWalletExistsEvent());
      expect(const LoadCurrentWalletEvent(), const LoadCurrentWalletEvent());
      expect(const DeleteCurrentWalletEvent(), const DeleteCurrentWalletEvent());
      expect(const SwitchWalletEvent(2), const SwitchWalletEvent(2));
      expect(const SwitchWalletEvent(2).props, [2]);
      expect(const SwitchWalletEvent(1), isNot(const SwitchWalletEvent(2)));
      expect(const CompleteOnboardingEvent(), const CompleteOnboardingEvent());
      expect(const AcceptSoftwareTermsEvent(), const AcceptSoftwareTermsEvent());
      // Default props from the sealed base class.
      expect(const CheckWalletExistsEvent().props, isEmpty);
    });

    test('LoadWalletEvent equality keys on the wallet payload', () {
      final w = DebugWallet(1, 'A', _debugAddress);
      expect(LoadWalletEvent(w), LoadWalletEvent(w));
      expect(LoadWalletEvent(w).props, [w, false]);
    });

    test('SyncWalletServicesEvent equality keys on the wallet payload', () {
      final w = DebugWallet(1, 'A', _debugAddress);
      expect(SyncWalletServicesEvent(w), SyncWalletServicesEvent(w));
      expect(SyncWalletServicesEvent(w).props, [w]);
    });

    test('DebugAuthCompleteEvent equality keys on the address string', () {
      expect(
        const DebugAuthCompleteEvent(address: _debugAddress),
        const DebugAuthCompleteEvent(address: _debugAddress),
      );
      expect(
        const DebugAuthCompleteEvent(address: _debugAddress).props,
        [_debugAddress],
      );
      expect(
        const DebugAuthCompleteEvent(address: 'a'),
        isNot(const DebugAuthCompleteEvent(address: 'b')),
      );
    });
  });
}
