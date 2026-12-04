import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:http/http.dart';
import 'package:http/io_client.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_certificate_pin_exception.dart';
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
/// that does not lead to a pinned authority, or a request without https,
/// fails with [ApiCertificatePinException]. Requests to every other host go
/// through [unpinned] unchanged.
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

  // @no-integration-test: the TLS handshake runs in the Dart runtime's TLS
  // stack on the device; no integration_test/ harness exists in this repo
  // yet. The unit tests drive real handshakes against a local TLS server with
  // throwaway certificates (pinned, backup, foreign, incomplete chain).
  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    final host = normalizeHost(request.url.host);
    if (!pinnedHosts.contains(host)) return _unpinned.send(request);
    if (request.url.scheme != 'https') throw ApiCertificatePinException(host);

    request.followRedirects = false;
    try {
      return await _pinned.send(request);
    } on HandshakeException catch (e) {
      developer.log('TLS check for $host refused: ${e.message}', name: 'PinnedApiClient');
      throw ApiCertificatePinException(host);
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
