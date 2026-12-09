import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_http_client.dart';

void main() {
  late List<Uri> sent;
  late WalletConnectHttpClient client;

  setUp(() {
    sent = [];
    client = WalletConnectHttpClient(
      client: MockClient((request) async {
        sent.add(request.url);
        return http.Response('ok', 200);
      }),
    );
  });

  test('a GET to the Verify server is sent', () async {
    final url = Uri.parse('https://verify.walletconnect.org/v3/attestation?projectId=p');

    final response = await client.get(url, headers: {'a': 'b'});

    expect(response.statusCode, 200);
    expect(sent, [url]);
  });

  test('a GET to the Verify server does not follow a redirect', () async {
    final requests = <http.BaseRequest>[];
    final redirecting = WalletConnectHttpClient(
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('', 302, headers: {'location': 'https://elsewhere.example/'});
      }),
    );

    final response = await redirecting.get(Uri.parse('https://verify.walletconnect.org/v3/public-key'));

    expect(response.statusCode, 403);
    expect(requests.single.followRedirects, isFalse);
    expect(requests.single.url.host, WalletConnectHttpClient.verifyHost);
  });

  test('the headers of a Verify GET are sent with it', () async {
    final requests = <http.BaseRequest>[];
    final recording = WalletConnectHttpClient(
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('ok', 200);
      }),
    );

    await recording.get(Uri.parse('https://verify.walletconnect.org/v3'), headers: {'a': 'b'});

    expect(requests.single.method, 'GET');
    expect(requests.single.headers['a'], 'b');
  });

  test('a GET to any other host is refused without a request', () async {
    for (final url in [
      'https://pulse.walletconnect.org/batch',
      'https://echo.walletconnect.org/p/clients',
      'https://verify.walletconnect.org.example.com/v3',
      'http://verify.walletconnect.org/v3',
      'https://user@verify.walletconnect.org/v3',
      'https://verify.walletconnect.org:8443/v3',
    ]) {
      final response = await client.get(Uri.parse(url));
      expect(response.statusCode, 403, reason: url);
    }
    expect(sent, isEmpty);
  });

  test('POST and DELETE are refused for every host', () async {
    final pulse = Uri.parse('https://pulse.walletconnect.org/batch');
    final verify = Uri.parse('https://verify.walletconnect.org/v3');

    expect((await client.post(pulse, body: '[]')).statusCode, 403);
    expect((await client.post(verify, body: '[]')).statusCode, 403);
    expect((await client.delete(pulse)).statusCode, 403);
    expect((await client.delete(verify)).statusCode, 403);
    expect(sent, isEmpty);
  });
}
