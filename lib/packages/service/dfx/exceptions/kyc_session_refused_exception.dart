/// Thrown before any request when a KYC session URL from `startStep()` /
/// `continueKyc()` is not on the configured API host.
///
/// Authenticated KYC requests go only to the configured API host; a session URL
/// anywhere else is refused and no request is sent. The KYC and settings
/// screens map this refusal to their own localized error text.
class KycSessionRefused implements Exception {
  const KycSessionRefused();

  @override
  String toString() => 'KycSessionRefused: KYC session URL is not on the configured API host';
}
