import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/models/dfx_transaction.dart';
import 'package:realunit_wallet/models/transaction.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/repository/asset_repository.dart';
import 'package:realunit_wallet/packages/repository/cache_repository.dart';
import 'package:realunit_wallet/packages/repository/transaction_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/dfx_transaction_storage.dart';
import 'package:realunit_wallet/packages/utils/default_assets.dart';
import 'package:realunit_wallet/screens/transaction_history/completed_transaction.dart';
import 'package:realunit_wallet/setup/di.dart';

class _MockAppStore extends Mock implements AppStore {}

class _MockCacheRepository extends Mock implements CacheRepository {}

class _MockTransactionRepository extends Mock implements TransactionRepository {}

class _MockWalletService extends Mock implements WalletService {}

class _FakeTransaction extends Fake implements Transaction {}

class _FakeDfxTransaction extends Fake implements DfxTransaction {}

/// Starts the payment's quote write right when the sync first reads the hash
/// row, and hands the sync the value it read before that write.
class _RacingRepository extends TransactionRepository {
  _RacingRepository(super.db, super.assets, this._hash, this._onFirstRead);

  final String _hash;
  final Future<Object?> Function() _onFirstRead;
  int _reads = 0;
  int staleReads = 0;

  @override
  Future<String?> transactionDataIgnoreCase(String txId) async {
    final read = await super.transactionDataIgnoreCase(txId);
    if (txId.toLowerCase() != _hash.toLowerCase()) return read;
    // The sync reads the hash row twice: for the whole hash, then for the
    // row it writes. The second read is the last one before the write.
    if (++_reads == 2) {
      staleReads++;
      // Without the lock the payment finishes its write here, before the sync
      // writes the row back; with it the payment waits for the sync.
      await Future.any<Object?>([
        _onFirstRead(),
        Future<Object?>.delayed(const Duration(milliseconds: 200)),
      ]);
    }
    return read;
  }
}

/// Fails the insert of every row that is stored apart from its hash row.
class _FailingApartInsertRepository extends TransactionRepository {
  _FailingApartInsertRepository(super.db, super.assets);

  @override
  Future<int> insertTransaction(Transaction transaction) {
    if (transaction.txId.contains('#')) throw StateError('insert failed');
    return super.insertTransaction(transaction);
  }
}

const _wallet = '0x000000000000000000000000000000000000beef';
const _other = '0x0000000000000000000000000000000000001234';

Map<String, dynamic> _historyEntry({
  String? id,
  required String txHash,
  String from = _other,
  String to = _wallet,
  String value = '1000000',
  String timestamp = '2026-01-01T00:00:00Z',
  String? category,
}) => {
  if (id != null) 'id': id,
  'timestamp': timestamp,
  'txHash': txHash,
  'transfer': {'from': from, 'to': to, 'value': value},
  if (category != null) 'category': category,
};

const _storedQuote = PayQuoteDto(
  merchantName: 'Café Zürich',
  billChf: 2,
  shares: 2,
  proceedsChf: 2,
  feeChf: 0.05,
  feeRealu: 0.04,
);

Map<String, dynamic> _accountHistory(List<Map<String, dynamic>> events) => {
  'address': _wallet,
  'history': events,
  'totalCount': events.length,
};

Map<String, dynamic> _settledPayout({required String txHash, int id = 9}) => {
  'id': id,
  'amount': 20,
  'chfValue': 246.5,
  'created': '2026-08-24T10:00:00Z',
  'kind': 'Invite',
  'status': 'Complete',
  'txHash': txHash,
};

Map<String, dynamic> _txJson({
  int id = 1,
  String? inputTxId,
  String? outputTxId,
  String state = 'Completed',
}) => {
  'id': id,
  'type': 'Buy',
  'state': state,
  'rate': 1.0,
  'inputAmount': 100.0,
  'inputAsset': 'CHF',
  'inputTxId': inputTxId,
  'outputAmount': 1.0,
  'outputAsset': 'REALU',
  'outputTxId': outputTxId,
};

void main() {
  setUpAll(() => registerFallbackValue(WalletUnlockHold.forTest()));

  late _MockAppStore appStore;
  late _MockWalletService walletService;
  late SessionCache sessionCache;
  late _MockTransactionRepository txRepo;

  setUpAll(() {
    registerFallbackValue(_FakeTransaction());
    registerFallbackValue(_FakeDfxTransaction());
    registerFallbackValue(() async {});
  });

  setUp(() {
    appStore = _MockAppStore();
    walletService = _MockWalletService();
    sessionCache = SessionCache(_MockCacheRepository());
    txRepo = _MockTransactionRepository();
    when(() => appStore.sessionCache).thenReturn(sessionCache);
    when(
      () => appStore.apiConfig,
    ).thenReturn(const ApiConfig(networkMode: NetworkMode.mainnet));
    when(() => appStore.primaryAddress).thenReturn(_wallet);
    when(() => txRepo.existsTransaction(any())).thenAnswer((_) async => false);
    when(() => txRepo.findTxIdIgnoreCase(any())).thenAnswer((inv) async {
      final id = inv.positionalArguments[0] as String;
      return await txRepo.existsTransaction(id) ? id : null;
    });
    when(
      () => txRepo.isReferralPayoutIgnoreCase(any()),
    ).thenAnswer((_) async => false);
    when(() => txRepo.deleteTransaction(any())).thenAnswer((_) async => 1);
    when(
      () => txRepo.deleteDfxTransactionDetailsIgnoreCase(any()),
    ).thenAnswer((_) async => 0);
    when(
      () => txRepo.deleteTransactionsWithTxIdPrefixIgnoreCase(any()),
    ).thenAnswer((_) async => 0);
    when(() => txRepo.insertTransaction(any())).thenAnswer((_) async => 1);
    when(() => txRepo.insertDfxTransaction(any())).thenAnswer((_) async {});
    when(() => txRepo.updateTransaction(any())).thenAnswer((_) async => 1);
    when(() => txRepo.updateDfxTransaction(any())).thenAnswer((_) async {});
    when(
      () => txRepo.transactionDataIgnoreCase(any()),
    ).thenAnswer((_) async => null);
    when(() => txRepo.eventIdIgnoreCase(any())).thenAnswer((_) async => null);
    when(() => txRepo.pendingPayQuote(any())).thenAnswer((_) async => null);
    when(() => txRepo.deletePendingPayQuote(any())).thenAnswer((_) async {});
    when(() => txRepo.withPayQuoteLock(any(), any())).thenAnswer(
      (inv) => (inv.positionalArguments[1] as Future<void> Function())(),
    );
    when(
      () => walletService.ensureCurrentWalletUnlocked(),
    ).thenAnswer((_) async => WalletUnlockHold.forTest());
    when(() => walletService.lockCurrentWallet(any())).thenAnswer((_) async {});
  });

  TransactionHistoryService build(http.Client client) {
    when(() => appStore.httpClient).thenReturn(RealUnitApiClient(client));
    return TransactionHistoryService(appStore, walletService, txRepo);
  }

  group('$TransactionHistoryService.apiBasedSync', () {
    test('does nothing when accountHistory returns non-200', () async {
      // Both endpoints are called via Future.wait. accountHistory non-200 →
      // null result → early return; transactions endpoint result is
      // ignored.
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response('boom', 500);
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      verifyNever(() => txRepo.insertTransaction(any()));
      verifyNever(() => txRepo.insertDfxTransaction(any()));
    });

    test('skips entries with no transfer', () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(
            jsonEncode({
              'address': _wallet,
              'history': [
                {
                  'timestamp': '2026-01-01T00:00:00Z',
                  'txHash': '0xnotransfer',
                  // transfer: null
                },
              ],
              'totalCount': 1,
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      verifyNever(() => txRepo.insertTransaction(any()));
      verifyNever(() => txRepo.insertDfxTransaction(any()));
    });

    test(
      'inserts a plain Transaction when there is no matching DFX entry',
      () async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
              200,
            );
          }
          // /v1/transaction returns [] → no matching DFX entry.
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, '0xabc');
        expect(captured.amount, BigInt.from(1000000));
        expect(captured.category, isNull);
        verifyNever(() => txRepo.insertDfxTransaction(any()));
      },
    );

    test(
      'carries the API transfer category into the stored transaction',
      () async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(
                _accountHistory([
                  _historyEntry(txHash: '0xabc', category: 'transferIn'),
                ]),
              ),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.category, TransferCategory.transferIn);
      },
    );

    test(
      'ignores an unknown category value instead of failing the sync',
      () async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(
                _accountHistory([
                  _historyEntry(txHash: '0xabc', category: 'somethingNew'),
                ]),
              ),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.category, isNull);
      },
    );

    test(
      'inserts a DFX-enriched transaction when /v1/transaction has a matching id',
      () async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
              200,
            );
          }
          return http.Response(
            jsonEncode([_txJson(id: 42, inputTxId: '0xabc')]),
            200,
          );
        });

        await build(client).apiBasedSync();

        final captured =
            verify(
                  () => txRepo.insertDfxTransaction(captureAny()),
                ).captured.single
                as DfxTransaction;
        expect(captured.txId, '0xabc');
        expect(captured.dfxId, 42);
        verifyNever(() => txRepo.insertTransaction(any()));
      },
    );

    test('updates existing transactions instead of inserting', () async {
      when(
        () => txRepo.existsTransaction('0xabc'),
      ).thenAnswer((_) async => true);
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(
            jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      verify(() => txRepo.updateTransaction(any())).called(1);
      verifyNever(() => txRepo.insertTransaction(any()));
    });

    test(
      'does not rewrite a prize as a buy when account history repeats the hash',
      () async {
        sessionCache.setAuthToken('jwt-1');
        when(
          () => txRepo.isReferralPayoutIgnoreCase('0xprize'),
        ).thenAnswer((_) async => true);
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(_accountHistory([_historyEntry(txHash: '0xprize')])),
              200,
            );
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response('[]', 200);
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        verifyNever(() => txRepo.updateTransaction(any()));
        verifyNever(() => txRepo.insertTransaction(any()));
        verifyNever(() => txRepo.updateDfxTransaction(any()));
        verifyNever(() => txRepo.insertDfxTransaction(any()));
      },
    );

    test('updates an existing DFX transaction when matched', () async {
      when(
        () => txRepo.existsTransaction('0xabc'),
      ).thenAnswer((_) async => true);
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(
            jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
            200,
          );
        }
        return http.Response(
          jsonEncode([_txJson(id: 42, inputTxId: '0xabc')]),
          200,
        );
      });

      await build(client).apiBasedSync();

      verify(() => txRepo.updateDfxTransaction(any())).called(1);
      verifyNever(() => txRepo.insertDfxTransaction(any()));
    });

    test(
      'matches outputTxId (not just inputTxId) when finding the DFX record',
      () async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(_accountHistory([_historyEntry(txHash: '0xouttx')])),
              200,
            );
          }
          return http.Response(
            jsonEncode([_txJson(id: 7, outputTxId: '0xouttx')]),
            200,
          );
        });

        await build(client).apiBasedSync();

        final captured =
            verify(
                  () => txRepo.insertDfxTransaction(captureAny()),
                ).captured.single
                as DfxTransaction;
        expect(captured.dfxId, 7);
      },
    );

    test(
      'ignores DFX rows without an id (null id) and falls back to plain insert',
      () async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
              200,
            );
          }
          return http.Response(
            jsonEncode([
              {
                // No 'id' → null id → cubit code path that falls through to plain insert.
                'type': 'Buy',
                'state': 'Completed',
                'inputTxId': '0xabc',
              },
            ]),
            200,
          );
        });

        await build(client).apiBasedSync();

        verify(() => txRepo.insertTransaction(any())).called(1);
        verifyNever(() => txRepo.insertDfxTransaction(any()));
      },
    );

    test(
      'a settled payout with no txHash gets a synthetic id-based txId',
      () async {
        sessionCache.setAuthToken('jwt-1');
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, 'referral-payout-9');
        expect(captured.type, TransactionTypes.referralPayout);
      },
    );

    test(
      'writes referral payouts with frozen CHF even when chain history is empty',
      () async {
        sessionCache.setAuthToken('jwt-1');
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                  'txHash': '0xpayout',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, '0xpayout');
        expect(captured.type, TransactionTypes.referralPayout);
        expect(captured.amount, BigInt.from(20));
        expect(captured.data, '246.50');
      },
    );

    test('truncates a fractional REALU prize and never rounds up', () async {
      sessionCache.setAuthToken('jwt-1');
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(jsonEncode(_accountHistory([])), 200);
        }
        if (request.url.path.contains('/referral/payouts')) {
          return http.Response(
            jsonEncode([
              {
                'id': 9,
                'amount': 20.9,
                'chfValue': '246,5',
                'created': '2026-08-24T10:00:00Z',
                'kind': 'Invite',
                'status': 'Complete',
                'txHash': '0xfrac',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      final captured =
          verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
      expect(captured.amount, BigInt.from(20));
      expect(captured.data, '246.50');
    });

    test('writes wrapped {payouts: [...]} rows with frozen CHF', () async {
      sessionCache.setAuthToken('jwt-1');
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(jsonEncode(_accountHistory([])), 200);
        }
        if (request.url.path.contains('/referral/payouts')) {
          return http.Response(
            jsonEncode({
              'payouts': [
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                  'txHash': '0xwrap',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      final captured =
          verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
      expect(captured.txId, '0xwrap');
      expect(captured.type, TransactionTypes.referralPayout);
      expect(captured.data, '246.50');
    });

    test(
      'skips a pending payout missing amount/created without failing sync',
      () async {
        sessionCache.setAuthToken('jwt-1');
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {'id': 8, 'kind': 'Invite', 'status': 'Pending'},
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                  'txHash': '0xgood',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();
        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, '0xgood');
      },
    );

    test(
      'propagates a referral-payout parse error after writing valid rows',
      () async {
        sessionCache.setAuthToken('jwt-1');
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                  'txHash': '0xgood',
                },
                {
                  'id': 10,
                  'amount': 20,
                  'chfValue': 1,
                  'kind': 'Invite',
                  'status': 'Complete',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await expectLater(
          build(client).apiBasedSync(),
          throwsA(isA<FormatException>()),
        );
        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, '0xgood');
        expect(captured.type, TransactionTypes.referralPayout);
      },
    );

    test('does not write pending referral payouts into history', () async {
      sessionCache.setAuthToken('jwt-1');
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(jsonEncode(_accountHistory([])), 200);
        }
        if (request.url.path.contains('/referral/payouts')) {
          return http.Response(
            jsonEncode([
              {
                'id': 9,
                'amount': 20,
                'chfValue': 246.5,
                'created': '2026-08-24T10:00:00Z',
                'kind': 'Invite',
                'status': 'Pending',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      verifyNever(() => txRepo.insertTransaction(any()));
    });

    test(
      'updates an existing payout row when the hash casing differs',
      () async {
        sessionCache.setAuthToken('jwt-1');
        when(
          () => txRepo.existsTransaction('0xPayOut'),
        ).thenAnswer((_) async => false);
        when(
          () => txRepo.existsTransaction('0xpayout'),
        ).thenAnswer((_) async => true);
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                  'txHash': '0xPayOut',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        final captured =
            verify(() => txRepo.updateTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, '0xpayout');
        expect(captured.type, TransactionTypes.referralPayout);
        verifyNever(() => txRepo.insertTransaction(any()));
      },
    );

    test(
      'converts a mixed-case on-chain transfer to a prize instead of inserting a second row',
      () async {
        sessionCache.setAuthToken('jwt-1');
        when(
          () => txRepo.findTxIdIgnoreCase('0xpayout'),
        ).thenAnswer((_) async => '0xPayOut');
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                  'txHash': '0xpayout',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        final captured =
            verify(() => txRepo.updateTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, '0xPayOut');
        expect(captured.type, TransactionTypes.referralPayout);
        expect(captured.data, '246.50');
        verify(
          () => txRepo.deleteDfxTransactionDetailsIgnoreCase('0xPayOut'),
        ).called(1);
        verifyNever(() => txRepo.insertTransaction(any()));
      },
    );

    test(
      'drops the synthetic payout row once the transfer hash lands',
      () async {
        sessionCache.setAuthToken('jwt-1');
        when(
          () => txRepo.findTxIdIgnoreCase('referral-payout-9'),
        ).thenAnswer((_) async => 'referral-payout-9');
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 9,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                  'txHash': '0xabc',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        verify(() => txRepo.deleteTransaction('referral-payout-9')).called(1);
        verifyNever(
          () => txRepo.deleteDfxTransactionDetailsIgnoreCase('referral-payout-9'),
        );
        final captured =
            verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
        expect(captured.txId, '0xabc');
        expect(captured.type, TransactionTypes.referralPayout);
      },
    );

    test('writes a duplicate id or hash in one payload only once', () async {
      sessionCache.setAuthToken('jwt-1');
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(jsonEncode(_accountHistory([])), 200);
        }
        if (request.url.path.contains('/referral/payouts')) {
          return http.Response(
            jsonEncode([
              {
                'id': 7,
                'amount': 20,
                'chfValue': 246.5,
                'created': '2026-08-24T10:00:00Z',
                'kind': 'Invite',
                'status': 'Complete',
                'txHash': '0xabc',
              },
              {
                'id': 7,
                'amount': 20,
                'chfValue': 246.5,
                'created': '2026-08-24T11:00:00Z',
                'kind': 'Invite',
                'status': 'Complete',
                'txHash': '0xdef',
              },
              {
                'id': 8,
                'amount': 20,
                'chfValue': 10,
                'created': '2026-08-24T12:00:00Z',
                'kind': 'Promo',
                'status': 'Complete',
                'txHash': '0xABC',
              },
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      final captured =
          verify(() => txRepo.insertTransaction(captureAny())).captured.single as Transaction;
      expect(captured.txId, '0xabc');
      expect(captured.data, '246.50');
    });

    test(
      'does not write a settled payout with neither id nor tx hash',
      () async {
        sessionCache.setAuthToken('jwt-1');
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(jsonEncode(_accountHistory([])), 200);
          }
          if (request.url.path.contains('/referral/payouts')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 0,
                  'amount': 20,
                  'chfValue': 246.5,
                  'created': '2026-08-24T10:00:00Z',
                  'kind': 'Invite',
                  'status': 'Complete',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });

        await build(client).apiBasedSync();

        verifyNever(() => txRepo.insertTransaction(any()));
      },
    );

    test('keeps a stored pay quote when history has no payment', () async {
      when(
        () => txRepo.existsTransaction('0xabc'),
      ).thenAnswer((_) async => true);
      when(
        () => txRepo.transactionDataIgnoreCase('0xabc'),
      ).thenAnswer((_) async => _storedQuote.encode());
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(
            jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      final captured =
          verify(() => txRepo.updateTransaction(captureAny())).captured.single as Transaction;
      expect(captured.data, _storedQuote.encode());
    });

    test('keeps a stored pay quote on the DFX update path', () async {
      when(
        () => txRepo.existsTransaction('0xabc'),
      ).thenAnswer((_) async => true);
      when(
        () => txRepo.transactionDataIgnoreCase('0xabc'),
      ).thenAnswer((_) async => _storedQuote.encode());
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(
            jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
            200,
          );
        }
        return http.Response(
          jsonEncode([_txJson(id: 42, inputTxId: '0xabc')]),
          200,
        );
      });

      await build(client).apiBasedSync();

      final captured =
          verify(
                () => txRepo.updateDfxTransaction(captureAny()),
              ).captured.single
              as DfxTransaction;
      expect(captured.data, _storedQuote.encode());
      verifyNever(() => txRepo.updateTransaction(any()));
    });

    test('drops a stored non-quote when history has no payment', () async {
      when(
        () => txRepo.existsTransaction('0xabc'),
      ).thenAnswer((_) async => true);
      when(
        () => txRepo.transactionDataIgnoreCase('0xabc'),
      ).thenAnswer((_) async => '246.50');
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(
            jsonEncode(_accountHistory([_historyEntry(txHash: '0xabc')])),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      await build(client).apiBasedSync();

      final captured =
          verify(() => txRepo.updateTransaction(captureAny())).captured.single as Transaction;
      expect(captured.data, isNull);
    });
  });

  group('apiBasedSync keeps every transfer of one hash', () {
    const dupHash = '0xbe10ca29e2c3bbe096a05b3098ab948f024d458859c75da189dfec6f6f93a6f3';
    const dupHashStored = '0xBE10CA29E2C3BBE096A05B3098AB948F024D458859C75DA189DFEC6F6F93A6F3';
    const otherHash = '0xba32db9e00000000000000000000000000000000000000000000000000003a51';
    const idSmall = 'history-26340401-311-to';
    const idLarge = 'history-26340401-315-to';

    late AppDatabase db;
    late TransactionRepository repo;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      final assets = AssetRepository(db);
      await assets.insertAsset(realUnitAsset);
      repo = TransactionRepository(db, assets);
      sessionCache.setAuthToken('jwt-1');
    });

    tearDown(() async {
      await db.close();
    });

    TransactionHistoryService serviceFor(
      List<Map<String, dynamic>> events, {
      List<Map<String, dynamic>> dfx = const <Map<String, dynamic>>[],
      List<Map<String, dynamic>> payouts = const <Map<String, dynamic>>[],
      TransactionRepository? repository,
    }) {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          return http.Response(jsonEncode(_accountHistory(events)), 200);
        }
        if (request.url.path.contains('/referral/payouts')) {
          return http.Response(jsonEncode(payouts), 200);
        }
        return http.Response(jsonEncode(dfx), 200);
      });
      when(() => appStore.httpClient).thenReturn(RealUnitApiClient(client));
      return TransactionHistoryService(appStore, walletService, repository ?? repo);
    }

    Future<void> seed({
      required String txId,
      required int amount,
      TransactionTypes type = TransactionTypes.tokenTransfer,
      String? data,
      DateTime? timestamp,
    }) {
      return repo.insertTransaction(
        Transaction(
          height: 0,
          txId: txId,
          chainId: realUnitAsset.chainId,
          senderAddress: type == TransactionTypes.referralPayout
              ? kReferralPayoutSenderAddress
              : _other,
          receiverAddress: _wallet,
          amount: BigInt.from(amount),
          asset: realUnitAsset,
          type: type,
          note: '',
          data: data,
          timestamp: timestamp ?? DateTime.utc(2026, 11, 4, 8, 58, 11),
        ),
      );
    }

    List<Transaction> rowsFor(List<Transaction> rows, String hash) =>
        rows.where((row) => row.onChainTxHash.toLowerCase() == hash.toLowerCase()).toList();

    test('two events of one hash and a third hash become three rows', () async {
      await serviceFor([
        _historyEntry(id: idLarge, txHash: dupHash, value: '1459'),
        _historyEntry(id: idSmall, txHash: dupHash, value: '1459'),
        _historyEntry(
          id: 'history-26327244-150-to',
          txHash: otherHash,
          value: '2189',
        ),
      ]).apiBasedSync();

      final rows = await repo.allTransactions;
      final dupRows = rowsFor(rows, dupHash);
      expect(dupRows, hasLength(2));
      expect(dupRows.map((row) => row.amount), everyElement(BigInt.from(1459)));
      expect(dupRows.map((row) => row.txId).toSet(), {
        dupHash,
        '$dupHash#$idLarge',
      });
      expect(
        dupRows.singleWhere((row) => row.txId == dupHash).eventId,
        idSmall,
      );
      expect(
        dupRows.singleWhere((row) => row.txId == '$dupHash#$idLarge').eventId,
        idLarge,
      );
      expect(
        rows.singleWhere((row) => row.txId == otherHash).amount,
        BigInt.from(2189),
      );
      expect(rows, hasLength(3));
    });

    test(
      'existing hash row gains the other event and a second sync stays at two',
      () async {
        await seed(txId: dupHash, amount: 1459);
        expect((await repo.allTransactions).single.eventId, isNull);
        await seed(
          txId: otherHash,
          amount: 2189,
          timestamp: DateTime.utc(2026, 11, 2),
        );
        final events = [
          _historyEntry(id: idLarge, txHash: dupHash, value: '1459'),
          _historyEntry(id: idSmall, txHash: dupHash, value: '1459'),
          _historyEntry(
            id: 'history-26327244-150-to',
            txHash: otherHash,
            value: '2189',
          ),
        ];

        await serviceFor(events).apiBasedSync();

        var rows = await repo.allTransactions;
        expect(rowsFor(rows, dupHash), hasLength(2));
        expect(rowsFor(rows, dupHash).map((row) => row.txId).toSet(), {
          dupHash,
          '$dupHash#$idLarge',
        });
        expect(rows.singleWhere((row) => row.txId == dupHash).eventId, idSmall);
        expect(rowsFor(rows, otherHash), hasLength(1));
        expect(rows, hasLength(3));

        await serviceFor(events).apiBasedSync();

        rows = await repo.allTransactions;
        expect(rowsFor(rows, dupHash), hasLength(2));
        expect(
          rowsFor(rows, dupHash).map((row) => row.amount),
          everyElement(BigInt.from(1459)),
        );
        expect(rowsFor(rows, otherHash), hasLength(1));
        expect(
          rows.singleWhere((row) => row.onChainTxHash == otherHash).txId,
          otherHash,
        );
        expect(rows, hasLength(3));
      },
    );

    test(
      'a partial history page preserves both transfer amounts across syncs',
      () async {
        final both = [
          _historyEntry(id: idSmall, txHash: dupHash, value: '100'),
          _historyEntry(id: idLarge, txHash: dupHash, value: '200'),
        ];

        Future<void> expectTransfers() async {
          final rows = rowsFor(await repo.allTransactions, dupHash);
          expect(rows, hasLength(2));
          expect(
            rows.singleWhere((row) => row.txId == dupHash).amount,
            BigInt.from(100),
          );
          expect(
            rows.singleWhere((row) => row.txId == '$dupHash#$idLarge').amount,
            BigInt.from(200),
          );
        }

        await serviceFor(both).apiBasedSync();
        await expectTransfers();
        await serviceFor([both.last]).apiBasedSync();
        await expectTransfers();
        await serviceFor(both).apiBasedSync();
        await expectTransfers();
      },
    );

    test(
      'a separately stored event is reused when its hash casing differs',
      () async {
        await seed(txId: dupHash, amount: 100);
        await seed(txId: '$dupHashStored#$idLarge', amount: 150);

        await serviceFor([
          _historyEntry(id: idLarge, txHash: dupHash, value: '200'),
        ]).apiBasedSync();

        final rows = rowsFor(await repo.allTransactions, dupHash);
        expect(rows, hasLength(2));
        expect(
          rows.singleWhere((row) => row.txId == dupHash).amount,
          BigInt.from(100),
        );
        expect(
          rows.singleWhere((row) => row.txId == '$dupHashStored#$idLarge').amount,
          BigInt.from(200),
        );
      },
    );

    test('a stored mixed-case hash is reused and not inserted again', () async {
      await seed(txId: dupHashStored, amount: 1459);

      await serviceFor([
        _historyEntry(id: idLarge, txHash: dupHash, value: '1459'),
        _historyEntry(id: idSmall, txHash: dupHash, value: '1459'),
      ]).apiBasedSync();

      final rows = await repo.allTransactions;
      expect(rows, hasLength(2));
      expect(rows.map((row) => row.txId).toSet(), {
        dupHashStored,
        '$dupHash#$idLarge',
      });
      expect(rows.where((row) => row.txId == dupHash), isEmpty);
      expect(rows.map((row) => row.amount), everyElement(BigInt.from(1459)));
    });

    test(
      'mixed-case DFX output hash gives the lowercase history event its DFX ID',
      () async {
        await serviceFor(
          [_historyEntry(id: idSmall, txHash: dupHash, value: '100')],
          dfx: [_txJson(id: 42, outputTxId: dupHashStored)],
        ).apiBasedSync();

        final row = (await repo.allTransactions).single;
        expect(row, isA<DfxTransaction>());
        expect((row as DfxTransaction).dfxId, 42);
      },
    );

    test(
      'dfx details attach only to the canonical event and the sync does not throw',
      () async {
        const canonicalAmount = 100;
        const otherAmount = 200;
        await serviceFor(
          [
            _historyEntry(
              id: idSmall,
              txHash: dupHash,
              value: '$canonicalAmount',
            ),
            _historyEntry(id: idLarge, txHash: dupHash, value: '$otherAmount'),
          ],
          dfx: [_txJson(id: 42, outputTxId: dupHash)],
        ).apiBasedSync();

        final rows = await repo.allTransactions;
        expect(rows, hasLength(2));
        final canonical = rows.singleWhere((row) => row.txId == dupHash);
        expect(canonical.amount, BigInt.from(canonicalAmount));
        expect(canonical, isA<DfxTransaction>());
        expect((canonical as DfxTransaction).dfxId, 42);
        expect(canonical.eventId, idSmall);
        final extra = rows.singleWhere(
          (row) => row.txId == '$dupHash#$idLarge',
        );
        expect(extra.amount, BigInt.from(otherAmount));
        expect(extra.eventId, idLarge);
        expect(extra, isNot(isA<DfxTransaction>()));

        final details = await db.allDfxTransactionDetails;
        expect(details, hasLength(1));
        expect(details.single.txId, dupHash);
        expect(details.single.dfxId, 42);
      },
    );

    test(
      'an event without id still occupies the hash, and a second one overwrites it',
      () async {
        await serviceFor([
          _historyEntry(txHash: dupHash, value: '1459'),
        ]).apiBasedSync();

        var rows = await repo.allTransactions;
        expect(rows, hasLength(1));
        expect(rows.single.txId, dupHash);
        expect(rows.single.amount, BigInt.from(1459));

        await serviceFor([
          _historyEntry(txHash: dupHash, value: '1'),
          _historyEntry(txHash: dupHash, value: '2'),
        ]).apiBasedSync();

        rows = await repo.allTransactions;
        expect(rows, hasLength(1));
        expect(rows.single.txId, dupHash);
        expect(rows.single.amount, BigInt.from(2));
      },
    );

    test('a prize hash is skipped for every event of that hash', () async {
      await seed(
        txId: dupHash,
        amount: 10,
        type: TransactionTypes.referralPayout,
        data: '1.00',
      );

      await serviceFor([
        _historyEntry(id: idLarge, txHash: dupHash, value: '1459'),
        _historyEntry(id: idSmall, txHash: dupHash, value: '1459'),
      ]).apiBasedSync();

      final rows = await repo.allTransactions;
      expect(rows, hasLength(1));
      expect(rows.single.txId, dupHash);
      expect(rows.single.type, TransactionTypes.referralPayout);
    });

    test(
      'another casing stays one referralPayout row with no separated txId after two syncs',
      () async {
        final events = [
          _historyEntry(id: idLarge, txHash: dupHashStored, value: '1459'),
          _historyEntry(id: idSmall, txHash: dupHashStored, value: '1459'),
        ];
        final payouts = [_settledPayout(txHash: dupHash)];
        final separatedPrefix = Transaction.separateTxId(dupHash, '');

        Future<void> expectOnePrize() async {
          final rows = await repo.allTransactions;
          expect(rows, hasLength(1));
          expect(rows.single.type, TransactionTypes.referralPayout);
          expect(rows.single.onChainTxHash.toLowerCase(), dupHash);
          expect(
            rows.where(
              (row) => row.txId.toLowerCase().startsWith(separatedPrefix),
            ),
            isEmpty,
          );
        }

        await serviceFor(events, payouts: payouts).apiBasedSync();
        await expectOnePrize();
        await serviceFor(events, payouts: payouts).apiBasedSync();
        await expectOnePrize();
      },
    );

    test(
      'two transfer rows become one referralPayout and separated DFX details are gone',
      () async {
        final events = [
          _historyEntry(id: idLarge, txHash: dupHashStored, value: '1459'),
          _historyEntry(id: idSmall, txHash: dupHashStored, value: '1459'),
        ];
        final separatedPrefix = Transaction.separateTxId(dupHash, '');

        await serviceFor(events).apiBasedSync();

        final before = rowsFor(await repo.allTransactions, dupHash);
        expect(before, hasLength(2));
        expect(
          before.map((row) => row.type),
          everyElement(TransactionTypes.tokenTransfer),
        );
        final separated = before.singleWhere(
          (row) => row.txId.toLowerCase().startsWith(separatedPrefix),
        );
        await db.insertDfxTransactionDetails(
          txId: separated.txId,
          dfxId: 77,
          rate: '1.25',
        );
        expect(await db.allDfxTransactionDetails, hasLength(1));

        await serviceFor(
          events,
          payouts: [_settledPayout(txHash: dupHash)],
        ).apiBasedSync();

        final rows = await repo.allTransactions;
        expect(rows, hasLength(1));
        expect(rows.single.type, TransactionTypes.referralPayout);
        expect(rows.single.onChainTxHash.toLowerCase(), dupHash);
        expect(
          rows.where(
            (row) => row.txId.toLowerCase().startsWith(separatedPrefix),
          ),
          isEmpty,
        );
        expect(await db.allDfxTransactionDetails, isEmpty);
      },
    );

    test(
      'a separated txId of another hash without a prize remains a token transfer',
      () async {
        const otherSmall = 'history-26327244-150-to';
        const otherLarge = 'history-26327244-151-to';
        final separatedTxId = Transaction.separateTxId(otherHash, otherLarge);

        await serviceFor(
          [
            _historyEntry(id: idLarge, txHash: dupHashStored, value: '1459'),
            _historyEntry(id: idSmall, txHash: dupHashStored, value: '1459'),
            _historyEntry(id: otherLarge, txHash: otherHash, value: '2189'),
            _historyEntry(id: otherSmall, txHash: otherHash, value: '2189'),
          ],
          payouts: [_settledPayout(txHash: dupHash)],
        ).apiBasedSync();

        final kept = (await repo.allTransactions).singleWhere(
          (row) => row.txId == separatedTxId,
        );
        expect(kept.type, TransactionTypes.tokenTransfer);
      },
    );

    test(
      'a pay quote on the hash row moves to the only payment event of that hash',
      () async {
        await seed(txId: dupHash, amount: 2, data: _storedQuote.encode());
        final events = [
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '5',
            category: 'sale',
          ),
          _historyEntry(
            id: idLarge,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ];

        await serviceFor(events).apiBasedSync();

        var rows = await repo.allTransactions;
        var sale = rows.singleWhere((row) => row.txId == dupHash);
        var payment = rows.singleWhere(
          (row) => row.txId == '$dupHash#$idLarge',
        );
        expect(sale.category, TransferCategory.sale);
        expect(PayQuoteDto.tryParse(sale.data), isNull);
        expect(payment.category, TransferCategory.payment);
        expect(payment.data, _storedQuote.encode());

        await serviceFor(events).apiBasedSync();

        rows = await repo.allTransactions;
        sale = rows.singleWhere((row) => row.txId == dupHash);
        payment = rows.singleWhere((row) => row.txId == '$dupHash#$idLarge');
        expect(PayQuoteDto.tryParse(sale.data), isNull);
        expect(payment.data, _storedQuote.encode());
        expect(rowsFor(rows, dupHash), hasLength(2));
      },
    );

    test(
      'of two payments of one hash the quote follows the one with the quoted shares',
      () async {
        await seed(txId: dupHash, amount: 2, data: _storedQuote.encode());
        final events = [
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '7',
            category: 'payment',
          ),
          _historyEntry(
            id: idLarge,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ];

        await serviceFor(events).apiBasedSync();
        await serviceFor(events).apiBasedSync();

        final rows = await repo.allTransactions;
        final other = rows.singleWhere((row) => row.txId == dupHash);
        final quoted = rows.singleWhere(
          (row) => row.txId == '$dupHash#$idLarge',
        );
        expect(other.amount, BigInt.from(7));
        expect(PayQuoteDto.tryParse(other.data), isNull);
        expect(quoted.amount, BigInt.from(2));
        expect(quoted.data, _storedQuote.encode());
      },
    );

    test(
      'the hash row keeps but does not show the quote while its payment is not unique',
      () async {
        await seed(txId: dupHash, amount: 2, data: _storedQuote.encode());
        final events = [
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '7',
            category: 'payment',
          ),
          _historyEntry(
            id: idLarge,
            txHash: dupHash,
            value: '8',
            category: 'payment',
          ),
        ];

        await serviceFor(events).apiBasedSync();

        final rows = await repo.allTransactions;
        final hashRow = rows.singleWhere((row) => row.txId == dupHash);
        final apartRow = rows.singleWhere(
          (row) => row.txId == '$dupHash#$idLarge',
        );
        // Stored for a later sync that can name the owner, but a 7 REALU payment
        // never shows the breakdown of a 2-share quote.
        expect(hashRow.amount, BigInt.from(7));
        expect(hashRow.data, _storedQuote.encode());
        expect(displayedPayQuote(hashRow), isNull);
        expect(PayQuoteDto.tryParse(apartRow.data), isNull);
        expect(displayedPayQuote(apartRow), isNull);
      },
    );

    test(
      'a partial page never copies the quote onto the second payment of that hash',
      () async {
        await seed(txId: dupHash, amount: 2, data: _storedQuote.encode());
        final both = [
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
          _historyEntry(
            id: idLarge,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ];

        Future<void> expectQuoteOnHashRowOnly() async {
          final rows = await repo.allTransactions;
          expect(rowsFor(rows, dupHash), hasLength(2));
          final hashRow = rows.singleWhere((row) => row.txId == dupHash);
          final apartRow = rows.singleWhere(
            (row) => row.txId == '$dupHash#$idLarge',
          );
          expect(hashRow.eventId, idSmall);
          expect(hashRow.data, _storedQuote.encode());
          expect(PayQuoteDto.tryParse(apartRow.data), isNull);
        }

        await serviceFor(both).apiBasedSync();
        await expectQuoteOnHashRowOnly();
        await serviceFor([both.last]).apiBasedSync();
        await expectQuoteOnHashRowOnly();
        await serviceFor(both).apiBasedSync();
        await expectQuoteOnHashRowOnly();
      },
    );

    test(
      'a sync that stops while the quote moves to its payment does not lose it',
      () async {
        await seed(txId: dupHash, amount: 2, data: _storedQuote.encode());
        final events = [
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '5',
            category: 'sale',
          ),
          _historyEntry(
            id: idLarge,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ];

        await expectLater(
          serviceFor(
            events,
            repository: _FailingApartInsertRepository(db, AssetRepository(db)),
          ).apiBasedSync(),
          throwsStateError,
        );
        expect((await repo.allTransactions).single.data, _storedQuote.encode());

        await serviceFor(events).apiBasedSync();

        final rows = await repo.allTransactions;
        final sale = rows.singleWhere((row) => row.txId == dupHash);
        final payment = rows.singleWhere(
          (row) => row.txId == '$dupHash#$idLarge',
        );
        expect(PayQuoteDto.tryParse(sale.data), isNull);
        expect(payment.data, _storedQuote.encode());
      },
    );

    Transaction paidRow({required String txId, String? eventId}) => Transaction(
      height: 0,
      txId: txId,
      eventId: eventId,
      chainId: realUnitAsset.chainId,
      senderAddress: _wallet,
      receiverAddress: _other,
      amount: BigInt.from(2),
      asset: realUnitAsset,
      type: TransactionTypes.tokenTransfer,
      category: TransferCategory.payment,
      note: '',
      data: null,
      timestamp: DateTime.utc(2026, 11, 4, 8, 58, 11),
    );

    void registerRepository() {
      getIt.registerSingleton<TransactionRepository>(repo);
      addTearDown(() => getIt.unregister<TransactionRepository>());
    }

    test(
      'a payment the history does not list yet adds no row; the next sync takes its quote',
      () async {
        registerRepository();

        await attachPayQuote(paidRow(txId: dupHashStored), _storedQuote);

        // Like develop: the payment appears in the history and on the dashboard
        // only once the history API lists it.
        expect(await repo.allTransactions, isEmpty);
        expect(await repo.pendingPayQuote(dupHash), _storedQuote.encode());

        await serviceFor([
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ]).apiBasedSync();

        final row = (await repo.allTransactions).single;
        expect(row.eventId, idSmall);
        expect(row.data, _storedQuote.encode());
        expect(displayedPayQuote(row)?.shares, 2);
        expect(await repo.pendingPayQuote(dupHash), isNull);
      },
    );

    test(
      'a pending quote waits while the history lists its hash without a transfer',
      () async {
        await repo.writePendingPayQuote(dupHash, _storedQuote.encode());

        await serviceFor([
          {
            ..._historyEntry(
              id: idSmall,
              txHash: dupHash,
              value: '2',
              category: 'payment',
            ),
            'transfer': null,
          },
        ]).apiBasedSync();

        expect(await repo.allTransactions, isEmpty);
        expect(await repo.pendingPayQuote(dupHash), _storedQuote.encode());
      },
    );

    test(
      'a pending quote of a shared hash follows the payment with the quoted shares',
      () async {
        await repo.writePendingPayQuote(dupHash, _storedQuote.encode());

        await serviceFor([
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '7',
            category: 'payment',
          ),
          _historyEntry(
            id: idLarge,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ]).apiBasedSync();

        final rows = await repo.allTransactions;
        expect(
          PayQuoteDto.tryParse(
            rows.singleWhere((row) => row.txId == dupHash).data,
          ),
          isNull,
        );
        expect(
          rows.singleWhere((row) => row.txId == '$dupHash#$idLarge').data,
          _storedQuote.encode(),
        );
        expect(await repo.pendingPayQuote(dupHash), isNull);
      },
    );

    test(
      'a pending quote whose payment is not unique stays on the hash row',
      () async {
        await repo.writePendingPayQuote(dupHash, _storedQuote.encode());

        await serviceFor([
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '7',
            category: 'payment',
          ),
          _historyEntry(
            id: idLarge,
            txHash: dupHash,
            value: '8',
            category: 'payment',
          ),
        ]).apiBasedSync();

        final rows = await repo.allTransactions;
        final hashRow = rows.singleWhere((row) => row.txId == dupHash);
        expect(hashRow.data, _storedQuote.encode());
        expect(displayedPayQuote(hashRow), isNull);
        expect(await repo.pendingPayQuote(dupHash), isNull);
      },
    );

    test(
      'an unreadable pending entry is dropped and never stored on a row',
      () async {
        await repo.writePendingPayQuote(dupHash, 'not a quote');

        await serviceFor([
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ]).apiBasedSync();

        expect((await repo.allTransactions).single.data, isNot('not a quote'));
        expect(await repo.pendingPayQuote(dupHash), isNull);
      },
    );

    test(
      'the payment flow stores the quote on an existing synced row',
      () async {
        registerRepository();
        final events = [
          _historyEntry(
            id: idSmall,
            txHash: dupHash,
            value: '2',
            category: 'payment',
          ),
        ];
        await serviceFor(events).apiBasedSync();
        final synced = (await repo.allTransactions).single;
        expect(synced.data, isNot(_storedQuote.encode()));

        await attachPayQuote(synced, _storedQuote);

        var row = (await repo.allTransactions).single;
        expect(row.txId, dupHash);
        expect(row.eventId, idSmall);
        expect(row.data, _storedQuote.encode());

        await serviceFor(events).apiBasedSync();

        row = (await repo.allTransactions).single;
        expect(row.data, _storedQuote.encode());
        expect(displayedPayQuote(row)?.shares, 2);
      },
    );

    test(
      'a quote stored by the payment while a sync runs is not overwritten',
      () async {
        await seed(txId: dupHash, amount: 2);
        late Future<Transaction> attach;
        final racing = _RacingRepository(db, AssetRepository(db), dupHash, () {
          return attach = attachPayQuote(
            Transaction(
              height: 0,
              txId: dupHash,
              chainId: realUnitAsset.chainId,
              senderAddress: _wallet,
              receiverAddress: _other,
              amount: BigInt.from(2),
              asset: realUnitAsset,
              type: TransactionTypes.tokenTransfer,
              category: TransferCategory.payment,
              note: '',
              data: null,
              timestamp: DateTime.utc(2026, 11, 4, 8, 58, 11),
            ),
            _storedQuote,
            repository: repo,
          );
        });
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/history')) {
            return http.Response(
              jsonEncode(
                _accountHistory([
                  _historyEntry(
                    id: idSmall,
                    txHash: dupHash,
                    value: '2',
                    category: 'payment',
                  ),
                ]),
              ),
              200,
            );
          }
          return http.Response('[]', 200);
        });
        when(() => appStore.httpClient).thenReturn(RealUnitApiClient(client));

        await TransactionHistoryService(
          appStore,
          walletService,
          racing,
        ).apiBasedSync();
        await attach;

        final row = (await repo.allTransactions).single;
        expect(racing.staleReads, 1);
        expect(row.data, _storedQuote.encode());
        expect(displayedPayQuote(row), isNotNull);
      },
    );

    test(
      'a quote on a hash whose event has no category yet is kept, not shown elsewhere',
      () async {
        await seed(txId: dupHash, amount: 2, data: _storedQuote.encode());

        await serviceFor([
          _historyEntry(id: idSmall, txHash: dupHash, value: '2'),
        ]).apiBasedSync();

        final row = (await repo.allTransactions).single;
        expect(row.category, isNull);
        expect(row.data, _storedQuote.encode());
      },
    );
  });
}
