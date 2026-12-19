abstract final class WalletConnectAllowlist {
  /// The only hosts a WalletConnect session may come from, each as the https
  /// origin `https://<host>`: exactly these hosts, no subdomain, no other
  /// scheme, port, path, query, fragment or user info. `Uri` drops the
  /// default port 443, which names the same origin.
  static const allowedHosts = ['shares.realunit.ch', 'app.dfx.swiss'];

  static const unsupportedProviderMessage =
      'WalletConnect is not supported for this provider.';

  static bool isAllowedOrigin(String? url) {
    final host = hostOf(url);
    return host != null && allowedHosts.contains(host);
  }

  /// The host of [url] when it is a plain https origin, otherwise null.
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
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    // A trailing dot or a `www.` prefix is another host and is not stripped.
    return uri.host.toLowerCase();
  }
}
