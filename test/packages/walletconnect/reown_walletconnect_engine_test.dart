import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:realunit_wallet/packages/walletconnect/reown_walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_config.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_http_client.dart';
import 'package:reown_core/events/events.dart';
import 'package:reown_core/pairing/pairing.dart';
import 'package:reown_core/relay_client/websocket/i_http_client.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/verify/verify.dart';

const _address = '0x1111111111111111111111111111111111111111';
const _signMethods = ['wc_sessionPropose', 'wc_sessionRequest', 'wc_sessionAuthenticate'];

/// A core that starts without the relay connection, the connectivity plugin
/// and the heartbeat, and whose Verify server and every other host answer
/// locally. Everything else of WalletKit's own start runs.
class _OfflineCore extends ReownCore {
  _OfflineCore()
    : super(
        projectId: 'test',
        memoryStore: true,
        httpClient: WalletConnectHttpClient(
          client: MockClient((request) async => http.Response('', 404)),
        ),
      );

  @override
  Future<void> start() async {
    await storage.init();
    await crypto.init();
    await expirer.init();
    await pairing.init();
    await (events as Events).eventsTracker.init();
  }
}

void _expectBound(ReownCore core) {
  expect(core.verify, isNot(isA<Verify>()));
  final pairing = core.pairing as Pairing;
  for (final method in _signMethods) {
    expect(
      pairing.routerMapRequest[method]?.function,
      isA<EncryptedMessageRequestFunction>(),
      reason: method,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<ReownCore> cores;
  late ReownWalletConnectEngine engine;

  setUp(() {
    cores = [];
    engine = ReownWalletConnectEngine(
      createCore: () {
        final core = _OfflineCore();
        cores.add(core);
        return core;
      },
    );
  });

  test(
    'init starts WalletKit on a bound core, so every sign handler gets the relay message',
    () async {
      await engine.init(address: _address, chainIds: const [1, 11155111]);
      await engine.init(address: _address, chainIds: const [1, 11155111]);

      expect(cores, hasLength(1));
      _expectBound(cores.single);
    },
  );

  test('reset after a cold start opens WalletKit on a bound core and finds nothing left', () async {
    expect(await engine.reset(), isTrue);

    expect(cores, hasLength(1));
    _expectBound(cores.single);
  });

  test('the production core is the app project without logging, over WalletConnectHttpClient', () {
    final calls = <({String projectId, LogLevel logLevel, IHttpClient httpClient})>[];
    final core = _OfflineCore();

    final built = ReownWalletConnectEngine.createProductionCore(
      build: ({required projectId, required logLevel, required httpClient}) {
        calls.add((projectId: projectId, logLevel: logLevel, httpClient: httpClient));
        return core;
      },
    );

    expect(built, same(core));
    expect(calls.single.projectId, WalletConnectConfig.projectId);
    expect(calls.single.logLevel, LogLevel.nothing);
    expect(calls.single.httpClient, isA<WalletConnectHttpClient>());
    expect(
      ReownWalletConnectEngine.createProductionCore().projectId,
      WalletConnectConfig.projectId,
    );
  });
}
