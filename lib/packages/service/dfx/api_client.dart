import 'dart:async';

import 'package:http/http.dart';
import 'package:realunit_wallet/generated/release_info.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/pinned_api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/pinning/pinned_api_hosts.dart';

/// HTTP client wrapper that tags every outgoing request with an `X-Client`
/// header, so the DFX API can attribute and trace realunit-app traffic.
///
/// Wraps the single shared [Client] in [AppStore.httpClient]; every service
/// — directly or via [DFXAuthService] — routes through it, so the header is
/// added to all calls without touching individual call sites.
///
/// [putIfAbsent] leaves any header a caller already set untouched.
///
/// Only the DFX API decides the client policy. [onUpgradeRequired] fires for
/// a 426 whose request went to the authority [policyAuthority] returns (the
/// DFX API host of the current network). A 426 from any other host is handed
/// back to the caller like every other error status. Without
/// [policyAuthority] no response fires [onUpgradeRequired].
class RealUnitApiClient extends BaseClient {
  static const _clientId = 'realunit-app';

  final Client _inner;
  final String Function()? _policyAuthority;

  void Function(UpgradeRequiredException error)? onUpgradeRequired;

  /// Without [inner], requests to the DFX API hosts are certificate-pinned
  /// through [PinnedApiClient].
  RealUnitApiClient([Client? inner, String Function()? policyAuthority])
    : _inner = inner ?? PinnedApiClient(pinnedHosts: pinnedApiHosts),
      _policyAuthority = policyAuthority;

  bool _isPolicyAuthority(Uri url) {
    final authority = _policyAuthority?.call();
    return authority != null && authority.isNotEmpty && url.authority == authority;
  }

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    request.headers.putIfAbsent('X-Client', () => _clientId);
    request.headers.putIfAbsent('X-Client-Version', () => releaseMarketingVersion);
    final response = await _inner.send(request);
    if (response.statusCode != 426 || !_isPolicyAuthority(request.url)) {
      return response;
    }

    final buffered = await Response.fromStream(response);
    final error = ApiException.fromBody(
      buffered.body,
      httpStatusCode: buffered.statusCode,
    ) as UpgradeRequiredException;
    onUpgradeRequired?.call(error);

    return StreamedResponse(
      Stream<List<int>>.fromIterable([buffered.bodyBytes]),
      buffered.statusCode,
      contentLength: buffered.contentLength,
      request: buffered.request,
      headers: buffered.headers,
      isRedirect: buffered.isRedirect,
      persistentConnection: buffered.persistentConnection,
      reasonPhrase: buffered.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
