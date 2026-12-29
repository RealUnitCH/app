import 'dart:async';

import 'package:collection/collection.dart';
import 'package:realunit_wallet/models/asset.dart';
import 'package:realunit_wallet/models/blockchain.dart';
import 'package:realunit_wallet/models/dfx_transaction.dart';
import 'package:realunit_wallet/models/transaction.dart';
import 'package:realunit_wallet/packages/repository/asset_repository.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/dfx_transaction_storage.dart';
import 'package:realunit_wallet/packages/storage/key_value_cache.dart';
import 'package:realunit_wallet/packages/storage/transaction_storage.dart';

/// Serializes inserts of the same hash (any casing) in this isolate so two
/// parallel syncs cannot insert `0xAbC` and `0xabc` as two UNIQUE rows.
final Map<String, Future<void>> _insertTxLocks = {};

/// One holder per on-chain hash (any casing) in this isolate; see
/// [TransactionRepository.withPayQuoteLock].
final Map<String, Future<void>> _payQuoteLocks = {};

class TransactionRepository {
  final AppDatabase _appDatabase;
  final AssetRepository _assetRepository;

  const TransactionRepository(this._appDatabase, this._assetRepository);

  /// Runs [action] alone among the callers for the same on-chain [txHash]. The
  /// history sync reads and rewrites the rows of a hash and the payment flow
  /// stores its quote on that hash; each holds this lock for its whole
  /// read-and-write, so neither overwrites what the other just wrote.
  Future<void> withPayQuoteLock(String txHash, Future<void> Function() action) async {
    final key = txHash.toLowerCase();
    while (true) {
      final pending = _payQuoteLocks[key];
      if (pending == null) break;
      await pending;
    }
    final done = Completer<void>();
    _payQuoteLocks[key] = done.future;
    try {
      await action();
    } finally {
      done.complete();
      if (identical(_payQuoteLocks[key], done.future)) {
        unawaited(_payQuoteLocks.remove(key));
      }
    }
  }

  static String _pendingPayQuoteKey(String txHash) => 'pendingPayQuote:${txHash.toLowerCase()}';

  /// Keeps the confirmation quote of a payment whose row the history has not
  /// written yet, so the payment flow never writes a row of its own. The
  /// history sync takes it over under [withPayQuoteLock] when it writes the
  /// rows of [txHash].
  Future<void> writePendingPayQuote(String txHash, String data) =>
      _appDatabase.writeCacheEntry(_pendingPayQuoteKey(txHash), data);

  /// The pending quote of [txHash] (any casing), or null.
  Future<String?> pendingPayQuote(String txHash) async =>
      (await _appDatabase.readCacheEntry(_pendingPayQuoteKey(txHash)))?.value;

  Future<void> deletePendingPayQuote(String txHash) =>
      _appDatabase.deleteCacheEntry(_pendingPayQuoteKey(txHash));

  /// Writes only the booking text of the stored row [txId] (any casing) and
  /// leaves every other column as the history wrote it. False when no row
  /// matches.
  Future<bool> updateTransactionDataIgnoreCase(String txId, String data) async {
    final stored = await findTxIdIgnoreCase(txId);
    if (stored == null) return false;
    await _appDatabase.updateTransaction(stored, data: data);
    return true;
  }

  Future<int> getLatestHeight() async =>
      (await _appDatabase.getLatestTransactions(limit: 1)).firstOrNull?.height ?? 0;

  /// SQLite UNIQUE on `txId` is case-sensitive. A payout hash `0xabc` must
  /// not sit beside a history row `0xAbC` as a second prize/buy
  /// (Offerte Punkt 2). Write onto the stored casing when it exists.
  /// Same-isolate parallel syncs of mixed-case hashes are serialized so
  /// UNIQUE cannot accept both rows.
  Future<int> insertTransaction(Transaction transaction) async {
    final key = transaction.txId.toLowerCase();
    late final Completer<void> mine;
    while (true) {
      final pending = _insertTxLocks[key];
      if (pending == null) {
        mine = Completer<void>();
        _insertTxLocks[key] = mine.future;
        break;
      }
      await pending;
    }
    try {
      if (await findTxIdIgnoreCase(transaction.txId) != null) {
        return await updateTransaction(transaction);
      }
      return await _appDatabase.insertTransactions(
        transaction.height,
        transaction.txId,
        transaction.chainId,
        transaction.senderAddress,
        transaction.receiverAddress,
        transaction.amount.toRadixString(16),
        transaction.asset.id,
        transaction.type.index,
        transaction.category?.value ?? '',
        transaction.note ?? '',
        transaction.data ?? '',
        transaction.timestamp,
        eventId: transaction.eventId,
      );
    } finally {
      mine.complete();
      if (identical(_insertTxLocks[key], mine.future)) {
        unawaited(_insertTxLocks.remove(key));
      }
    }
  }

  /// Payout hashes and history hashes do not always share casing.
  /// Write onto the stored row so converting an on-chain transfer into a
  /// prize cannot no-op and leave frozen CHF off the history line
  /// (Offerte Punkt 2).
  Future<int> updateTransaction(Transaction transaction) async {
    final stored = await findTxIdIgnoreCase(transaction.txId) ?? transaction.txId;
    return _appDatabase.updateTransaction(
      stored,
      height: transaction.height,
      chainId: transaction.chainId,
      senderAddress: transaction.senderAddress,
      receiverAddress: transaction.receiverAddress,
      amount: transaction.amount.toRadixString(16),
      asset: transaction.asset.id,
      type: transaction.type.index,
      category: transaction.category?.value ?? '',
      eventId: transaction.eventId,
      note: transaction.note ?? '',
      data: transaction.data ?? '',
      timeStamp: transaction.timestamp,
    );
  }

  Future<void> insertDfxTransaction(DfxTransaction transaction) async {
    await insertTransaction(transaction);
    final stored = await findTxIdIgnoreCase(transaction.txId) ?? transaction.txId;
    final existing = await _appDatabase.getDfxTransactionDetails(stored);
    if (existing != null) {
      await _appDatabase.updateDfxTransactionDetails(
        txId: stored,
        dfxId: transaction.dfxId,
        rate: transaction.rate.toString(),
        inputTxId: transaction.inputTxId,
        outputTxId: transaction.outputTxId,
        inputAmount: transaction.inputAmount?.toString(),
        inputAsset: transaction.inputAsset,
        outputAmount: transaction.outputAmount?.toString(),
        outputAsset: transaction.outputAsset,
      );
      return;
    }
    await _appDatabase.insertDfxTransactionDetails(
      txId: stored,
      dfxId: transaction.dfxId,
      rate: transaction.rate.toString(),
      inputTxId: transaction.inputTxId,
      outputTxId: transaction.outputTxId,
      inputAmount: transaction.inputAmount?.toString(),
      inputAsset: transaction.inputAsset,
      outputAmount: transaction.outputAmount?.toString(),
      outputAsset: transaction.outputAsset,
    );
  }

  Future<void> updateDfxTransaction(DfxTransaction transaction) async {
    await updateTransaction(transaction);
    final stored = await findTxIdIgnoreCase(transaction.txId) ?? transaction.txId;
    await _appDatabase.updateDfxTransactionDetails(
      txId: stored,
      dfxId: transaction.dfxId,
      rate: transaction.rate.toString(),
      inputTxId: transaction.inputTxId,
      outputTxId: transaction.outputTxId,
      inputAmount: transaction.inputAmount?.toString(),
      inputAsset: transaction.inputAsset,
      outputAmount: transaction.outputAmount?.toString(),
      outputAsset: transaction.outputAsset,
    );
  }

  Future<bool> existsTransaction(String txId) =>
      _appDatabase.getTransaction(txId).then((txData) => txData != null);

  /// Stored `txId` when [txId] matches ignoring case, otherwise null.
  Future<String?> findTxIdIgnoreCase(String txId) =>
      _appDatabase.getTransactionIgnoreCase(txId).then((row) => row?.txId);

  /// Stored booking text when [txId] matches ignoring case, otherwise null.
  /// An empty column is null so a missing quote is not kept.
  Future<String?> transactionDataIgnoreCase(String txId) async {
    final data = (await _appDatabase.getTransactionIgnoreCase(txId))?.data;
    if (data == null || data.isEmpty) return null;
    return data;
  }

  /// History event the stored row [txId] (any casing) was written for, or null.
  Future<String?> eventIdIgnoreCase(String txId) async =>
      (await _appDatabase.getTransactionIgnoreCase(txId))?.eventId;

  /// True when the stored row is already a prize (Offerte Punkt 2).
  /// Account history must not rewrite it as a buy and drop frozen CHF.
  Future<bool> isReferralPayoutIgnoreCase(String txId) async {
    final row = await _appDatabase.getTransactionIgnoreCase(txId);
    return row?.type == TransactionTypes.referralPayout.index;
  }

  /// Drop leftover DFX Beleg details first so SQLite FK
  /// (`DfxTransactionDetails.txId` → `Transactions.txId`, NO ACTION)
  /// cannot block the leftover synthetic `referral-payout-{id}` delete
  /// when a hashed prize replaces it (Offerte Punkt 2). Match the stored
  /// hash ignoring case — payouts and history do not always share casing.
  Future<int> deleteTransaction(String txId) async {
    final stored = await findTxIdIgnoreCase(txId);
    if (stored == null) return 0;
    await deleteDfxTransactionDetailsIgnoreCase(stored);
    return _appDatabase.deleteTransaction(stored);
  }

  /// Drops every stored row whose `txId` starts with [prefix], any casing,
  /// and that row's DFX Beleg details.
  Future<int> deleteTransactionsWithTxIdPrefixIgnoreCase(String prefix) async {
    final rows = await _appDatabase.getTransactionsWithTxIdPrefixIgnoreCase(prefix);
    var deleted = 0;
    for (final row in rows) {
      deleted += await deleteTransaction(row.txId);
    }
    return deleted;
  }

  /// Prize rows have no DFX Beleg. Drop leftover buy/sell metadata so a
  /// converted on-chain transfer cannot keep a live rate or receipt id.
  Future<int> deleteDfxTransactionDetailsIgnoreCase(String txId) =>
      _appDatabase.deleteDfxTransactionDetailsIgnoreCase(txId);

  Future<List<Transaction>> get allTransactions async {
    final assets = await _assetRepository.allAssets;
    final dfxDetailsList = await _appDatabase.allDfxTransactionDetails;

    return _appDatabase.allTransactions.then(
      (result) => result.map((txData) {
        final blockchain = Blockchain.getFromChainId(txData.chainId);
        final txType = TransactionTypes.values[txData.type];
        final asset = txType == TransactionTypes.transfer
            ? blockchain.nativeAsset
            : assets.firstWhere(
                (e) => e.id == txData.asset,
                orElse: () => Asset(
                  chainId: blockchain.chainId,
                  address: txData.receiverAddress,
                  name: 'Unknown',
                  symbol: '???',
                  decimals: 18,
                ),
              );

        final dfxDetails = dfxDetailsList.firstWhereOrNull(
          (dfxDetail) => dfxDetail.txId == txData.txId,
        );
        if (dfxDetails != null) {
          return DfxTransaction(
            dfxId: dfxDetails.dfxId,
            rate: double.tryParse(dfxDetails.rate ?? ''),
            inputTxId: dfxDetails.inputTxId,
            outputTxId: dfxDetails.outputTxId,
            inputAmount: double.tryParse(dfxDetails.inputAmount ?? ''),
            inputAsset: dfxDetails.inputAsset,
            outputAmount: double.tryParse(dfxDetails.outputAmount ?? ''),
            outputAsset: dfxDetails.outputAsset,
            height: txData.height,
            txId: txData.txId,
            eventId: txData.eventId,
            chainId: txData.chainId,
            senderAddress: txData.senderAddress,
            receiverAddress: txData.receiverAddress,
            amount: BigInt.parse(txData.amount, radix: 16),
            asset: asset,
            type: txType,
            category: TransferCategory.fromValue(txData.category),
            note: txData.note,
            data: txData.data,
            timestamp: txData.timeStamp,
          );
        }

        return Transaction(
          height: txData.height,
          txId: txData.txId,
          eventId: txData.eventId,
          chainId: txData.chainId,
          senderAddress: txData.senderAddress,
          receiverAddress: txData.receiverAddress,
          amount: BigInt.parse(txData.amount, radix: 16),
          asset: asset,
          type: txType,
          category: TransferCategory.fromValue(txData.category),
          note: txData.note,
          data: txData.data,
          timestamp: txData.timeStamp,
        );
      }).toList(),
    );
  }

  Stream<List<Transaction>> watchTransactions() =>
      _appDatabase.watchTransactions().transform<List<Transaction>>(_transformer);

  Stream<List<Transaction>> watchTransactionsOfAssets(
    Iterable<Asset> assets,
    String wallet, [
    int? limit,
  ]) {
    if (limit != null) {
      return _appDatabase
          .watchTransfersOfAssetsLimit(assets.map((e) => e.id), wallet, limit)
          .transform<List<Transaction>>(_transformer);
    }
    return _appDatabase
        .watchTransfersOfAssets(assets.map((e) => e.id), wallet)
        .transform<List<Transaction>>(_transformer);
  }

  StreamTransformer<List<TransactionData>, List<Transaction>> get _transformer =>
      StreamTransformer<List<TransactionData>, List<Transaction>>.fromHandlers(
        handleData: (rawTransactions, sink) async {
          final transactions = <Transaction>[];

          final assets = await _assetRepository.allAssets;
          final dfxDetailsList = await _appDatabase.allDfxTransactionDetails;

          for (final transactionData in rawTransactions) {
            final txType = TransactionTypes.values[transactionData.type];
            final blockchain = Blockchain.getFromChainId(transactionData.chainId);
            final asset = txType == TransactionTypes.transfer
                ? blockchain.nativeAsset
                : assets.firstWhere(
                    (e) => e.id == transactionData.asset,
                    orElse: () => Asset(
                      chainId: blockchain.chainId,
                      address: transactionData.receiverAddress,
                      name: 'Unknown',
                      symbol: '???',
                      decimals: 18,
                    ),
                  );

            final dfxDetails = dfxDetailsList.firstWhereOrNull(
              (dfxDetail) => dfxDetail.txId == transactionData.txId,
            );
            if (dfxDetails != null) {
              transactions.add(
                DfxTransaction(
                  dfxId: dfxDetails.dfxId,
                  rate: double.tryParse(dfxDetails.rate ?? ''),
                  inputTxId: dfxDetails.inputTxId,
                  outputTxId: dfxDetails.outputTxId,
                  inputAmount: double.tryParse(dfxDetails.inputAmount ?? ''),
                  inputAsset: dfxDetails.inputAsset,
                  outputAmount: double.tryParse(dfxDetails.outputAmount ?? ''),
                  outputAsset: dfxDetails.outputAsset,
                  height: transactionData.height,
                  txId: transactionData.txId,
                  eventId: transactionData.eventId,
                  chainId: transactionData.chainId,
                  senderAddress: transactionData.senderAddress,
                  receiverAddress: transactionData.receiverAddress,
                  amount: BigInt.parse(transactionData.amount, radix: 16),
                  asset: asset,
                  type: txType,
                  category: TransferCategory.fromValue(transactionData.category),
                  note: transactionData.note,
                  data: transactionData.data,
                  timestamp: transactionData.timeStamp,
                ),
              );
            } else {
              transactions.add(
                Transaction(
                  height: transactionData.height,
                  txId: transactionData.txId,
                  eventId: transactionData.eventId,
                  chainId: transactionData.chainId,
                  senderAddress: transactionData.senderAddress,
                  receiverAddress: transactionData.receiverAddress,
                  amount: BigInt.parse(transactionData.amount, radix: 16),
                  asset: asset,
                  type: txType,
                  category: TransferCategory.fromValue(transactionData.category),
                  note: transactionData.note,
                  data: transactionData.data,
                  timestamp: transactionData.timeStamp,
                ),
              );
            }
          }

          sink.add(transactions);
        },
      );
}
