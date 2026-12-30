import 'dart:async';
import 'dart:typed_data';

import 'package:convert/convert.dart' as convert;
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox_credentials.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_blockchain_api_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/bitbox_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/payment/sell_exceptions.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/broadcast_transaction_request_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/sell_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_sell_payment_info_service.dart';
import 'package:realunit_wallet/packages/service/dfx/sell_unsigned_tx_check.dart';

part 'sell_bitbox_state.dart';

class SellBitboxCubit extends Cubit<SellBitboxState> {
  final SellPaymentInfo _paymentInfo;
  final DfxFaucetService _faucetService;
  final DfxBlockchainApiService _blockchainService;
  final RealUnitSellPaymentInfoService _sellService;
  final AppStore _appStore;

  Timer? _ethPollingTimer;
  bool _started = false;
  // Earlier transaction requests this flow confirmed after a 409. A second 409
  // that names one of them is not confirmed again: the seller retries later.
  final Set<int> _confirmedEarlierRequests = {};

  SellBitboxCubit({
    required SellPaymentInfo paymentInfo,
    required DfxFaucetService faucetService,
    required DfxBlockchainApiService blockchainService,
    required RealUnitSellPaymentInfoService sellService,
    required AppStore appStore,
  }) : _paymentInfo = paymentInfo,
       _faucetService = faucetService,
       _blockchainService = blockchainService,
       _sellService = sellService,
       _appStore = appStore,
       super(SellBitboxCheckingEth());

  /// Begins the ETH-balance check. Safe to call more than once; only the
  /// first call schedules work.
  void start() {
    if (_started) {
      return;
    }
    _started = true;
    scheduleMicrotask(_checkEthBalance);
  }

  Future<void> _checkEthBalance() async {
    try {
      emit(SellBitboxCheckingEth());
      final credentials = _appStore.wallet.currentAccount.primaryAddress;
      if (credentials is BitboxCredentials && !credentials.isConnected) {
        emit(SellBitboxBitboxRequired());
        return;
      }

      if (_paymentInfo.ethBalance >= _paymentInfo.requiredGasEth) {
        emit(SellBitboxEthReady());
      } else {
        await _requestFaucet();
      }
    } catch (e) {
      emit(SellBitboxError(ApiException.userFacingMessage(e)));
    }
  }

  Future<void> retryAfterConnection() => _checkEthBalance();

  Future<void> _requestFaucet() async {
    try {
      emit(SellBitboxRequestingFaucet());
      await _faucetService.requestFaucet();
      emit(SellBitboxWaitingForEth());
      _startEthPolling();
    } catch (e) {
      emit(SellBitboxError(ApiException.userFacingMessage(e)));
    }
  }

  void _startEthPolling() {
    // Cancel any prior timer first — retryAfterConnection can re-enter the
    // faucet/polling branch while a previous timer is still alive.
    _ethPollingTimer?.cancel();
    _ethPollingTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      try {
        final balance = await _blockchainService.getEthBalance(_appStore.primaryAddress);
        if (balance >= _paymentInfo.requiredGasEth) {
          _ethPollingTimer?.cancel();
          emit(SellBitboxEthReady());
        }
      } catch (_) {
        // keep polling on transient errors
      }
    });
  }

  Future<void> proceedToSwap() async {
    try {
      emit(SellBitboxPreparingSwap());
      final transactions = await _sellService.createUnsignedTransactions(_paymentInfo.id);
      final apiConfig = _appStore.apiConfig;
      checkSellUnsignedTransactions(
        swap: transactions.swap,
        deposit: transactions.deposit,
        quote: _paymentInfo,
        tokenAddress: apiConfig.asset.address,
        tokenDecimals: apiConfig.asset.decimals,
        chainId: apiConfig.asset.chainId,
        testnet: apiConfig.networkMode.isTestnet,
      );
      emit(SellBitboxAwaitingSwapConfirm(transactions.swap, transactions.deposit));
    } on SellDepositPendingException catch (e) {
      // Nothing of this request was signed or sent: confirm the earlier
      // request and ask for the unsigned transactions again.
      if (await _confirmEarlierRequest(e)) return proceedToSwap();
      emit(SellBitboxTryLater());
    } on SellUnsignedTxMismatchException catch (e) {
      emit(SellBitboxTransactionMismatch(e.reason));
    } catch (e) {
      emit(SellBitboxError(ApiException.userFacingMessage(e)));
    }
  }

  Future<void> confirmSwap() async {
    final swapState = state;
    if (swapState is! SellBitboxAwaitingSwapConfirm) return;

    final credentials = _appStore.wallet.currentAccount.primaryAddress;
    if (credentials is! BitboxCredentials) {
      emit(SellBitboxError('BitBox wallet not connected'));
      return;
    }

    try {
      emit(SellBitboxSwapping());
      final signedSwap = await _signTransaction(swapState.rawSwapTransaction, credentials);
      emit(SellBitboxAwaitingDepositConfirm(signedSwap, swapState.rawDepositTransaction));
    } on BitboxNotConnectedException {
      emit(SellBitboxBitboxRequired());
    } catch (e) {
      emit(SellBitboxError(ApiException.userFacingMessage(e)));
    }
  }

  Future<void> confirmDeposit() async {
    final depositState = state;
    if (depositState is! SellBitboxAwaitingDepositConfirm) return;

    final credentials = _appStore.wallet.currentAccount.primaryAddress;
    if (credentials is! BitboxCredentials) {
      emit(SellBitboxError('BitBox wallet not connected'));
      return;
    }

    try {
      emit(SellBitboxDepositing());
      final signedDeposit = await _signTransaction(depositState.rawDepositTransaction, credentials);
      await _sellService.broadcastTransaction(
        _paymentInfo.id,
        depositState.signedSwapTransaction,
      );
      await _broadcastDepositAndConfirm(depositState.signedSwapTransaction, signedDeposit);
    } on SellDepositPendingException catch (e) {
      // The swap broadcast was refused, so nothing of this request was sent:
      // start again from fresh unsigned transactions.
      if (await _confirmEarlierRequest(e)) return proceedToSwap();
      emit(SellBitboxTryLater());
    } on BitboxNotConnectedException {
      emit(SellBitboxBitboxRequired());
    } catch (e) {
      emit(SellBitboxError(ApiException.userFacingMessage(e)));
    }
  }

  Future<void> retryDeposit() async {
    final retryState = state;
    if (retryState is! SellBitboxDepositRetry) return;

    emit(SellBitboxRetryingDeposit());
    await _broadcastDepositAndConfirm(
      retryState.signedSwapTransaction,
      retryState.signedDepositTransaction,
      knownTxHash: retryState.broadcastTxHash,
    );
  }

  Future<void> _broadcastDepositAndConfirm(
    BroadcastTransactionRequestDto signedSwap,
    BroadcastTransactionRequestDto signedDeposit, {
    String? knownTxHash,
  }) async {
    final String txHash;
    if (knownTxHash != null) {
      txHash = knownTxHash;
    } else {
      try {
        txHash = await _sellService.broadcastTransaction(_paymentInfo.id, signedDeposit);
      } on SellDepositPendingException catch (e) {
        // This request's swap is already out, so the sell starts again at its
        // deposit with the same signed bytes: a fresh pair would sell the
        // shares a second time.
        if (await _confirmEarlierRequest(e)) {
          return _broadcastDepositAndConfirm(signedSwap, signedDeposit);
        }
        emit(
          SellBitboxTryLater(
            signedSwapTransaction: signedSwap,
            signedDepositTransaction: signedDeposit,
          ),
        );
        return;
      } catch (e) {
        // The tx may or may not be on-chain; retry re-sends the same signed bytes — never re-sign.
        emit(SellBitboxDepositRetry(signedSwap, signedDeposit, ApiException.userFacingMessage(e)));
        return;
      }
    }
    try {
      await _sellService.confirmPaymentWithTxHash(_paymentInfo, txHash);
      emit(SellBitboxSuccess());
    } on AlreadyConfirmedException {
      emit(SellBitboxSuccess());
    } catch (e) {
      emit(
        SellBitboxDepositRetry(
          signedSwap,
          signedDeposit,
          ApiException.userFacingMessage(e),
          broadcastTxHash: txHash,
        ),
      );
    }
  }

  /// The seller's retry from [SellBitboxTryLater]: the deposit again with the
  /// same signed bytes when this request's swap is already out, otherwise the
  /// unsigned transactions again.
  Future<void> retryLater() async {
    final tryLaterState = state;
    if (tryLaterState is! SellBitboxTryLater) return;

    final signedSwap = tryLaterState.signedSwapTransaction;
    final signedDeposit = tryLaterState.signedDepositTransaction;
    if (signedSwap != null && signedDeposit != null) {
      emit(SellBitboxRetryingDeposit());
      await _broadcastDepositAndConfirm(signedSwap, signedDeposit);
    } else {
      await proceedToSwap();
    }
  }

  /// Confirms the earlier request of a 409 with the deposit hash the API
  /// named. False when the 409 has no hash, names this flow's own request,
  /// names a request this flow already confirmed, or the confirm fails: the
  /// seller retries later.
  Future<bool> _confirmEarlierRequest(SellDepositPendingException e) async {
    final requestId = e.transactionRequestId;
    final txHash = e.txHash;
    if (requestId == null || txHash == null) return false;
    // The API never names this flow's own request as the earlier one; a body
    // that does is malformed, and confirming it would confirm this request
    // with a foreign hash, whatever the state of its own broadcast.
    if (requestId == _paymentInfo.id) return false;
    if (_confirmedEarlierRequests.contains(requestId)) return false;

    try {
      await _sellService.confirmEarlierSellRequest(requestId, txHash);
    } on AlreadyConfirmedException {
      // An earlier confirm of that request landed; it is confirmed.
    } catch (_) {
      return false;
    }
    _confirmedEarlierRequests.add(requestId);
    return true;
  }

  Future<BroadcastTransactionRequestDto> _signTransaction(
    String rawTransaction,
    BitboxCredentials credentials,
  ) async {
    final payload = Uint8List.fromList(
      convert.hex.decode(
        rawTransaction.startsWith('0x') ? rawTransaction.substring(2) : rawTransaction,
      ),
    );
    final sig = await credentials.signToSignature(
      payload,
      chainId: _appStore.apiConfig.asset.chainId,
      isEIP1559: true,
    );
    final r = sig.r.toRadixString(16).padLeft(64, '0');
    final s = sig.s.toRadixString(16).padLeft(64, '0');
    return BroadcastTransactionRequestDto(
      unsignedTx: rawTransaction,
      r: '0x$r',
      s: '0x$s',
      v: sig.v,
    );
  }

  @override
  Future<void> close() {
    _ethPollingTimer?.cancel();
    return super.close();
  }
}
