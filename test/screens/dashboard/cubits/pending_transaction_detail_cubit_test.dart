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

    blocTest<PendingTransactionDetailCubit, PendingTransactionDetailState>(
      'an API refusal emits Failure with the API message',
      setUp: () => when(() => service.deactivateQuote(any())).thenThrow(
        const ApiException(statusCode: 400, code: 'UNKNOWN', message: 'Quote already paid'),
      ),
      build: () => PendingTransactionDetailCubit(service),
      act: (cubit) => cubit.deactivate('42'),
      expect: () => const [
        PendingTransactionDetailLoading(),
        PendingTransactionDetailFailure(message: 'Quote already paid'),
      ],
    );

    blocTest<PendingTransactionDetailCubit, PendingTransactionDetailState>(
      'an upgrade-required answer emits Failure without API text',
      setUp: () => when(() => service.deactivateQuote(any())).thenThrow(
        const UpgradeRequiredException(),
      ),
      build: () => PendingTransactionDetailCubit(service),
      act: (cubit) => cubit.deactivate('42'),
      expect: () => const [
        PendingTransactionDetailLoading(),
        PendingTransactionDetailFailure(message: ''),
      ],
    );

    blocTest<PendingTransactionDetailCubit, PendingTransactionDetailState>(
      'a failure without an API body emits Failure with an empty message',
      setUp: () => when(() => service.deactivateQuote(any())).thenThrow(
        Exception('connection reset'),
      ),
      build: () => PendingTransactionDetailCubit(service),
      act: (cubit) => cubit.deactivate('42'),
      expect: () => const [
        PendingTransactionDetailLoading(),
        PendingTransactionDetailFailure(message: ''),
      ],
    );

    blocTest<PendingTransactionDetailCubit, PendingTransactionDetailState>(
      'a request that timed out emits Failure with an empty message',
      setUp: () => when(() => service.deactivateQuote(any())).thenThrow(
        TimeoutException('no answer', const Duration(seconds: 20)),
      ),
      build: () => PendingTransactionDetailCubit(service),
      act: (cubit) => cubit.deactivate('42'),
      expect: () => const [
        PendingTransactionDetailLoading(),
        PendingTransactionDetailFailure(message: ''),
      ],
    );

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
      expect(cubit.state, const PendingTransactionDetailFailure(message: ''));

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

    test('two failures with different messages are different states', () {
      expect(
        const PendingTransactionDetailFailure(message: 'a'),
        isNot(const PendingTransactionDetailFailure(message: 'b')),
      );
    });
  });
}
