import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:http/http.dart' as http;
import 'package:web3dart/credentials.dart';
import 'package:realunit_wallet/models/dfx_transaction.dart';
import 'package:realunit_wallet/models/transaction.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/io/format_frozen_chf.dart';
import 'package:realunit_wallet/packages/repository/transaction_repository.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_auth_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/account_history_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_payout_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/referral_json_list.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';

class TransactionHistoryService extends DFXAuthService {
  static String _accountHistoryPath(String address) => '/v1/realunit/account/$address/history';
  static const String _transactionsPath = 'v1/transaction';

  final TransactionRepository _transactionRepository;

  TransactionHistoryService(
    super.appStore,
    super.walletService,
    this._transactionRepository,
  );

  Future<void> apiBasedSync() async {
    final results = await Future.wait([
      _fetchAccountHistory(),
      _fetchTransactions(),
    ]);

    final accountHistory = results.elementAt(0) as AccountHistoryDto?;
    final transactions = results.elementAt(1) as List<TransactionDto>;

    if (accountHistory != null) {
      final byHash = <String, List<HistoryEventDto>>{};
      for (final entry in accountHistory.history) {
        (byHash[entry.txHash.toLowerCase()] ??= <HistoryEventDto>[]).add(entry);
      }

      for (final group in byHash.values) {
        // The payment flow stores its quote under the same lock, so a sync
        // running in parallel cannot read the hash row before the quote is
        // written and then write the row back without it.
        await _transactionRepository.withPayQuoteLock(
          group.first.txHash,
          () => _syncHashGroup(group, transactions),
        );
      }
    }

    await _syncReferralPayouts();
  }

  /// Writes every transfer of one on-chain hash.
  Future<void> _syncHashGroup(
    List<HistoryEventDto> group,
    List<TransactionDto> transactions,
  ) async {
    HistoryEventDto? canonical;
    for (final entry in group) {
      final id = entry.id;
      if (entry.transfer == null || id == null) continue;
      final existing = await _transactionRepository.findTxIdIgnoreCase(
        Transaction.separateTxId(entry.txHash, id),
      );
      if (existing != null) continue;
      final currentId = canonical?.id;
      if (currentId == null || id.compareTo(currentId) < 0) {
        canonical = entry;
      }
    }

    // The app stores the confirmation quote on the row of the on-chain
    // hash when the payment completes, or keeps it pending while the history
    // has not written that row yet. Read it before any row of this hash is
    // rewritten, so it can follow the payment event it belongs to.
    final hash = group.first.txHash;
    final pending = await _transactionRepository.pendingPayQuote(hash);
    final pendingQuote = PayQuoteDto.tryParse(pending) == null ? null : pending;
    final hashQuote = await _payQuoteData(hash) ?? pendingQuote;
    final quoteOwner = hashQuote == null || await _hashRowEventMissing(hash, group)
        ? null
        : _payQuoteOwner(group, hashQuote);
    var placedPending = false;

    // When the quote moves from the hash row to a row of its own payment, that
    // payment is written first: a sync that stops in between leaves the quote
    // on both rows instead of on none.
    final quoteTarget = quoteOwner?.id != null && !identical(quoteOwner, canonical)
        ? quoteOwner
        : null;
    final ordered = [?quoteTarget, ...group.where((entry) => !identical(entry, quoteTarget))];

    for (final entry in ordered) {
      final transfer = entry.transfer;
      if (transfer == null) continue;

      if (await _transactionRepository.isReferralPayoutIgnoreCase(entry.txHash)) {
        continue;
      }

      final storeApart = entry.id != null && !identical(entry, canonical);
      var txId = storeApart ? Transaction.separateTxId(entry.txHash, entry.id!) : entry.txHash;
      final storedTxId = await _transactionRepository.findTxIdIgnoreCase(txId);
      final exists = storedTxId != null;
      if (storedTxId != null) txId = storedTxId;
      final matchingTransaction = storeApart
          ? null
          : transactions.firstWhereOrNull(
              (t) =>
                  t.inputTxId?.toLowerCase() == entry.txHash.toLowerCase() ||
                  t.outputTxId?.toLowerCase() == entry.txHash.toLowerCase(),
            );
      final bookingData = await _bookingData(
        entry: entry,
        exists: exists,
        txId: txId,
        storeApart: storeApart,
        hashQuote: hashQuote,
        quoteOwner: quoteOwner,
      );
      if (pendingQuote != null && bookingData == pendingQuote) placedPending = true;

      if (matchingTransaction != null && matchingTransaction.id != null) {
        final dfxTransaction = DfxTransaction(
          dfxId: matchingTransaction.id!,
          rate: matchingTransaction.rate,
          inputTxId: matchingTransaction.inputTxId,
          outputTxId: matchingTransaction.outputTxId,
          inputAmount: matchingTransaction.inputAmount,
          inputAsset: matchingTransaction.inputAsset,
          outputAmount: matchingTransaction.outputAmount,
          outputAsset: matchingTransaction.outputAsset,
          height: 0, // TODO
          txId: txId,
          eventId: entry.id,
          chainId: appStore.apiConfig.asset.chainId,
          senderAddress: transfer.from,
          receiverAddress: transfer.to,
          amount: BigInt.parse(transfer.value),
          asset: appStore.apiConfig.asset,
          type: TransactionTypes.tokenTransfer,
          category: TransferCategory.fromValue(entry.category),
          note: '',
          data: bookingData,
          timestamp: entry.timestamp,
        );

        if (exists) {
          await _transactionRepository.updateDfxTransaction(dfxTransaction);
        } else {
          await _transactionRepository.insertDfxTransaction(dfxTransaction);
        }
      } else {
        final transaction = Transaction(
          height: 0, // TODO
          txId: txId,
          eventId: entry.id,
          chainId: appStore.apiConfig.asset.chainId,
          senderAddress: transfer.from,
          receiverAddress: transfer.to,
          amount: BigInt.parse(transfer.value),
          asset: appStore.apiConfig.asset,
          type: TransactionTypes.tokenTransfer,
          category: TransferCategory.fromValue(entry.category),
          note: '',
          data: bookingData,
          timestamp: entry.timestamp,
        );

        if (exists) {
          await _transactionRepository.updateTransaction(transaction);
        } else {
          await _transactionRepository.insertTransaction(transaction);
        }
      }
    }

    // A row of this hash now carries the pending quote (the payment it
    // belongs to, or the hash row while that owner is not unique), so the
    // pending entry is done. An unreadable entry is dropped as well.
    if (pending != null && (pendingQuote == null || placedPending)) {
      await _transactionRepository.deletePendingPayQuote(hash);
    }
  }

  /// The stored confirmation quote of the row [txId], or null. A referral
  /// decimal and any other non-quote stay out of this field.
  Future<String?> _payQuoteData(String txId) async {
    final stored = await _transactionRepository.transactionDataIgnoreCase(txId);
    if (PayQuoteDto.tryParse(stored) == null) return null;
    return stored;
  }

  /// True when the hash row was written for an event that this history page
  /// does not list. The quote may belong to that event, so it stays where it is
  /// until a page lists the event again.
  Future<bool> _hashRowEventMissing(String hash, List<HistoryEventDto> group) async {
    final eventId = await _transactionRepository.eventIdIgnoreCase(hash);
    return eventId != null && group.every((entry) => entry.id != eventId);
  }

  static bool _isPayment(HistoryEventDto entry) =>
      entry.transfer != null &&
      TransferCategory.fromValue(entry.category) == TransferCategory.payment;

  /// The payment event of a shared hash that the quote stored on the hash row
  /// belongs to: the only payment event, or the only one whose amount equals
  /// the quoted shares. Null when that is not unique.
  HistoryEventDto? _payQuoteOwner(List<HistoryEventDto> group, String hashQuote) {
    final payments = group.where(_isPayment).toList();
    if (payments.length == 1) return payments.single;
    final quote = PayQuoteDto.tryParse(hashQuote);
    if (quote == null) return null;
    final decimals = appStore.apiConfig.asset.decimals;
    final matching = payments.where((entry) {
      final amount = BigInt.tryParse(entry.transfer!.value);
      return amount != null && quote.matchesAmount(amount, decimals);
    }).toList();
    return matching.length == 1 ? matching.single : null;
  }

  /// The history API does not send the confirmation quote, so the sync keeps
  /// the one this app stored. Only a payment row carries it, and on a shared
  /// hash only the payment event it belongs to: the quote never lands on a
  /// second payment of the same hash. While the owner is not known, the hash
  /// row keeps the quote; a row that is no payment never shows it.
  Future<String?> _bookingData({
    required HistoryEventDto entry,
    required bool exists,
    required String txId,
    required bool storeApart,
    required String? hashQuote,
    required HistoryEventDto? quoteOwner,
  }) async {
    if (!_isPayment(entry)) return !storeApart && quoteOwner == null ? hashQuote : null;
    final own = exists ? await _payQuoteData(txId) : null;
    if (identical(entry, quoteOwner)) return storeApart ? (own ?? hashQuote) : hashQuote;
    // The hash row hands its quote to the payment event that owns it.
    if (!storeApart && quoteOwner != null) return null;
    // While the owner is not unique the hash row keeps the quote; a pending
    // quote lands there the first time the history writes that row.
    if (!storeApart && quoteOwner == null) return own ?? hashQuote;
    return own;
  }

  Future<void> _syncReferralPayouts() async {
    final http.Response response;
    try {
      final uri = buildUri(host, '/v1/realunit/referral/payouts');
      response = await authenticatedGet(
        uri,
        headers: {'Content-Type': 'application/json'},
      ).timeout(RealUnitReferralService.lookupTimeout);
    } catch (_) {
      return;
    }
    if (response.statusCode != 200) return;

    final decoded = jsonDecode(response.body);
    final rows = referralJsonList(decoded);
    if (rows.isEmpty) return;

    final asset = appStore.apiConfig.asset;
    final walletAddress = appStore.primaryAddress;
    final seenIds = <int>{};
    final seenHashes = <String>{};
    Object? parseError;
    StackTrace? parseStack;
    for (final raw in rows) {
      final status = referralJsonString(raw['status']) ?? '';
      if (!referralPayoutStatusIsSettled(status)) continue;
      final ReferralPayoutDto payout;
      try {
        payout = ReferralPayoutDto.fromJson(raw);
      } catch (e, st) {
        parseError ??= e;
        parseStack ??= st;
        continue;
      }
      final hash = payout.txHash;
      final hashKey = hash != null && hash.isNotEmpty ? hash.toLowerCase() : null;
      if (payout.id == 0 && hashKey == null) continue;
      if (payout.id != 0 && !seenIds.add(payout.id)) continue;
      if (hashKey != null && !seenHashes.add(hashKey)) continue;
      var txId = hashKey ?? 'referral-payout-${payout.id}';
      final storedTxId = await _transactionRepository.findTxIdIgnoreCase(txId);
      var exists = storedTxId != null;
      if (storedTxId != null) txId = storedTxId;
      final synthetic = payout.id != 0 ? 'referral-payout-${payout.id}' : null;
      if (hashKey != null && synthetic != null && txId != synthetic) {
        final leftover = await _transactionRepository.findTxIdIgnoreCase(synthetic);
        if (leftover != null) {
          await _transactionRepository.deleteTransaction(leftover);
        }
      }
      await _transactionRepository.deleteDfxTransactionDetailsIgnoreCase(txId);
      final transaction = Transaction(
        height: 0,
        txId: txId,
        chainId: asset.chainId,
        senderAddress: kReferralPayoutSenderAddress,
        receiverAddress: walletAddress,
        amount: BigInt.from(payout.amount.truncate()),
        asset: asset,
        type: TransactionTypes.referralPayout,
        note: '',
        data: encodeFrozenFiatData(
          chfValue: payout.chfValue,
          eurValue: payout.eurValue,
        ),
        timestamp: payout.created,
      );
      if (exists) {
        await _transactionRepository.updateTransaction(transaction);
      } else {
        await _transactionRepository.insertTransaction(transaction);
      }
      if (hashKey != null) {
        await _transactionRepository.deleteTransactionsWithTxIdPrefixIgnoreCase(
          Transaction.separateTxId(hashKey, ''),
        );
      }
    }
    if (parseError != null) {
      Error.throwWithStackTrace(parseError, parseStack ?? StackTrace.current);
    }
  }

  Future<AccountHistoryDto?> _fetchAccountHistory() async {
    final address = appStore.primaryAddress;
    final uri = buildUri(host, _accountHistoryPath(address));

    final response = await appStore.httpClient.get(uri);
    if (response.statusCode != 200) return null;

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return AccountHistoryDto.fromJson(body);
  }

  Future<List<TransactionDto>> _fetchTransactions() async {
    final address = appStore.primaryAddress;
    final uri = buildUri(host, _transactionsPath, {'userAddress': address});

    final response = await appStore.httpClient.get(uri);
    if (response.statusCode != 200) return [];

    final List<dynamic> json = jsonDecode(response.body);
    return json.map((e) => TransactionDto.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<TransactionDto>> fetchPendingTransactions() async {
    final uri = buildUri(host, '$_transactionsPath/detail');
    final response = await authenticatedGet(uri);

    if (response.statusCode != 200) return [];

    final List<dynamic> json = jsonDecode(response.body);
    final transactions = json
        .map((e) => TransactionDto.fromJson(e as Map<String, dynamic>))
        .toList();

    final walletAddress = appStore.primaryAddress;
    return transactions.where((t) => t.isPending && t.belongsToWallet(walletAddress)).toList();
  }
}

extension ToEpiAddress on String {
  String get asHexEip55 => EthereumAddress.fromHex(this).hexEip55;

  String get asShortTxId {
    return '${substring(0, 10)}...${substring(length - 10)}';
  }
}
