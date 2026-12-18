import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:realunit_wallet/packages/walletconnect/reown_walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_http_client.dart';
import 'package:reown_core/pairing/pairing.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/verify/verify.dart';
import 'package:reown_walletkit/reown_walletkit.dart' show ReownWalletKit;

const _address = '0x1111111111111111111111111111111111111111';
const _signMethods = ['wc_sessionPropose', 'wc_sessionRequest', 'wc_sessionAuthenticate'];

/// A core whose Verify server and every other host answer locally.
ReownCore _offlineCore() => ReownCore(
  projectId: 'test',
  memoryStore: true,
  httpClient: WalletConnectHttpClient(
    client: MockClient((request) async => http.Response('', 404)),
  ),
);

/// Starts what WalletKit's sign engine needs to register its handlers,
/// without the relay connection.
Future<void> _startOffline(ReownWalletKit walletKit) async {
  await walletKit.core.storage.init();
  await walletKit.core.crypto.init();
  await walletKit.reOwnSign.init();
}

void main() {
  test('init starts WalletKit on the bound core, so every sign handler gets the relay message', () async {
    final cores = <ReownCore>[];
    final started = <ReownWalletKit>[];
    final engine = ReownWalletConnectEngine(
      createCore: () {
        final core = _offlineCore();
        cores.add(core);
        return core;
      },
      start: (walletKit) async {
        started.add(walletKit);
        await _startOffline(walletKit);
      },
    );

    await engine.init(address: _address, chainIds: const [1, 11155111]);
    await engine.init(address: _address, chainIds: const [1, 11155111]);

    expect(cores, hasLength(1));
    expect(started.single.core, same(cores.single));
    final core = cores.single;
    expect(core.verify, isNot(isA<Verify>()));
    final pairing = core.pairing as Pairing;
    for (final method in _signMethods) {
      expect(
        pairing.routerMapRequest[method]?.function,
        isA<EncryptedMessageRequestFunction>(),
        reason: method,
      );
    }
  });
}
