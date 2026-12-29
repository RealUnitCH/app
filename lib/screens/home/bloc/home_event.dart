part of 'home_bloc.dart';

sealed class HomeEvent extends Equatable {
  const HomeEvent();

  @override
  List<Object> get props => [];
}

final class CheckWalletExistsEvent extends HomeEvent {
  const CheckWalletExistsEvent();
}

final class LoadCurrentWalletEvent extends HomeEvent {
  const LoadCurrentWalletEvent();
}

final class DeleteCurrentWalletEvent extends HomeEvent {
  const DeleteCurrentWalletEvent({
    this.hardwareWalletEntries = false,
    this.walletId,
    this.completer,
  });

  /// Only with the hidden entries of a BitBox beside the software wallet
  /// (`SettingsPage.hardwareWalletEntries`) may a delete keep that other
  /// wallet (`WalletService.deleteCurrentWallet`). Without it the delete
  /// behaves as before the feature: the current wallet goes and the app
  /// returns to onboarding.
  final bool hardwareWalletEntries;

  /// Only with [hardwareWalletEntries]: the wallet the user confirmed to
  /// delete. The delete fails when another one is the current wallet by then.
  /// Null when nothing was chosen between two wallets.
  final int? walletId;

  /// Only with [hardwareWalletEntries]: completes once the wallet is deleted,
  /// or with the error of a delete that failed, so a caller can tell the user.
  /// Not part of [props].
  final Completer<void>? completer;

  @override
  List<Object> get props => [
    hardwareWalletEntries,
    ?walletId,
  ];
}

final class SwitchWalletEvent extends HomeEvent {
  const SwitchWalletEvent(this.id, {this.completer, this.mayStore});

  final int id;

  /// Completes once [id] is the open wallet, or with the error of a switch
  /// that failed, so a caller can tell the user. A wallet that is open already
  /// is left as it is, once every change before this event is done. Not part of
  /// [props].
  final Completer<void>? completer;

  /// Asked right before [id] is stored as the current wallet (see
  /// `WalletService.switchCurrentWallet`); false cancels the switch, so a
  /// caller that gave up waiting never sees the wallet change later. Not part
  /// of [props].
  final bool Function()? mayStore;

  @override
  List<Object> get props => [id];
}

/// Removes the current wallet only when it is a BitBox wallet whose stored
/// address cannot be used (`WalletService.currentWalletNeedsAddressRecovery`).
/// Any other current wallet stays as it is.
final class DiscardUnrecoverableBitboxWalletEvent extends HomeEvent {
  const DiscardUnrecoverableBitboxWalletEvent({this.hardwareWalletEntries = false});

  /// Passed on to the delete; see [DeleteCurrentWalletEvent.hardwareWalletEntries].
  final bool hardwareWalletEntries;

  @override
  List<Object> get props => [hardwareWalletEntries];
}

final class LoadWalletEvent extends HomeEvent {
  const LoadWalletEvent(this.wallet, {this.isNewWallet = false});

  final AWallet wallet;

  /// True only for a wallet the create flow generated and the user verified
  /// in this session. Restore, BitBox pairing and BitBox address recovery
  /// load with the default false.
  final bool isNewWallet;

  @override
  List<Object> get props => [wallet, isNewWallet];
}

final class SyncWalletServicesEvent extends HomeEvent {
  const SyncWalletServicesEvent(this.wallet);

  final AWallet wallet;

  @override
  List<Object> get props => [wallet];
}

final class CompleteOnboardingEvent extends HomeEvent {
  const CompleteOnboardingEvent();
}

final class AcceptSoftwareTermsEvent extends HomeEvent {
  const AcceptSoftwareTermsEvent();
}

final class DebugAuthCompleteEvent extends HomeEvent {
  const DebugAuthCompleteEvent({required this.address});

  final String address;

  @override
  List<Object> get props => [address];
}

final class HistorySyncStartedEvent extends HomeEvent {
  const HistorySyncStartedEvent();
}

final class HistorySyncFailedEvent extends HomeEvent {
  const HistorySyncFailedEvent();
}
