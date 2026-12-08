abstract final class WalletConnectAllowlist {
  static const allowedRegistrableDomains = [
    'aktionariat.com',
    'frankencoin.com',
  ];

  /// Aktionariat tenant host for RealUnit (same org, not a third provider).
  static const allowedExactHosts = ['shares.realunit.ch'];

  static const unsupportedProviderMessage =
      'WalletConnect is not supported for this provider.';

  static bool isAllowedOrigin(String? url) {
    final host = hostOf(url);
    if (host == null) return false;
    if (allowedExactHosts.contains(host)) return true;
    return allowedRegistrableDomains.any(
      (domain) => host == domain || host.endsWith('.$domain'),
    );
  }

  static String? hostOf(String? url) {
    final value = url?.trim();
    if (value == null || value.isEmpty) return null;

    // Only an explicit https origin counts. A bare host is what WalletKit
    // reports for a link-mode request, whose VALID status comes from the
    // peer's own metadata and not from a Verify attestation.
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }

    var host = uri.host.toLowerCase();
    while (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    // Do not strip `www.`: `www.shares.realunit.ch` must not collapse onto
    // the exact-host allowlist. `www.aktionariat.com` still matches via
    // `endsWith('.$domain')`.
    return host.isEmpty ? null : host;
  }
}
