import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/screens/dashboard/bloc/pending_transactions_cubit.dart';

class _MockTransactionHistoryService extends Mock implements TransactionHistoryService {}

const _byOrder = TransactionDto(id: 1, orderUid: 'order-1', type: TransactionType.buy);
const _byUid = TransactionDto(uid: 'quote-uid', type: TransactionType.buy);
const _other = TransactionDto(id: 2, type: TransactionType.sell);

void main() {
  late _MockTransactionHistoryService service;

  setUp(() {
    service = _MockTransactionHistoryService();
  });

  Future<PendingTransactionsCubit> loaded(List<TransactionDto> transactions) async {
    when(() => service.fetchPendingTransactions()).thenAnswer((_) async => transactions);
    final cubit = PendingTransactionsCubit(service);
    await cubit.stream.firstWhere((s) => s.isNotEmpty);
    return cubit;
  }

  group('$PendingTransactionsCubit', () {
    test('initial state is an empty list', () {
      when(() => service.fetchPendingTransactions()).thenAnswer((_) async => []);

      final cubit = PendingTransactionsCubit(service);

      expect(cubit.state, isEmpty);
    });

    test('emits the fetched pending list on construction', () async {
      final cubit = await loaded([_byOrder, _other]);

      expect(cubit.state, [_byOrder, _other]);
    });

    test('stays empty when the first load throws', () async {
      when(() => service.fetchPendingTransactions())
          .thenAnswer((_) async => throw Exception('network'));

      final cubit = PendingTransactionsCubit(service);
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state, isEmpty);
    });

    test('a failed reload keeps the rows already shown', () async {
      final cubit = await loaded([_byOrder, _other]);
      when(() => service.fetchPendingTransactions())
          .thenAnswer((_) async => throw Exception('network'));

      await cubit.applyDetailReturn(null);

      expect(cubit.state, [_byOrder, _other]);
    });

    test('a quote with id and uid is recognised by its uid, not by its id', () async {
      const both = TransactionDto(id: 5, uid: 'quote-5', type: TransactionType.buy);
      final cubit = await loaded([both, _other]);
      when(() => service.fetchPendingTransactions())
          .thenAnswer((_) async => throw Exception('network'));

      await cubit.applyDetailReturn('5');
      expect(cubit.state, [both, _other]);

      await cubit.applyDetailReturn('quote-5');
      expect(cubit.state, [_other]);
    });

    test('applyDetailReturn(null) only reloads', () async {
      final cubit = await loaded([_byOrder, _other]);
      when(() => service.fetchPendingTransactions()).thenAnswer((_) async => [_byOrder]);

      await cubit.applyDetailReturn(null);

      expect(cubit.state, [_byOrder]);
      verify(() => service.fetchPendingTransactions()).called(2);
    });

    test('applyDetailReturn drops the cancelled quote by its order before the reload answers', () async {
      final cubit = await loaded([_byOrder, _other]);
      final answer = Completer<List<TransactionDto>>();
      when(() => service.fetchPendingTransactions()).thenAnswer((_) => answer.future);

      final done = cubit.applyDetailReturn('order-1');
      expect(cubit.state, [_other]);

      answer.complete([_other]);
      await done;
      expect(cubit.state, [_other]);
    });

    test('applyDetailReturn drops a quote that only has a uid', () async {
      final cubit = await loaded([_byUid, _other]);
      when(() => service.fetchPendingTransactions())
          .thenAnswer((_) async => throw Exception('network'));

      await cubit.applyDetailReturn('quote-uid');

      expect(cubit.state, [_other]);
    });

    test('a cancelled quote stays gone when the reload fails', () async {
      final cubit = await loaded([_byOrder, _other]);
      when(() => service.fetchPendingTransactions())
          .thenAnswer((_) async => throw Exception('network'));

      await cubit.applyDetailReturn('order-1');

      expect(cubit.state, [_other]);
    });

    test('an older load that answers late cannot restore a cancelled quote', () async {
      final slowFirst = Completer<List<TransactionDto>>();
      when(() => service.fetchPendingTransactions()).thenAnswer((_) => slowFirst.future);
      final cubit = PendingTransactionsCubit(service);

      when(() => service.fetchPendingTransactions()).thenAnswer((_) async => [_other]);
      await cubit.applyDetailReturn('order-1');
      expect(cubit.state, [_other]);

      slowFirst.complete([_byOrder, _other]);
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state, [_other]);
    });

    test('applyDetailReturn after close does nothing', () async {
      final cubit = await loaded([_byOrder]);
      await cubit.close();

      await cubit.applyDetailReturn('order-1');

      expect(cubit.state, [_byOrder]);
      verify(() => service.fetchPendingTransactions()).called(1);
    });

    test('a load that answers after close emits nothing', () async {
      final answer = Completer<List<TransactionDto>>();
      when(() => service.fetchPendingTransactions()).thenAnswer((_) => answer.future);
      final cubit = PendingTransactionsCubit(service);

      await cubit.close();
      answer.complete([_byOrder]);
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state, isEmpty);
    });
  });
}
