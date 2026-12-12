part of 'settings_edit_name_cubit.dart';

abstract class SettingsEditNameState extends Equatable {
  const SettingsEditNameState();

  @override
  List<Object?> get props => [];
}

class SettingsEditNameInitial extends SettingsEditNameState {
  const SettingsEditNameInitial();
}

class SettingsEditNameLoading extends SettingsEditNameState {
  const SettingsEditNameLoading();
}

class SettingsEditNameReady extends SettingsEditNameState {
  final String url;

  const SettingsEditNameReady(this.url);

  @override
  List<Object?> get props => [url];
}

/// The submit was refused because the session URL is not on the configured
/// API host ([KycSessionRefused]). The form stays as it is; the page shows
/// its own localized text.
class SettingsEditNameSubmitRefused extends SettingsEditNameReady {
  const SettingsEditNameSubmitRefused(super.url);
}

class SettingsEditNamePending extends SettingsEditNameState {
  const SettingsEditNamePending();
}

class SettingsEditNameSubmitting extends SettingsEditNameState {
  final String url;

  const SettingsEditNameSubmitting(this.url);

  @override
  List<Object?> get props => [url];
}

class SettingsEditNameSuccess extends SettingsEditNameState {
  const SettingsEditNameSuccess();
}

class SettingsEditNameFailure extends SettingsEditNameState {
  final String message;

  /// The session URL was not on the configured API host
  /// ([KycSessionRefused]); the page shows its own localized text.
  final bool refused;

  const SettingsEditNameFailure(this.message, {this.refused = false});

  @override
  List<Object?> get props => [message, refused];
}
