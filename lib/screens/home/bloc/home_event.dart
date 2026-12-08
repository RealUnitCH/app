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
  const DeleteCurrentWalletEvent();
}

final class SwitchWalletEvent extends HomeEvent {
  const SwitchWalletEvent(this.id);

  final int id;

  @override
  List<Object> get props => [id];
}

/// Removes the current wallet only when it is a BitBox wallet whose stored
/// address cannot be used (`WalletService.currentWalletNeedsAddressRecovery`).
/// Any other current wallet stays as it is.
final class DiscardUnrecoverableBitboxWalletEvent extends HomeEvent {
  const DiscardUnrecoverableBitboxWalletEvent();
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
