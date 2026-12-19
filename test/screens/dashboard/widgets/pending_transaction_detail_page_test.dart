import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/screens/dashboard/cubits/pending_transaction_detail/pending_transaction_detail_cubit.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_cancel_action.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_detail_page.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_row.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/styles/themes.dart';

import '../../../helper/helper.dart';

TransactionDto _buy() => TransactionDto(
  type: TransactionType.buy,
  inputAmount: 5000,
  inputAsset: 'CHF',
  outputAmount: 50,
  outputAsset: 'REALU',
  state: TransactionState.processing,
  date: DateTime.utc(2026, 5, 15, 10),
  sourceAccount: 'CH9300762011623852957',
  targetAccount: '0x1111111111111111111111111111111111111111',
);

class _MockDetailCubit extends MockCubit<PendingTransactionDetailState>
    implements PendingTransactionDetailCubit {}

void main() {
  group('$PendingTransactionDetailPage', () {
    testWidgets(
      'buy shows amount, status and IBAN and hides wallet and receipt',
      (tester) async {
        await tester.pumpApp(
          PendingTransactionDetailPage(
            args: PendingTransactionDetailArgs(transaction: _buy()),
          ),
          locale: const Locale('de'),
        );

        expect(find.text('Kauf'), findsOneWidget);
        expect(find.text('5000.00 CHF'), findsOneWidget);
        expect(find.text('Betrag in REALU'), findsOneWidget);
        expect(find.text('ca. 50.00'), findsOneWidget);
        expect(find.text('In Bearbeitung'), findsOneWidget);
        expect(
          find.text(
            '15.05.2026 | ${DateTime.utc(2026, 5, 15, 10).toLocal().hour}:00',
          ),
          findsOneWidget,
        );
        expect(find.text('CH9300762011623852957'), findsNothing);
        expect(find.text('IBAN'), findsNothing);
        expect(
          find.text('0x1111111111111111111111111111111111111111'),
          findsNothing,
        );
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
      },
    );

    testWidgets('buy waiting for the bank payment says so', (tester) async {
      await tester.pumpApp(
        const PendingTransactionDetailPage(
          args: PendingTransactionDetailArgs(
            transaction: TransactionDto(
              type: TransactionType.buy,
              inputAmount: 5000,
              inputAsset: 'CHF',
              state: TransactionState.waitingForPayment,
            ),
          ),
        ),
        locale: const Locale('de'),
      );

      expect(find.text('Warte auf Zahlung'), findsOneWidget);
      expect(find.text('Warte auf REALU'), findsNothing);
    });

    testWidgets('a swap is titled Tausch', (tester) async {
      await tester.pumpApp(
        const PendingTransactionDetailPage(
          args: PendingTransactionDetailArgs(
            transaction: TransactionDto(type: TransactionType.swap),
          ),
        ),
        locale: const Locale('de'),
      );

      expect(find.widgetWithText(AppBar, 'Tausch'), findsOneWidget);
    });

    testWidgets('a referral payout is titled Empfehlungsprämie', (tester) async {
      await tester.pumpApp(
        const PendingTransactionDetailPage(
          args: PendingTransactionDetailArgs(
            transaction: TransactionDto(type: TransactionType.referral),
          ),
        ),
        locale: const Locale('de'),
      );

      expect(find.widgetWithText(AppBar, 'Empfehlungsprämie'), findsOneWidget);
    });

    testWidgets('a transaction without a type is titled In Bearbeitung', (tester) async {
      await tester.pumpApp(
        const PendingTransactionDetailPage(
          args: PendingTransactionDetailArgs(transaction: TransactionDto()),
        ),
        locale: const Locale('de'),
      );

      expect(find.widgetWithText(AppBar, 'In Bearbeitung'), findsOneWidget);
    });

    testWidgets(
      'without a complete input the output is the headline and the input amount the field',
      (tester) async {
        await tester.pumpApp(
          const PendingTransactionDetailPage(
            args: PendingTransactionDetailArgs(
              transaction: TransactionDto(
                type: TransactionType.buy,
                outputAmount: 50,
                outputAsset: 'REALU',
                state: TransactionState.processing,
              ),
            ),
          ),
          locale: const Locale('de'),
        );

        expect(find.text('50.00 REALU'), findsOneWidget);
        expect(find.textContaining('Betrag in'), findsNothing);
      },
    );

    group('Angebot stornieren', () {
      Future<void> pump(WidgetTester tester, TransactionDto transaction) async {
        final cubit = _MockDetailCubit();
        when(() => cubit.state).thenReturn(const PendingTransactionDetailInitial());
        await tester.pumpApp(
          BlocProvider<PendingTransactionDetailCubit>.value(
            value: cubit,
            child: PendingTransactionDetailPage(
              args: PendingTransactionDetailArgs(transaction: transaction),
            ),
          ),
          locale: const Locale('de'),
        );
      }

      testWidgets('is offered for a buy that waits for the payment, by its order', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            id: 7,
            uid: 'tx-uid',
            orderUid: 'order-uid',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        );

        expect(find.text('Angebot stornieren'), findsOneWidget);
        expect(
          tester
              .widget<PendingTransactionCancelAction>(
                find.byType(PendingTransactionCancelAction),
              )
              .quoteId,
          'order-uid',
        );
      });

      testWidgets('is not offered with only the numeric transaction id', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            id: 7,
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        );

        expect(find.text('Angebot stornieren'), findsNothing);
      });

      testWidgets('uses the uid when the quote has no orderUid', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            uid: 'quote-uid',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        );

        expect(
          tester
              .widget<PendingTransactionCancelAction>(
                find.byType(PendingTransactionCancelAction),
              )
              .quoteId,
          'quote-uid',
        );
      });

      testWidgets('uses the uid, not the id, when the quote has both', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            id: 7,
            uid: 'quote-uid',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        );

        expect(
          tester
              .widget<PendingTransactionCancelAction>(
                find.byType(PendingTransactionCancelAction),
              )
              .quoteId,
          'quote-uid',
        );
      });

      testWidgets('is not offered without an id or uid', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        );

        expect(find.text('Angebot stornieren'), findsNothing);
      });

      testWidgets('is not offered with an empty uid', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            uid: '',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        );

        expect(find.text('Angebot stornieren'), findsNothing);
      });

      testWidgets('is not offered for a buy that is already processing', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            id: 7,
            type: TransactionType.buy,
            state: TransactionState.processing,
          ),
        );

        expect(find.text('Angebot stornieren'), findsNothing);
      });

      testWidgets('is not offered for a sale that waits for the tokens', (tester) async {
        await pump(
          tester,
          const TransactionDto(
            id: 7,
            type: TransactionType.sell,
            state: TransactionState.waitingForPayment,
          ),
        );

        expect(find.text('Angebot stornieren'), findsNothing);
      });
    });

    testWidgets(
      'sell waiting for the tokens names the tokens and marks the payout as approximate',
      (tester) async {
        await tester.pumpApp(
          const PendingTransactionDetailPage(
            args: PendingTransactionDetailArgs(
              transaction: TransactionDto(
                type: TransactionType.sell,
                inputAmount: 30,
                inputAsset: 'REALU',
                outputAmount: 2970,
                outputAsset: 'CHF',
                state: TransactionState.waitingForPayment,
              ),
            ),
          ),
          locale: const Locale('de'),
        );

        expect(find.text('Warte auf REALU'), findsOneWidget);
        expect(find.text('Warte auf Zahlung'), findsNothing);
        expect(find.text('Auszahlung in CHF'), findsOneWidget);
        expect(find.text('ca. 2970.00'), findsOneWidget);
      },
    );

    testWidgets('sell with wallet target shows no IBAN', (tester) async {
      await tester.pumpApp(
        const PendingTransactionDetailPage(
          args: PendingTransactionDetailArgs(
            transaction: TransactionDto(
              type: TransactionType.sell,
              targetAccount: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
        locale: const Locale('de'),
      );

      expect(find.text('IBAN'), findsNothing);
      expect(
        find.text('0x1111111111111111111111111111111111111111'),
        findsNothing,
      );
    });

    testWidgets('tapping PendingTransactionRow opens the detail page', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: PendingTransactionRow(transaction: _buy()),
            ),
            routes: [
              GoRoute(
                name: AppRoutes.transactionDetail,
                path: 'transactionDetail',
                builder: (_, state) {
                  final extra = state.extra as PendingTransactionDetailArgs;
                  return PendingTransactionDetailPage(args: extra);
                },
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: realUnitTheme,
          locale: const Locale('de'),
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

      await tester.tap(find.byType(PendingTransactionRow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PendingTransactionDetailPage), findsOneWidget);
      expect(find.text('5000.00 CHF'), findsOneWidget);
    });
  });
}
