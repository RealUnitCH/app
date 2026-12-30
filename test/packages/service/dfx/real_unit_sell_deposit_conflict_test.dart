import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/repository/cache_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/payment/sell_exceptions.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/broadcast_transaction_request_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_sell_payment_info_service.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';

class _MockAppStore extends Mock implements AppStore {}

class _MockCacheRepository extends Mock implements CacheRepository {}

class _MockWalletService extends Mock implements WalletService {}

const _depositHash = '0x1111111111111111111111111111111111111111111111111111111111111111';

// The 409 bodies of DFXswiss/backend#6998: a live earlier deposit, an earlier
// leg the node does not know yet, and the deposit lock wait.
final _withTxHash = {
  'statusCode': 409,
  'error': 'Conflict',
  'message':
      'The deposit of transaction request 17 is not confirmed yet. Confirm that request with its transaction hash',
  'transactionRequestId': 17,
  'txHash': _depositHash,
};
final _withoutTxHash = {
  'statusCode': 409,
  'error': 'Conflict',
  'message':
      'A transaction relayed for transaction request 17 is not known to the node yet. Retry later',
  'transactionRequestId': 17,
};
final _lockWait = {
  'statusCode': 409,
  'error': 'Conflict',
  'message': 'Another deposit check of this sell route is running. Retry later',
};

const _signed = BroadcastTransactionRequestDto(
  unsignedTx: '0xunsigned',
  r: '0x1',
  s: '0x2',
  v: 27,
);

void main() {
  late _MockAppStore appStore;

  setUp(() {
    appStore = _MockAppStore();
    final session = SessionCache(_MockCacheRepository())..setAuthToken('jwt-1');
    when(
      () => appStore.apiConfig,
    ).thenReturn(const ApiConfig(networkMode: NetworkMode.mainnet));
    when(() => appStore.sessionCache).thenReturn(session);
  });

  RealUnitSellPaymentInfoService build(http.Client client) {
    when(() => appStore.httpClient).thenReturn(RealUnitApiClient(client));
    return RealUnitSellPaymentInfoService(appStore, _MockWalletService());
  }

  MockClient respond(Object body, int status) => MockClient(
    (_) async => http.Response(body is String ? body : jsonEncode(body), status),
  );

  final calls = <String, Future<Object?> Function(RealUnitSellPaymentInfoService)>{
    'unsigned-transactions': (s) => s.createUnsignedTransactions(42),
    'broadcast': (s) => s.broadcastTransaction(42, _signed),
  };

  for (final call in calls.entries) {
    group('${call.key} 409', () {
      test(
        'with txHash → SellDepositPendingException naming the earlier request and hash',
        () async {
          await expectLater(
            call.value(build(respond(_withTxHash, 409))),
            throwsA(
              isA<SellDepositPendingException>()
                  .having(
                    (e) => e.transactionRequestId,
                    'transactionRequestId',
                    17,
                  )
                  .having((e) => e.txHash, 'txHash', _depositHash)
                  .having(
                    (e) => e.canConfirmEarlierRequest,
                    'canConfirmEarlierRequest',
                    isTrue,
                  ),
            ),
          );
        },
      );

      test(
        'without txHash → SellDepositPendingException with nothing to confirm',
        () async {
          await expectLater(
            call.value(build(respond(_withoutTxHash, 409))),
            throwsA(
              isA<SellDepositPendingException>()
                  .having(
                    (e) => e.transactionRequestId,
                    'transactionRequestId',
                    17,
                  )
                  .having((e) => e.txHash, 'txHash', isNull)
                  .having(
                    (e) => e.canConfirmEarlierRequest,
                    'canConfirmEarlierRequest',
                    isFalse,
                  ),
            ),
          );
        },
      );

      test(
        'lock wait with only a message → SellDepositPendingException, nothing to confirm',
        () async {
          await expectLater(
            call.value(build(respond(_lockWait, 409))),
            throwsA(
              isA<SellDepositPendingException>()
                  .having(
                    (e) => e.transactionRequestId,
                    'transactionRequestId',
                    isNull,
                  )
                  .having(
                    (e) => e.canConfirmEarlierRequest,
                    'canConfirmEarlierRequest',
                    isFalse,
                  ),
            ),
          );
        },
      );

      test('a 409 body that is no JSON is still the refusal', () async {
        await expectLater(
          call.value(build(respond('Conflict', 409))),
          throwsA(isA<SellDepositPendingException>()),
        );
      });

      test('a 409 field of another type is still the refusal, with nothing to confirm', () async {
        await expectLater(
          call.value(build(respond({..._withTxHash, 'transactionRequestId': '17'}, 409))),
          throwsA(
            isA<SellDepositPendingException>().having(
              (e) => e.canConfirmEarlierRequest,
              'canConfirmEarlierRequest',
              isFalse,
            ),
          ),
        );
      });

      test('a txHash without transactionRequestId has nothing to confirm', () async {
        final body = Map<String, Object?>.of(_withTxHash)..remove('transactionRequestId');
        await expectLater(
          call.value(build(respond(body, 409))),
          throwsA(
            isA<SellDepositPendingException>()
                .having((e) => e.transactionRequestId, 'transactionRequestId', isNull)
                .having((e) => e.canConfirmEarlierRequest, 'canConfirmEarlierRequest', isFalse),
          ),
        );
      });

      test('a 409 JSON body that is no object is still the refusal, nothing to confirm', () async {
        await expectLater(
          call.value(build(respond('[17, "$_depositHash"]', 409))),
          throwsA(
            isA<SellDepositPendingException>().having(
              (e) => e.canConfirmEarlierRequest,
              'canConfirmEarlierRequest',
              isFalse,
            ),
          ),
        );
      });

      test('an empty 409 body is still the refusal', () async {
        await expectLater(
          call.value(build(respond('', 409))),
          throwsA(isA<SellDepositPendingException>()),
        );
      });

      test('another status stays a plain ApiException', () async {
        await expectLater(
          call.value(build(respond({'statusCode': 400, 'message': 'no'}, 400))),
          throwsA(
            predicate(
              (e) => e is ApiException && e is! SellDepositPendingException,
            ),
          ),
        );
      });
    });
  }

  group('confirmEarlierSellRequest', () {
    test('PUTs the hash to the confirm of the earlier request', () async {
      Uri? uri;
      Map<String, dynamic>? body;
      final client = MockClient((request) async {
        uri = request.url;
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{}', 200);
      });

      await build(client).confirmEarlierSellRequest(17, _depositHash);

      expect(uri!.path, '/v1/realunit/sell/17/confirm');
      expect(body, {'txHash': _depositHash});
    });

    test('409 already confirmed → AlreadyConfirmedException', () async {
      final client = respond({
        'statusCode': 409,
        'error': 'Conflict',
        'message': 'Transaction request is already confirmed',
      }, 409);

      await expectLater(
        build(client).confirmEarlierSellRequest(17, _depositHash),
        throwsA(isA<AlreadyConfirmedException>()),
      );
    });
  });
}
