import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_buy_payment_info_service.dart';
import 'package:realunit_wallet/screens/dashboard/cubits/pending_transaction_detail/pending_transaction_detail_cubit.dart';

class _MockBuyPaymentInfoService extends Mock implements RealUnitBuyPaymentInfoService {}

void main() {
  late _MockBuyPaymentInfoService service;

  setUp(() {
    service = _MockBuyPaymentInfoService();
  });

  group('$PendingTransactionDetailCubit', () {
    test('initial state is Initial', () {
      expect(
        PendingTransactionDetailCubit(service).state,
        const PendingTransactionDetailInitial(),
      );
    });

    blocTest<PendingTransactionDetailCubit, PendingTransactionDetailState>(
      'deactivate sends the quote id and emits Loading, Success',
      setUp: () => when(() => service.deactivateQuote(any())).thenAnswer((_) async {}),
      build: () => PendingTransactionDetailCubit(service),
      act: (cubit) => cubit.deactivate('42'),
      expect: () => const [
        PendingTransactionDetailLoading(),
        PendingTransactionDetailSuccess(),
      ],
      verify: (_) => verify(() => service.deactivateQuote('42')).called(1),
    );

    // The refusals of PUT /v1/realunit/buy/:id/deactivate as the API sends
    // them (RealUnitBuyService.deactivateOwnQuote), and the failures without
    // an API answer. Both 409 answers map to one reason: the API gives them no
    // distinct error code, and the app does not read the API's text.
    final refusals = <String, (Object, CancelQuoteFailureReason)>{
      '409 already completed': (
        const ApiException(
          statusCode: 409,
          code: 'UNKNOWN',
          message: 'Transaction request is already completed',
        ),
        CancelQuoteFailureReason.alreadyClosed,
      ),
      '409 already deactivated': (
        const ApiException(
          statusCode: 409,
          code: 'UNKNOWN',
          message: 'Transaction request is already deactivated',
        ),
        CancelQuoteFailureReason.alreadyClosed,
      ),
      '409 without a message': (
        const ApiException(statusCode: 409, code: 'UNKNOWN', message: ''),
        CancelQuoteFailureReason.alreadyClosed,
      ),
      '400 not a REALU bank-buy quote': (
        const ApiException(statusCode: 400, code: 'UNKNOWN', message: 'Not a REALU bank-buy quote'),
        CancelQuoteFailureReason.notEligible,
      ),
      '403 not your transaction request': (
        const ApiException(statusCode: 403, code: 'UNKNOWN', message: 'Not your transaction request'),
        CancelQuoteFailureReason.notFound,
      ),
      '404 transaction request not found': (
        const ApiException(statusCode: 404, code: 'UNKNOWN', message: 'Transaction request not found'),
        CancelQuoteFailureReason.notFound,
      ),
      '500 with an unknown message': (
        const ApiException(statusCode: 500, code: 'UNKNOWN', message: 'Internal server error'),
        CancelQuoteFailureReason.unknown,
      ),
      'upgrade required': (const UpgradeRequiredException(), CancelQuoteFailureReason.unknown),
      'a transport error': (Exception('connection reset'), CancelQuoteFailureReason.unknown),
      'a timeout': (
        TimeoutException('no answer', const Duration(seconds: 20)),
        CancelQuoteFailureReason.unknown,
      ),
    };

    for (final MapEntry(key: name, value: (error, reason)) in refusals.entries) {
      blocTest<PendingTransactionDetailCubit, PendingTransactionDetailState>(
        '$name emits Failure with reason ${reason.name}',
        setUp: () => when(() => service.deactivateQuote(any())).thenThrow(error),
        build: () => PendingTransactionDetailCubit(service),
        act: (cubit) => cubit.deactivate('42'),
        expect: () => [
          const PendingTransactionDetailLoading(),
          PendingTransactionDetailFailure(reason: reason),
        ],
      );
    }

    test('a second deactivate while the first is running sends nothing', () async {
      final answer = Completer<void>();
      when(() => service.deactivateQuote(any())).thenAnswer((_) => answer.future);

      final cubit = PendingTransactionDetailCubit(service);
      final first = cubit.deactivate('42');
      await cubit.deactivate('42');

      verify(() => service.deactivateQuote('42')).called(1);

      answer.complete();
      await first;
      expect(cubit.state, const PendingTransactionDetailSuccess());
    });

    test('a retry after a failure calls the API again', () async {
      when(() => service.deactivateQuote(any())).thenThrow(Exception('offline'));
      final cubit = PendingTransactionDetailCubit(service);
      await cubit.deactivate('42');
      expect(
        cubit.state,
        const PendingTransactionDetailFailure(reason: CancelQuoteFailureReason.unknown),
      );

      when(() => service.deactivateQuote(any())).thenAnswer((_) async {});
      await cubit.deactivate('42');

      expect(cubit.state, const PendingTransactionDetailSuccess());
      verify(() => service.deactivateQuote('42')).called(2);
    });

    test('emits nothing when it was closed while the API answered success', () async {
      final answer = Completer<void>();
      when(() => service.deactivateQuote(any())).thenAnswer((_) => answer.future);

      final cubit = PendingTransactionDetailCubit(service);
      final call = cubit.deactivate('42');
      await cubit.close();
      answer.complete();
      await call;

      expect(cubit.state, const PendingTransactionDetailLoading());
    });

    test('emits nothing when it was closed while the API answered an error', () async {
      final answer = Completer<void>();
      when(() => service.deactivateQuote(any())).thenAnswer((_) => answer.future);

      final cubit = PendingTransactionDetailCubit(service);
      final call = cubit.deactivate('42');
      await cubit.close();
      answer.completeError(Exception('late'));
      await call;

      expect(cubit.state, const PendingTransactionDetailLoading());
    });

    test('two failures with different reasons are different states', () {
      expect(
        const PendingTransactionDetailFailure(reason: CancelQuoteFailureReason.alreadyClosed),
        isNot(const PendingTransactionDetailFailure(reason: CancelQuoteFailureReason.notFound)),
      );
    });
  });
}
