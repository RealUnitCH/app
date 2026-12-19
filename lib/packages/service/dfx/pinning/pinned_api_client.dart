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
/// other host go through [unpinned]; their redirects are followed here, one
/// hop at a time, so a redirect to a pinned host is pinned as well.
///
/// [pinnedHosts] holds lower-case host names without a trailing dot; the app
/// passes `pinnedApiHosts` (`pinned_api_hosts.dart`).
class PinnedApiClient extends BaseClient {
  final Set<String> pinnedHosts;
  final Client _pinned;
  final Client _unpinned;

  PinnedApiClient({
    required this.pinnedHosts,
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
    if (!pinnedHosts.contains(host)) return _sendUnpinned(request);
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

  /// Sends [request] through the unpinned client without letting that client
  /// follow redirects: a redirect it followed itself would reach a pinned host
  /// with the platform trust store. The redirects the platform client
  /// (`dart:io`) follows are followed here instead, one hop at a time, up to
  /// [BaseRequest.maxRedirects]: those of GET and HEAD (301, 302, 303, 307,
  /// 308), and a 303 after a POST, which continues as a GET without a body.
  /// Every other redirect is returned to the caller, as `dart:io` returns it.
  /// A hop to a pinned host goes through [send] like any other request to it:
  /// pinned, https only, and its own redirects are not followed.
  Future<StreamedResponse> _sendUnpinned(BaseRequest request) async {
    final follow = request.followRedirects && _mayRedirect(request.method);
    request.followRedirects = false;
    var response = await _unpinned.send(request);
    if (!follow) return response;

    var current = request;
    for (var hops = 0; ; hops++) {
      final location = response.headers['location'];
      if (location == null || !_isFollowedRedirect(current.method, response.statusCode)) {
        return response;
      }
      await response.stream.drain<void>();
      if (hops >= request.maxRedirects) {
        throw ClientException('Redirect limit exceeded', current.url);
      }
      current = _redirected(current, current.url.resolve(location), response.statusCode);
      if (pinnedHosts.contains(normalizeHost(current.url.host))) return send(current);
      response = await _unpinned.send(current);
    }
  }

  static const _redirectStatuses = {
    HttpStatus.movedPermanently,
    HttpStatus.found,
    HttpStatus.seeOther,
    HttpStatus.temporaryRedirect,
    HttpStatus.permanentRedirect,
  };

  static bool _mayRedirect(String method) {
    final upper = method.toUpperCase();
    return upper == 'GET' || upper == 'HEAD' || upper == 'POST';
  }

  /// Whether `dart:io` follows a [status] redirect of a [method] request.
  static bool _isFollowedRedirect(String method, int status) {
    final upper = method.toUpperCase();
    if (upper == 'GET' || upper == 'HEAD') return _redirectStatuses.contains(status);
    if (upper == 'POST') return status == HttpStatus.seeOther;
    return false;
  }

  /// The next hop of a followed redirect: the same method, or GET after a 303
  /// to a POST (then without the body and its headers). Credentials are not
  /// carried to another origin.
  static Request _redirected(BaseRequest previous, Uri target, int status) {
    final toGet = status == HttpStatus.seeOther && previous.method.toUpperCase() == 'POST';
    final next = Request(toGet ? 'GET' : previous.method, target)
      ..followRedirects = false
      ..maxRedirects = previous.maxRedirects
      ..persistentConnection = previous.persistentConnection;
    final sameOrigin =
        target.scheme == previous.url.scheme &&
        target.host == previous.url.host &&
        target.port == previous.url.port;
    previous.headers.forEach((name, value) {
      final lower = name.toLowerCase();
      if (lower == 'host') return;
      if (!sameOrigin && (lower == 'authorization' || lower == 'cookie')) return;
      if (toGet && (lower == 'content-type' || lower == 'content-length')) return;
      next.headers[name] = value;
    });
    return next;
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
