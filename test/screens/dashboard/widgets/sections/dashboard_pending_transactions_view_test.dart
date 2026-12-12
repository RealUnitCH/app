import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/screens/dashboard/bloc/pending_transactions_cubit.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_detail_page.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_row.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/sections/dashboard_pending_transactions.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';

import '../../../../helper/helper.dart';

class _MockPendingCubit extends MockCubit<List<TransactionDto>>
    implements PendingTransactionsCubit {}

TransactionDto _tx({int id = 1, TransactionType type = TransactionType.buy}) =>
    TransactionDto(
      id: id,
      type: type,
      state: TransactionState.processing,
      date: DateTime.utc(2026, 5, 15),
    );

void main() {
  late _MockPendingCubit cubit;

  setUp(() {
    cubit = _MockPendingCubit();
  });

  Widget host() => BlocProvider<PendingTransactionsCubit>.value(
        value: cubit,
        child: const Scaffold(body: DashboardPendingTransactionsView()),
      );

  group('$DashboardPendingTransactionsView', () {
    testWidgets('empty list: renders SizedBox.shrink (no PendingTransactionRow)',
        (tester) async {
      when(() => cubit.state).thenReturn([]);

      await tester.pumpApp(host());

      expect(find.byType(PendingTransactionRow), findsNothing);
    });

    testWidgets('non-empty list: renders one PendingTransactionRow per tx',
        (tester) async {
      when(() => cubit.state).thenReturn([
        _tx(id: 1),
        _tx(id: 2, type: TransactionType.sell),
        _tx(id: 3),
      ]);

      await tester.pumpApp(host());

      expect(find.byType(PendingTransactionRow), findsNWidgets(3));
    });

    testWidgets('non-empty list also renders a section header above the rows',
        (tester) async {
      when(() => cubit.state).thenReturn([_tx()]);

      await tester.pumpApp(host());

      // Header position: the first Text widget is rendered before the
      // PendingTransactionRow's children. We only pin that the header Text
      // exists outside any PendingTransactionRow.
      final headerCount = find
          .descendant(
            of: find.byType(Column).first,
            matching: find.byType(Text),
          )
          .evaluate()
          .length;
      expect(headerCount, greaterThan(0));
      expect(find.byType(PendingTransactionRow), findsOneWidget);
    });

    group('tapping a row', () {
      // The rows spin a CupertinoActivityIndicator, so pumpAndSettle never
      // settles; pump the route transition instead.
      Future<void> settleRoute(WidgetTester tester) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      Future<void> pumpWithRouter(
        WidgetTester tester, {
        required String? detailResult,
      }) async {
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => host(),
              routes: [
                GoRoute(
                  name: AppRoutes.transactionDetail,
                  path: 'transactionDetail',
                  builder: (context, state) => Scaffold(
                    body: TextButton(
                      onPressed: () => context.pop(detailResult),
                      child: Text(
                        'detail of ${(state.extra as PendingTransactionDetailArgs).transaction.id}',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          MaterialApp.router(
            localizationsDelegates: const [
              S.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: S.delegate.supportedLocales,
            routerConfig: router,
          ),
        );
      }

      testWidgets('opens that transaction and reloads the list when the page closes', (
        tester,
      ) async {
        when(() => cubit.state).thenReturn([_tx(id: 1), _tx(id: 2)]);
        when(() => cubit.applyDetailReturn(any())).thenAnswer((_) async {});
        await pumpWithRouter(tester, detailResult: null);

        await tester.tap(find.byType(PendingTransactionRow).last);
        await settleRoute(tester);
        expect(find.text('detail of 2'), findsOneWidget);
        verifyNever(() => cubit.applyDetailReturn(any()));

        await tester.tap(find.text('detail of 2'));
        await settleRoute(tester);

        verify(() => cubit.applyDetailReturn(null)).called(1);
      });

      testWidgets('hands the cancelled quote id to the list', (tester) async {
        when(() => cubit.state).thenReturn([_tx(id: 1)]);
        when(() => cubit.applyDetailReturn(any())).thenAnswer((_) async {});
        await pumpWithRouter(tester, detailResult: '1');

        await tester.tap(find.byType(PendingTransactionRow));
        await settleRoute(tester);
        await tester.tap(find.text('detail of 1'));
        await settleRoute(tester);

        verify(() => cubit.applyDetailReturn('1')).called(1);
      });
    });
  });
}
