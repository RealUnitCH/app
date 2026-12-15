part of 'settings_edit_address_cubit.dart';

abstract class SettingsEditAddressState extends Equatable {
  const SettingsEditAddressState();

  @override
  List<Object?> get props => [];
}

class SettingsEditAddressInitial extends SettingsEditAddressState {
  const SettingsEditAddressInitial();
}

class SettingsEditAddressLoading extends SettingsEditAddressState {
  const SettingsEditAddressLoading();
}

class SettingsEditAddressReady extends SettingsEditAddressState {
  final String url;

  const SettingsEditAddressReady(this.url);

  @override
  List<Object?> get props => [url];
}

/// The submit was refused because the session URL is not on the configured
/// API host ([KycSessionRefused]). The form stays as it is; the page shows
/// its own localized text.
class SettingsEditAddressSubmitRefused extends SettingsEditAddressReady {
  const SettingsEditAddressSubmitRefused(super.url);
}

class SettingsEditAddressPending extends SettingsEditAddressState {
  const SettingsEditAddressPending();
}

class SettingsEditAddressSubmitting extends SettingsEditAddressState {
  final String url;

  const SettingsEditAddressSubmitting(this.url);

  @override
  List<Object?> get props => [url];
}

class SettingsEditAddressSuccess extends SettingsEditAddressState {
  const SettingsEditAddressSuccess();
}

class SettingsEditAddressFailure extends SettingsEditAddressState {
  final String message;

  /// The session URL was not on the configured API host
  /// ([KycSessionRefused]); the page shows its own localized text.
  final bool refused;

  const SettingsEditAddressFailure(this.message, {this.refused = false});

  @override
  List<Object?> get props => [message, refused];
}
