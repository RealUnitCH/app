import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:http/http.dart';
import 'package:http/io_client.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/api_certificate_pins.dart';

/// A [SecurityContext] that trusts only [authorities], not the platform trust
/// store.
SecurityContext pinnedSecurityContext([
  List<PinnedCertificateAuthority> authorities = pinnedCertificateAuthorities,
]) {
  final context = SecurityContext(withTrustedRoots: false);
  for (final authority in authorities) {
    context.setTrustedCertificatesBytes(utf8.encode(authority.pem));
  }
  return context;
}

/// HTTP client that pins the certificate authorities of the DFX API hosts.
///
/// Requests to a host in [pinnedHosts] go over https through a client that
/// trusts only the pinned authorities and does not follow redirects. A chain
/// that does not lead to a pinned authority fails with the
/// [HandshakeException] of the refused handshake, and a request without https
/// fails with a [HandshakeException] before anything is sent, so callers see
/// the same error as for any other failed TLS handshake. Requests to every
/// other host go through [unpinned] unchanged.
class PinnedApiClient extends BaseClient {
  final Set<String> pinnedHosts;
  final Client _pinned;
  final Client _unpinned;

  PinnedApiClient({
    this.pinnedHosts = pinnedApiHosts,
    SecurityContext? context,
    Client? unpinned,
  }) : _pinned = IOClient(
         HttpClient(context: context ?? pinnedSecurityContext())
           ..badCertificateCallback = (_, _, _) => false,
       ),
       _unpinned = unpinned ?? Client();

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    final host = normalizeHost(request.url.host);
    if (!pinnedHosts.contains(host)) return _unpinned.send(request);
    if (request.url.scheme != 'https') {
      developer.log('Plain http to $host refused', name: 'PinnedApiClient');
      throw const HandshakeException('A pinned host requires https');
    }

    request.followRedirects = false;
    try {
      return await _pinned.send(request);
    } on HandshakeException catch (e) {
      developer.log('TLS check for $host refused: ${e.message}', name: 'PinnedApiClient');
      rethrow;
    }
  }

  /// Lower case without trailing dots, so `api.dfx.swiss.` (the fully
  /// qualified form) matches the pinned `api.dfx.swiss`.
  static String normalizeHost(String host) {
    var normalized = host.toLowerCase();
    while (normalized.endsWith('.')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  @override
  void close() {
    _pinned.close();
    _unpinned.close();
  }
}
