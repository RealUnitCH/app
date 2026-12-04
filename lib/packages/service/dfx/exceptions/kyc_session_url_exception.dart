import 'package:realunit_wallet/generated/i18n.dart';

/// Raised when a KYC session URL returned by the API does not use the scheme
/// and host of the configured API. Authenticated KYC requests only go to that
/// host.
///
/// Error states render exceptions with [toString], so it returns the existing
/// translated user-data failure text. [detail] describes the cause for code
/// and logs, not for the user.
class KycSessionUrlException implements Exception {
  static const detail = 'KYC session URL is not on the configured API host';

  const KycSessionUrlException();

  /// The translated text shown to the user.
  String get userMessage {
    try {
      return S.current.userDataLoadFailed;
    } on Error {
      // Localizations are not loaded yet; fall back to the default wording of
      // the same key.
      return const S().userDataLoadFailed;
    }
  }

  @override
  String toString() => userMessage;
}
