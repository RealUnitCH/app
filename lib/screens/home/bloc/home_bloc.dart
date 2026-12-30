import 'dart:async';
import 'dart:developer' as developer;

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/settings_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

part 'home_event.dart';
part 'home_state.dart';

class HomeBloc extends Bloc<HomeEvent, HomeState> {
  HomeBloc(
    this._walletService,
    this._balanceService,
    this._transactionHistoryService,
    this._settingsService,
    this._appStore,
    this._bitboxService, {
    WalletConnectService? walletConnectService,
  })  : _walletConnectService = walletConnectService,
        super(const HomeState()) {
    on<CheckWalletExistsEvent>(_onCheckWalletExists);
    on<LoadCurrentWalletEvent>(_onLoadCurrentWallet);
    on<LoadWalletEvent>(_onLoadWallet);
    on<SyncWalletServicesEvent>(_onSyncWalletServices);
    on<DeleteCurrentWalletEvent>(_onDeleteCurrentWallet);
    on<SwitchWalletEvent>(_onSwitchWallet);
    on<DiscardUnrecoverableBitboxWalletEvent>(_onDiscardUnrecoverableBitboxWallet);
    on<CompleteOnboardingEvent>(_onCompleteOnboarding);
    on<AcceptSoftwareTermsEvent>(_onAcceptSoftwareTerms);
    on<DebugAuthCompleteEvent>(_onDebugAuthComplete);
    on<HistorySyncStartedEvent>(_onHistorySyncStarted);
    on<HistorySyncFailedEvent>(_onHistorySyncFailed);

    add(const CheckWalletExistsEvent());
  }

  final WalletService _walletService;
  final BalanceService _balanceService;
  final TransactionHistoryService _transactionHistoryService;
  final SettingsService _settingsService;
  final AppStore _appStore;
  final BitboxService _bitboxService;
  final WalletConnectService? _walletConnectService;

  /// The newest change of the current wallet, or null before the first one.
  /// Never completes with an error.
  Future<void>? _lastWalletChange;

  /// Runs [change] once every change of the current wallet before it is done.
  /// Events run concurrently and a change waits up to seconds, e.g. for
  /// WalletConnect: a switch in the middle of a delete would make the delete
  /// remove the wallet the user just opened.
  Future<void> _afterWalletChanges(Future<void> Function() change) async {
    final previous = _lastWalletChange;
    final done = Completer<void>();
    _lastWalletChange = done.future;
    try {
      if (previous != null) await previous;
      await change();
    } finally {
      done.complete();
    }
  }

  void _onCheckWalletExists(CheckWalletExistsEvent event, Emitter<HomeState> emit) {
    final hasWallet = _walletService.hasWallet();
    emit(
      state.copyWith(
        hasWallet: hasWallet,
        softwareTermsAccepted: _settingsService.isSoftwareTermsAccepted,
        onboardingCompleted: hasWallet ? _settingsService.isTermsAccepted : false,
      ),
    );
  }

  Future<void> _onLoadCurrentWallet(LoadCurrentWalletEvent event, Emitter<HomeState> emit) async {
    if (state.openWallet != null || !_walletService.hasWallet()) return;

    emit(state.copyWith(isLoadingWallet: true));

    try {
      // Self-heal gate: a BitBox row persisted with an empty/invalid address would
      // crash the dashboard build via `EthereumAddress.fromHex("")`. Divert to the
      // address-recovery pairing flow before we ever load such a wallet into the
      // AppStore. A healthy wallet returns false and falls through; sits inside the
      // try so an unexpected throw is handled as a load failure below (spinner
      // cleared) instead of leaving `isLoadingWallet` stuck true.
      if (await _walletService.currentWalletNeedsAddressRecovery()) {
        emit(state.copyWith(isLoadingWallet: false, bitboxAddressRecoveryNeeded: true));
        return;
      }

      final wallet = await _walletService.getCurrentWallet();
      _appStore.wallet = wallet;

      emit(
        state.copyWith(
          openWallet: wallet,
          isLoadingWallet: false,
        ),
      );
    } catch (e) {
      developer.log('Something went wrong during wallet loading', error: e);
      emit(state.copyWith(isLoadingWallet: false));

      return;
    }

    // startSync also fetches the balance at once.
    _balanceService.startSync(_appStore.primaryAddress);
    _syncHistory();
  }

  Future<void> _onSwitchWallet(SwitchWalletEvent event, Emitter<HomeState> emit) =>
      _afterWalletChanges(() => _switchWallet(event, emit));

  Future<void> _switchWallet(SwitchWalletEvent event, Emitter<HomeState> emit) async {
    // Decided here, after the changes before this one: while a switch waits
    // for WalletConnect the wallet it leaves is still the open one, so a caller
    // that compares with the state itself would drop a switch back. The open
    // wallet is not switched again: a switch resets its dApp session and clears
    // its sign-in signature, which a BitBox would have to confirm once more.
    if (state.openWallet?.id == event.id) {
      event.completer?.complete();
      return;
    }
    final AWallet wallet;
    try {
      wallet = await _walletService.switchCurrentWallet(event.id, mayStore: event.mayStore);
    } catch (e, st) {
      developer.log('Wallet switch failed', error: e, stackTrace: st);
      event.completer?.completeError(e, st);
      return;
    }
    try {
      // A WalletConnect session belongs to the wallet the user leaves.
      await _walletConnectService?.reset();
    } catch (e, st) {
      developer.log('WalletConnect reset after a wallet switch failed', error: e, stackTrace: st);
    }
    try {
      await _openInPlace(wallet, emit);
      event.completer?.complete();
    } catch (e, st) {
      developer.log('Opening the switched wallet failed', error: e, stackTrace: st);
      event.completer?.completeError(e, st);
    }
  }

  /// Opens the stored [wallet] in place of the one the user leaves and starts
  /// its sync.
  Future<void> _openInPlace(AWallet wallet, Emitter<HomeState> emit) async {
    try {
      // The user confirmed a pending referral code for the wallet they leave,
      // and its binding cannot be undone: ask again before [wallet] gets it.
      await revokePendingReferralConfirmation();
    } catch (e, st) {
      developer.log('Could not revoke the referral confirmation', error: e, stackTrace: st);
    }
    _replaceOpenWallet(wallet);
    emit(
      state.copyWith(
        openWallet: wallet,
        hasWallet: true,
        isLoadingWallet: false,
        // The flag belonged to the wallet that is left.
        bitboxAddressRecoveryNeeded: false,
      ),
    );
    // startSync also fetches the balance at once.
    _balanceService.startSync(_appStore.primaryAddress);
    _syncHistory();
  }

  /// Sets [wallet] in place of the wallet the user leaves. Until this call the
  /// left wallet is still the one in [AppStore], so an unlock or a sign-in of it
  /// can start or finish after the switch or the delete cleared the state it
  /// began with. Synchronous on purpose: the pending unlock is dropped before
  /// the change, so it cannot write the left wallet back, and a token that
  /// arrived for the left wallet never authenticates [wallet].
  void _replaceOpenWallet(AWallet wallet) {
    _walletService.forceLockCurrentWallet();
    _appStore.wallet = wallet;
    _appStore.sessionCache.clearAuthToken();
  }

  Future<void> _onDeleteCurrentWallet(
    DeleteCurrentWalletEvent event,
    Emitter<HomeState> emit,
  ) async {
    if (!event.hardwareWalletEntries) {
      await _deleteCurrentWallet(event, emit);
      return;
    }
    await _afterWalletChanges(() => _deleteOneWallet(event, emit));
  }

  /// The delete with the hidden entries. Only inside [_afterWalletChanges].
  Future<void> _deleteOneWallet(DeleteCurrentWalletEvent event, Emitter<HomeState> emit) async {
    try {
      final confirmedId = event.walletId;
      if (confirmedId != null && confirmedId != state.openWallet?.id) {
        throw StateError('The wallet to delete is not open any more');
      }
      await _deleteCurrentWallet(event, emit);
      event.completer?.complete();
    } catch (e, st) {
      developer.log('Deleting one of two wallets failed', error: e, stackTrace: st);
      await _openAfterFailedDelete(emit);
      event.completer?.completeError(e, st);
    }
  }

  /// Ends the loading state of a delete that failed. While it lasts the boot
  /// navigation waits, also with the PIN prompt after the app was in the
  /// background. A delete that failed after the row was gone has already made
  /// the other wallet the current one, so that one is opened.
  Future<void> _openAfterFailedDelete(Emitter<HomeState> emit) async {
    AWallet? wallet;
    try {
      if (!await _walletService.currentWalletNeedsAddressRecovery()) {
        wallet = await _walletService.getCurrentWallet();
      }
    } catch (e, st) {
      developer.log('No wallet to open after a failed delete', error: e, stackTrace: st);
    }
    if (wallet == null || wallet.id == state.openWallet?.id) {
      emit(state.copyWith(isLoadingWallet: false));
      return;
    }
    await _openInPlace(wallet, emit);
  }

  Future<void> _deleteCurrentWallet(
    DeleteCurrentWalletEvent event,
    Emitter<HomeState> emit,
  ) async {
    emit(state.copyWith(isLoadingWallet: true));

    final deletedIsBitbox = state.openWallet?.walletType == WalletType.bitbox;
    await _appStore.sessionCache.clear();
    if (deletedIsBitbox) {
      await _bitboxService.detachConnectedDevice();
    }
    await _walletConnectService?.reset();
    if (_walletService.hasWallet()) {
      // Without the hidden entries this always returns null: the delete runs
      // as before the feature, also when older rows are left on the device.
      final remainingId = await _walletService.deleteCurrentWallet(
        hardwareWalletEntries: event.hardwareWalletEntries,
        walletId: event.walletId,
      );
      if (remainingId != null) {
        await _openInPlace(await _walletService.getWalletById(remainingId), emit);
        return;
      }
      _settingsService.setTermsAccepted(false);
    }
    if (!deletedIsBitbox) {
      _bitboxService.stopConnectionStatusObserver();
    }
    // Drop any stashed payment deeplink so it cannot replay into a re-onboarded
    // wallet. Covers every DeleteCurrentWalletEvent path that leaves no wallet
    // (settings delete and BitBox recovery cancel), including those that never
    // call PinAuthCubit.reset(). A delete that keeps the other wallet returned
    // above: its links stay for that wallet, see [_openInPlace].
    clearPendingPaymentDeeplink();
    clearKycAfterOnboarding();
    clearPendingWalletConnect();
    // A pending referral code must not be credited to the next wallet either;
    // unlike the deeplink that binding cannot be undone.
    await clearPendingReferralCode();
    emit(
      HomeState(
        hasWallet: false,
        openWallet: null,
        isLoadingWallet: false,
        softwareTermsAccepted: state.softwareTermsAccepted,
      ),
    );
  }

  Future<void> _onDiscardUnrecoverableBitboxWallet(
    DiscardUnrecoverableBitboxWalletEvent event,
    Emitter<HomeState> emit,
  ) async {
    if (!event.hardwareWalletEntries) {
      await _discardUnrecoverableBitboxWallet(event, emit);
      return;
    }
    // The check runs after the changes before it too, so it looks at the wallet
    // that is current then.
    await _afterWalletChanges(() => _discardUnrecoverableBitboxWallet(event, emit));
  }

  Future<void> _discardUnrecoverableBitboxWallet(
    DiscardUnrecoverableBitboxWalletEvent event,
    Emitter<HomeState> emit,
  ) async {
    final bool needsRecovery;
    try {
      needsRecovery = await _walletService.currentWalletNeedsAddressRecovery();
    } catch (e) {
      developer.log('Could not check the BitBox address recovery', error: e);
      return;
    }
    if (!needsRecovery) {
      // Nothing to discard. Clear a stale flag so the boot navigation leaves
      // the recovery page.
      if (state.bitboxAddressRecoveryNeeded) {
        emit(state.copyWith(bitboxAddressRecoveryNeeded: false));
      }
      return;
    }
    final delete = DeleteCurrentWalletEvent(hardwareWalletEntries: event.hardwareWalletEntries);
    if (event.hardwareWalletEntries) {
      await _deleteOneWallet(delete, emit);
    } else {
      await _deleteCurrentWallet(delete, emit);
    }
    // No wallet is open here, so the delete does not know it was a BitBox. The
    // detach comes last: nothing may delay the delete after the check above.
    await _bitboxService.detachConnectedDevice();
  }

  Future<void> _onLoadWallet(LoadWalletEvent event, Emitter<HomeState> emit) async {
    // Only a wallet created and verified in this session opens KYC after
    // onboarding; any other load (restore, BitBox) drops an older marker.
    if (event.isNewWallet) {
      markKycAfterOnboarding();
    } else {
      clearKycAfterOnboarding();
    }
    _updateWallet(event.wallet);
    // A wallet that loaded cleanly here (including a freshly healed BitBox
    // address) means recovery is done — clear the flag so `_navigate` routes to
    // the dashboard instead of back to the recovery page.
    emit(
      state.copyWith(
        hasWallet: true,
        openWallet: _appStore.wallet,
        isLoadingWallet: false,
        bitboxAddressRecoveryNeeded: false,
      ),
    );
  }

  void _onSyncWalletServices(
    SyncWalletServicesEvent event,
    Emitter<HomeState> emit,
  ) => _updateWallet(event.wallet);

  void _onCompleteOnboarding(HomeEvent event, Emitter<HomeState> emit) {
    _settingsService.setTermsAccepted(true);
    emit(state.copyWith(onboardingCompleted: true));
  }

  void _onAcceptSoftwareTerms(AcceptSoftwareTermsEvent event, Emitter<HomeState> emit) {
    _settingsService.setSoftwareTermsAccepted(true);
    emit(state.copyWith(softwareTermsAccepted: true));
  }

  Future<void> _onDebugAuthComplete(DebugAuthCompleteEvent event, Emitter<HomeState> emit) async {
    final wallet = await _walletService.createDebugWallet(event.address);
    _appStore.wallet = wallet;
    emit(state.copyWith(hasWallet: true, openWallet: wallet));
  }

  void _updateWallet(AWallet wallet) {
    _appStore.wallet = wallet;
    // startSync also fetches the balance at once.
    _balanceService.startSync(_appStore.primaryAddress);
    _syncHistory();
  }

  void _syncHistory() {
    unawaited(() async {
      add(const HistorySyncStartedEvent());
      try {
        await _transactionHistoryService.apiBasedSync();
      } catch (e, st) {
        developer.log(
          'Transaction history sync failed',
          error: e,
          stackTrace: st,
        );
        add(const HistorySyncFailedEvent());
      }
    }());
  }

  void _onHistorySyncStarted(
    HistorySyncStartedEvent event,
    Emitter<HomeState> emit,
  ) {
    // Only emit when a previous failure is actually being cleared: every sync
    // start would otherwise push an identical state and rebuild the home tree.
    if (!state.historySyncFailed) return;
    emit(state.copyWith(historySyncFailed: false));
  }

  void _onHistorySyncFailed(
    HistorySyncFailedEvent event,
    Emitter<HomeState> emit,
  ) {
    emit(state.copyWith(historySyncFailed: true));
  }
}
