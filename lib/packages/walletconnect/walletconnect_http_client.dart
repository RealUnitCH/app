import 'package:http/http.dart' as http;
import 'package:reown_core/relay_client/websocket/i_http_client.dart';

/// The only HTTP traffic WalletKit may send: GET requests to the WalletConnect
/// Verify server. Every other request (the Pulse event upload, the push
/// registration, a Verify URL a pairing supplies) is answered locally with
/// 403 and never leaves the device. The relay itself is a WebSocket and does
/// not pass through this client.
class WalletConnectHttpClient extends IHttpClient {
  static const verifyHost = 'verify.walletconnect.org';

  final http.Client? _client;

  const WalletConnectHttpClient({http.Client? client}) : _client = client;

  static bool isAllowed(Uri url) =>
      url.scheme == 'https' && url.host == verifyHost && url.userInfo.isEmpty && !url.hasPort;

  static http.Response _refused() => http.Response('', 403);

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    if (!isAllowed(url)) return _refused();
    final client = _client;
    // Production path: a real request to the Verify server.
    // coverage:ignore-start
    if (client == null) return http.get(url, headers: headers);
    // coverage:ignore-end
    return client.get(url, headers: headers);
  }

  @override
  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) async => _refused();

  @override
  Future<http.Response> delete(Uri url, {Map<String, String>? headers}) async => _refused();
}
