import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_blockchain_api_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/payment/sell_exceptions.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/broadcast_transaction_request_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/real_unit_sell_payment_info_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/real_unit_unsigned_transactions_request_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/sell_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_sell_payment_info_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/wallet/wallet_account.dart';
import 'package:realunit_wallet/screens/sell_bitbox/cubit/sell_bitbox_cubit.dart';
import 'package:realunit_wallet/styles/currency.dart';

import '../../helper/fake_bitbox_credentials.dart';
import '../../helper/sell_bitbox_unsigned_txs.dart';

class _MockFaucet extends Mock implements DfxFaucetService {}

class _MockBlockchain extends Mock implements DfxBlockchainApiService {}

class _MockSellService extends Mock implements RealUnitSellPaymentInfoService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockWallet extends Mock implements AWallet {}

class _MockWalletAccount extends Mock implements AWalletAccount {}

const _earlierHash = '0x1111111111111111111111111111111111111111111111111111111111111111';

// The 409 of DFXswiss/backend#6998 with and without the earlier deposit hash.
const _withTxHash = SellDepositPendingException(transactionRequestId: 17, txHash: _earlierHash);
const _withoutTxHash = SellDepositPendingException(transactionRequestId: 17);

SellPaymentInfo _info() => const SellPaymentInfo(
  id: 42,
  amount: 100,
  exchangeRate: 1.0,
  rate: 1.0,
  beneficiary: BeneficiaryDto(iban: 'CH...'),
  estimatedAmount: 100.0,
  currency: Currency.chf,
  depositAddress: sellQuoteDepositAddress,
  tokenAddress: sellQuoteRealuAddress,
  chainId: 1,
  ethBalance: 1.0,
  requiredGasEth: 0.001,
  zchfAmount: sellQuoteZchfAmount,
);

void main() {
  late _MockSellService sellService;
  late _MockAppStore appStore;
  late _MockWalletAccount account;

  final pair = RealUnitUnsignedTransactionsRequestDto(
    swap: matchingSellSwapHex,
    deposit: matchingSellDepositHex,
  );

  setUpAll(() {
    registerFallbackValue(const BroadcastTransactionRequestDto(unsignedTx: '', r: '', s: '', v: 0));
    registerFallbackValue(_info());
  });

  setUp(() {
    sellService = _MockSellService();
    appStore = _MockAppStore();
    final wallet = _MockWallet();
    account = _MockWalletAccount();

    when(() => appStore.wallet).thenReturn(wallet);
    when(() => appStore.apiConfig).thenReturn(const ApiConfig(networkMode: NetworkMode.mainnet));
    when(() => appStore.primaryAddress).thenReturn('0xwallet');
    when(() => wallet.currentAccount).thenReturn(account);
    when(() => account.primaryAddress).thenReturn(FakeBitboxCredentials());
  });

  Future<SellBitboxCubit> ready() async {
    final cubit = SellBitboxCubit(
      paymentInfo: _info(),
      faucetService: _MockFaucet(),
      blockchainService: _MockBlockchain(),
      sellService: sellService,
      appStore: appStore,
    )..start();
    await cubit.stream.firstWhere((s) => s is SellBitboxEthReady);
    return cubit;
  }

  // Answers each call with the next entry: an exception is thrown, a value returned.
  Answer<Future<T>> sequence<T>(List<Object> answers) {
    var i = 0;
    return (_) async {
      final next = answers[i < answers.length ? i++ : answers.length - 1];
      if (next is Exception) throw next;
      return next as T;
    };
  }

  group('unsigned-transactions 409', () {
    test('with txHash: confirms the earlier request with it, then starts again', () async {
      when(
        () => sellService.createUnsignedTransactions(any()),
      ).thenAnswer(sequence<RealUnitUnsignedTransactionsRequestDto>([_withTxHash, pair]));
      when(() => sellService.confirmEarlierSellRequest(any(), any())).thenAnswer((_) async {});

      final cubit = await ready();
      await cubit.proceedToSwap();

      expect(cubit.state, isA<SellBitboxAwaitingSwapConfirm>());
      verify(() => sellService.confirmEarlierSellRequest(17, _earlierHash)).called(1);
      verify(() => sellService.createUnsignedTransactions(42)).called(2);
      verifyNever(() => sellService.confirmPaymentWithTxHash(any(), any()));
      await cubit.close();
    });

    test('with txHash, already confirmed: starts again as well', () async {
      when(
        () => sellService.createUnsignedTransactions(any()),
      ).thenAnswer(sequence<RealUnitUnsignedTransactionsRequestDto>([_withTxHash, pair]));
      when(() => sellService.confirmEarlierSellRequest(any(), any())).thenThrow(
        const AlreadyConfirmedException(
          statusCode: 409,
          code: 'CONFLICT',
          message: 'Transaction request is already confirmed',
        ),
      );

      final cubit = await ready();
      await cubit.proceedToSwap();

      expect(cubit.state, isA<SellBitboxAwaitingSwapConfirm>());
      await cubit.close();
    });

    test('without txHash: try later, no confirm, no plain error', () async {
      when(() => sellService.createUnsignedTransactions(any())).thenThrow(_withoutTxHash);

      final cubit = await ready();
      await cubit.proceedToSwap();

      expect(cubit.state, isA<SellBitboxTryLater>());
      expect((cubit.state as SellBitboxTryLater).resumesAtDeposit, isFalse);
      verifyNever(() => sellService.confirmEarlierSellRequest(any(), any()));
      await cubit.close();
    });

    test('without txHash: retry later asks for the unsigned transactions again', () async {
      when(
        () => sellService.createUnsignedTransactions(any()),
      ).thenAnswer(sequence<RealUnitUnsignedTransactionsRequestDto>([_withoutTxHash, pair]));

      final cubit = await ready();
      await cubit.proceedToSwap();
      expect(cubit.state, isA<SellBitboxTryLater>());

      await cubit.retryLater();

      expect(cubit.state, isA<SellBitboxAwaitingSwapConfirm>());
      verify(() => sellService.createUnsignedTransactions(42)).called(2);
      await cubit.close();
    });

    test('with txHash, the confirm fails: try later instead of a plain error', () async {
      when(() => sellService.createUnsignedTransactions(any())).thenThrow(_withTxHash);
      when(
        () => sellService.confirmEarlierSellRequest(any(), any()),
      ).thenAnswer((_) async => throw Exception('confirm down'));

      final cubit = await ready();
      await cubit.proceedToSwap();

      expect(cubit.state, isA<SellBitboxTryLater>());
      verify(() => sellService.createUnsignedTransactions(42)).called(1);
      await cubit.close();
    });

    test('the same earlier request named again after its confirm: try later, no loop', () async {
      when(() => sellService.createUnsignedTransactions(any())).thenThrow(_withTxHash);
      when(() => sellService.confirmEarlierSellRequest(any(), any())).thenAnswer((_) async {});

      final cubit = await ready();
      await cubit.proceedToSwap();

      expect(cubit.state, isA<SellBitboxTryLater>());
      verify(() => sellService.confirmEarlierSellRequest(17, _earlierHash)).called(1);
      verify(() => sellService.createUnsignedTransactions(42)).called(2);
      await cubit.close();
    });
  });

  group('409 naming this flow\'s own request', () {
    // A malformed body: the API excludes the current request (id 42). It must
    // not be confirmed with the earlier hash, neither before its own deposit
    // nor a second time after it.
    const ownRequest = SellDepositPendingException(transactionRequestId: 42, txHash: _earlierHash);

    test('at unsigned-transactions: try later, no confirm', () async {
      when(() => sellService.createUnsignedTransactions(any())).thenThrow(ownRequest);

      final cubit = await ready();
      await cubit.proceedToSwap();

      expect(cubit.state, isA<SellBitboxTryLater>());
      verifyNever(() => sellService.confirmEarlierSellRequest(any(), any()));
      verifyNever(() => sellService.confirmPaymentWithTxHash(any(), any()));
      verify(() => sellService.createUnsignedTransactions(42)).called(1);
      await cubit.close();
    });

    test('at the deposit broadcast: try later at the deposit, no confirm', () async {
      when(() => sellService.createUnsignedTransactions(any())).thenAnswer((_) async => pair);
      when(() => sellService.broadcastTransaction(any(), any())).thenAnswer(
        sequence<String>(['0xswap', ownRequest]),
      );

      final cubit = await ready();
      await cubit.proceedToSwap();
      await cubit.confirmSwap();
      await cubit.confirmDeposit();

      expect(cubit.state, isA<SellBitboxTryLater>());
      expect((cubit.state as SellBitboxTryLater).resumesAtDeposit, isTrue);
      verifyNever(() => sellService.confirmEarlierSellRequest(any(), any()));
      verifyNever(() => sellService.confirmPaymentWithTxHash(any(), any()));
      verify(() => sellService.broadcastTransaction(any(), any())).called(2);
      await cubit.close();
    });
  });

  group('deposit broadcast 409', () {
    Future<SellBitboxCubit> atDepositConfirm() async {
      when(() => sellService.createUnsignedTransactions(any())).thenAnswer((_) async => pair);
      final cubit = await ready();
      await cubit.proceedToSwap();
      await cubit.confirmSwap();
      expect(cubit.state, isA<SellBitboxAwaitingDepositConfirm>());
      return cubit;
    }

    test('with txHash: confirms the earlier request, then sends the same deposit again', () async {
      final sent = <BroadcastTransactionRequestDto>[];
      var call = 0;
      when(() => sellService.broadcastTransaction(any(), any())).thenAnswer((invocation) async {
        sent.add(invocation.positionalArguments[1] as BroadcastTransactionRequestDto);
        call++;
        if (call == 2) throw _withTxHash;
        return call == 1 ? '0xswap' : '0xdeposit';
      });
      when(() => sellService.confirmEarlierSellRequest(any(), any())).thenAnswer((_) async {});
      when(() => sellService.confirmPaymentWithTxHash(any(), any())).thenAnswer((_) async {});

      final cubit = await atDepositConfirm();
      await cubit.confirmDeposit();

      expect(cubit.state, isA<SellBitboxSuccess>());
      verify(() => sellService.confirmEarlierSellRequest(17, _earlierHash)).called(1);
      verify(() => sellService.confirmPaymentWithTxHash(any(), '0xdeposit')).called(1);
      // swap, refused deposit, the same deposit again: never re-signed, no second swap
      expect(sent, hasLength(3));
      expect(sent[2], sent[1]);
      verify(() => sellService.createUnsignedTransactions(42)).called(1);
      await cubit.close();
    });

    test('without txHash: try later at the deposit, then the same deposit again', () async {
      final sent = <BroadcastTransactionRequestDto>[];
      var call = 0;
      when(() => sellService.broadcastTransaction(any(), any())).thenAnswer((invocation) async {
        sent.add(invocation.positionalArguments[1] as BroadcastTransactionRequestDto);
        call++;
        if (call == 2) throw _withoutTxHash;
        return call == 1 ? '0xswap' : '0xdeposit';
      });
      when(() => sellService.confirmPaymentWithTxHash(any(), any())).thenAnswer((_) async {});

      final cubit = await atDepositConfirm();
      await cubit.confirmDeposit();

      expect(cubit.state, isA<SellBitboxTryLater>());
      expect((cubit.state as SellBitboxTryLater).resumesAtDeposit, isTrue);
      verifyNever(() => sellService.confirmEarlierSellRequest(any(), any()));
      verifyNever(() => sellService.confirmPaymentWithTxHash(any(), any()));

      await cubit.retryLater();

      expect(cubit.state, isA<SellBitboxSuccess>());
      expect(sent, hasLength(3));
      expect(sent[2], sent[1]);
      verify(() => sellService.confirmPaymentWithTxHash(any(), '0xdeposit')).called(1);
      await cubit.close();
    });
  });

  group('swap broadcast 409', () {
    Future<SellBitboxCubit> atDepositConfirm() async {
      when(() => sellService.createUnsignedTransactions(any())).thenAnswer((_) async => pair);
      final cubit = await ready();
      await cubit.proceedToSwap();
      await cubit.confirmSwap();
      expect(cubit.state, isA<SellBitboxAwaitingDepositConfirm>());
      return cubit;
    }

    test('with txHash: confirms the earlier request, then fresh unsigned transactions', () async {
      when(() => sellService.broadcastTransaction(any(), any())).thenThrow(_withTxHash);
      when(() => sellService.confirmEarlierSellRequest(any(), any())).thenAnswer((_) async {});

      final cubit = await atDepositConfirm();
      await cubit.confirmDeposit();

      expect(cubit.state, isA<SellBitboxAwaitingSwapConfirm>());
      verify(() => sellService.confirmEarlierSellRequest(17, _earlierHash)).called(1);
      verify(() => sellService.broadcastTransaction(any(), any())).called(1);
      verify(() => sellService.createUnsignedTransactions(42)).called(2);
      await cubit.close();
    });

    test('without txHash: try later, not at the deposit, no confirm', () async {
      when(() => sellService.broadcastTransaction(any(), any())).thenThrow(_withoutTxHash);

      final cubit = await atDepositConfirm();
      await cubit.confirmDeposit();

      expect(cubit.state, isA<SellBitboxTryLater>());
      expect((cubit.state as SellBitboxTryLater).resumesAtDeposit, isFalse);
      verifyNever(() => sellService.confirmEarlierSellRequest(any(), any()));
      verify(() => sellService.broadcastTransaction(any(), any())).called(1);
      await cubit.close();
    });
  });

  test('retryLater is a no-op outside SellBitboxTryLater', () async {
    final cubit = await ready();
    final before = cubit.state;
    await cubit.retryLater();
    expect(cubit.state, same(before));
    await cubit.close();
  });
}
