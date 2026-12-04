/// Raised when a KYC session URL returned by the API does not use the scheme
/// and host of the configured API. Authenticated KYC requests only go to that
/// host.
class KycSessionUrlException implements Exception {
  const KycSessionUrlException();

  @override
  String toString() => 'KYC session URL is not on the configured API host';
}
