import 'package:realunit_wallet/generated/i18n.dart';

/// Raised when a connection to a pinned DFX API host is refused because the
/// server chain does not lead to a pinned certificate authority, or because
/// the request does not use https.
///
/// Error states render exceptions with [toString], so it returns the existing
/// translated connection hint (the wording of the currency-list failure). The
/// refused [host] stays available to code and logs, not to the user.
class ApiCertificatePinException implements Exception {
  final String host;

  const ApiCertificatePinException(this.host);

  /// The translated text shown to the user.
  String get userMessage {
    try {
      return S.current.settingsCurrencyLoadFailedDescription;
    } on Error {
      // Localizations are not loaded yet (before the first frame); fall back
      // to the default wording of the same key.
      return const S().settingsCurrencyLoadFailedDescription;
    }
  }

  @override
  String toString() => userMessage;
}
