import 'dart:async';

import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/user/dto/user_dto.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';

/// The account context a GET /v2/user request was started in: the open wallet
/// and the [AccountSync] generation (bumped by every open, switch, close and
/// network switch). Taken with [AccountSync.capture] before the request starts
/// and handed back to [AccountSync.applyFromUser] with its answer.
final class AccountSyncCapture {
  const AccountSyncCapture._(this._generation, this._wallet);

  final int _generation;
  final AWallet? _wallet;
}

/// Applies the account defaults from GET /v2/user (display currency and the
/// pay access capability) when a wallet opens or is replaced, and clears the
/// non-persisted defaults when it closes.
///
/// Every answer is applied only while the account context it was requested
/// in is still current: the same open wallet and no open, switch, close or
/// network switch since the request started. An older answer therefore never
/// overwrites a newer one, and the answer of another account or of the other
/// network (mainnet / testnet) is dropped.
///
/// Extracted from [WalletApp] so open / close / A→B can be tested without
/// pumping the full app (same seam idea as boot_navigation).
class AccountSync {
  AccountSync({
    required SettingsBloc settings,
    required DfxKycService kyc,
    required AWallet? Function() currentWallet,
  }) : _settings = settings,
       _kyc = kyc,
       _currentWallet = currentWallet;

  final SettingsBloc _settings;
  final DfxKycService _kyc;
  final AWallet? Function() _currentWallet;

  /// Waits before each retry of a failed GET /v2/user, so a short outage at
  /// open does not leave an explicit refusal of the API unknown.
  static const _retryDelays = [Duration(seconds: 2), Duration(seconds: 5)];

  /// Only a software wallet is fetched again after a failure: it is the only
  /// one that can pay, and it signs the auth message without the user. On a
  /// BitBox every attempt without a cached signature asks on the device again,
  /// also right after the user cancelled it there.
  static bool _mayFetchAgain(AWallet? wallet) => wallet?.walletType == WalletType.software;

  int _generation = 0;
  int? _fetchingGeneration;

  /// Captures the current account context before a GET /v2/user that is not
  /// started by this class (the KYC check), for [applyFromUser].
  AccountSyncCapture capture() => AccountSyncCapture._(_generation, _currentWallet());

  /// Applies an already-fetched GET /v2/user response (KYC path) only if the
  /// account context of [captured] is still current. A later open, switch,
  /// close or network switch drops it, even when the same wallet is open
  /// again (a network switch keeps the wallet but changes the backend).
  void applyFromUser(UserDto user, {required AccountSyncCapture captured}) {
    if (captured._generation != _generation) return;
    final open = _currentWallet();
    if (open == null || !identical(open, captured._wallet)) return;
    // Newer than any fetch of this class still in flight: drop that one.
    _generation++;
    _dispatch(user);
  }

  void onOpened(AWallet? wallet) {
    final generation = ++_generation;
    unawaited(_apply(generation, wallet));
  }

  void onClosed() {
    _generation++;
    _settings.add(const ClearAccountCurrencyEvent());
    _settings.add(const ClearAccountPayAccessEvent());
  }

  /// Fetches the account again when the app returns to the foreground while
  /// the pay access is still unknown, so an outage longer than the retries at
  /// open does not leave an explicit refusal of the API unknown for the whole
  /// session.
  void onResumed() {
    final open = _currentWallet();
    if (!_mayFetchAgain(open) || _fetchingGeneration == _generation) return;
    if (_settings.state.payAccess != AccountPayAccess.unknown) return;
    onOpened(open);
  }

  /// Mainnet and testnet are separate backends with separate account records:
  /// after a network switch the pay access of the previous backend no longer
  /// applies, so it is forgotten and the open account is fetched again.
  void onNetworkChanged() {
    _generation++;
    _settings.add(const ClearAccountPayAccessEvent());
    final open = _currentWallet();
    if (open == null) return;
    onOpened(open);
  }

  void onSwitched(AWallet? wallet) {
    _settings.add(const ClearAccountCurrencyEvent());
    _settings.add(const ClearAccountPayAccessEvent());
    onOpened(wallet);
  }

  Future<void> _apply(int generation, AWallet? captured) async {
    _fetchingGeneration = generation;
    try {
      await _fetch(generation, captured);
    } finally {
      if (_fetchingGeneration == generation) _fetchingGeneration = null;
    }
  }

  Future<void> _fetch(int generation, AWallet? captured) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final user = await _kyc.getUser();
        if (!_isCurrent(generation, captured)) return;
        _dispatch(user);
        return;
      } catch (_) {
        // Account defaults are display state; boot must not fail if /v2/user is
        // unavailable. After the last retry the pay access stays unknown, which
        // offers pay as before the capability existed.
        if (attempt >= _retryDelays.length || !_mayFetchAgain(captured)) return;
      }
      await Future<void>.delayed(_retryDelays[attempt]);
      if (!_isCurrent(generation, captured)) return;
    }
  }

  bool _isCurrent(int generation, AWallet? captured) =>
      generation == _generation && identical(_currentWallet(), captured);

  void _dispatch(UserDto user) {
    final currency = user.currency;
    if (currency != null) _settings.add(ApplyAccountCurrencyEvent(currency));
    // A backend without the capability (null) does not gate pay: the action
    // behaves as before the capability existed.
    _settings.add(
      ApplyAccountPayAccessEvent(user.capabilities.canPayWithRealUnit ?? true),
    );
  }
}
