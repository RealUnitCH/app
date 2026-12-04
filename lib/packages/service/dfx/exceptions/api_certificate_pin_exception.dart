/// Raised when a connection to a pinned DFX API host is refused because the
/// server chain does not lead to a pinned certificate authority, or because
/// the request does not use https.
class ApiCertificatePinException implements Exception {
  final String host;

  const ApiCertificatePinException(this.host);

  @override
  String toString() => 'The connection to $host was refused: untrusted server certificate';
}
