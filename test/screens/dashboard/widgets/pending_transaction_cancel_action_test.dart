import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/screens/dashboard/cubits/pending_transaction_detail/pending_transaction_detail_cubit.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/cancel_quote_confirm_sheet.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_cancel_action.dart';
import 'package:realunit_wallet/styles/themes.dart';

import '../../../helper/pending_transaction_cancel_host.dart';

class _MockDetailCubit extends MockCubit<PendingTransactionDetailState>
    implements PendingTransactionDetailCubit {}

void main() {
  group('cancellableQuoteReference', () {
    test('a buy that waits for the payment is cancelled by its order', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            id: 7,
            uid: 'tx-uid',
            orderUid: 'order-uid',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        ),
        'order-uid',
      );
    });

    test('uses the uid when the quote has no orderUid', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            uid: 'quote-uid',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        ),
        'quote-uid',
      );
    });

    test('uses the uid, not the id, when the quote has both', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            id: 7,
            uid: 'quote-uid',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        ),
        'quote-uid',
      );
    });

    test('is null with only the numeric transaction id', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            id: 7,
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        ),
        isNull,
      );
    });

    test('is null without an id or uid', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        ),
        isNull,
      );
    });

    test('is null with an empty uid', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            uid: '',
            type: TransactionType.buy,
            state: TransactionState.waitingForPayment,
          ),
        ),
        isNull,
      );
    });

    test('is null for a buy that is already processing', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            uid: 'quote-uid',
            type: TransactionType.buy,
            state: TransactionState.processing,
          ),
        ),
        isNull,
      );
    });

    test('is null for a sale that waits for the tokens', () {
      expect(
        cancellableQuoteReference(
          const TransactionDto(
            uid: 'quote-uid',
            type: TransactionType.sell,
            state: TransactionState.waitingForPayment,
          ),
        ),
        isNull,
      );
    });
  });

  late _MockDetailCubit cubit;
  late StreamController<PendingTransactionDetailState> states;
  Object? popResult;
  var popped = false;

  setUp(() {
    cubit = _MockDetailCubit();
    states = StreamController<PendingTransactionDetailState>.broadcast();
    whenListen(
      cubit,
      states.stream,
      initialState: const PendingTransactionDetailInitial(),
    );
    when(() => cubit.deactivate(any())).thenAnswer((_) async {});
    popResult = null;
    popped = false;
  });

  tearDown(() => states.close());

  /// A start page that pushes the host page of the action, so a pop has
  /// somewhere to go and its result can be read.
  Future<void> pumpDetail(
    WidgetTester tester, {
    String quoteId = 'order-7',
  }) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () async {
                popResult = await context.push<String>('/detail');
                popped = true;
              },
              child: const Text('open'),
            ),
          ),
          routes: [
            GoRoute(
              path: 'detail',
              builder: (_, _) => BlocProvider<PendingTransactionDetailCubit>.value(
                value: cubit,
                child: PendingTransactionCancelHost(quoteId: quoteId),
              ),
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
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> emitState(WidgetTester tester, PendingTransactionDetailState state) async {
    when(() => cubit.state).thenReturn(state);
    states.add(state);
    await tester.pump();
    await tester.pump();
  }

  group('$PendingTransactionCancelAction', () {
    testWidgets('tapping the button asks first and calls nothing yet', (tester) async {
      await pumpDetail(tester);

      await tester.tap(find.text('Angebot stornieren'));
      await tester.pumpAndSettle();

      expect(find.byType(CancelQuoteConfirmSheet), findsOneWidget);
      expect(find.text('Dieses ausstehende Kaufangebot stornieren?'), findsOneWidget);
      verifyNever(() => cubit.deactivate(any()));
    });

    testWidgets('Angebot behalten in the sheet keeps the quote', (tester) async {
      await pumpDetail(tester);
      await tester.tap(find.text('Angebot stornieren'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Angebot behalten'));
      await tester.pumpAndSettle();

      expect(find.byType(CancelQuoteConfirmSheet), findsNothing);
      expect(find.byType(PendingTransactionCancelHost), findsOneWidget);
      verifyNever(() => cubit.deactivate(any()));
    });

    testWidgets('dismissing the sheet keeps the quote', (tester) async {
      await pumpDetail(tester);
      await tester.tap(find.text('Angebot stornieren'));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      expect(find.byType(CancelQuoteConfirmSheet), findsNothing);
      verifyNever(() => cubit.deactivate(any()));
    });

    testWidgets('confirming in the sheet cancels the quote by its order', (tester) async {
      await pumpDetail(tester);
      await tester.tap(find.text('Angebot stornieren'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(CancelQuoteConfirmSheet),
          matching: find.text('Angebot stornieren'),
        ),
      );
      await tester.pumpAndSettle();

      verify(() => cubit.deactivate('order-7')).called(1);
    });

    testWidgets('a quote named by its uid is cancelled by that uid', (tester) async {
      await pumpDetail(tester, quoteId: 'quote-uid');
      await tester.tap(find.text('Angebot stornieren'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(CancelQuoteConfirmSheet),
          matching: find.text('Angebot stornieren'),
        ),
      );
      await tester.pumpAndSettle();

      verify(() => cubit.deactivate('quote-uid')).called(1);
    });

    testWidgets('while the call runs the button spins and the page cannot be left', (
      tester,
    ) async {
      await pumpDetail(tester);

      await emitState(tester, const PendingTransactionDetailLoading());

      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PendingTransactionCancelHost), findsOneWidget);
      expect(popped, isFalse);
    });

    testWidgets('success closes the page and hands the quote reference back', (tester) async {
      await pumpDetail(tester);

      await emitState(tester, const PendingTransactionDetailSuccess());
      await tester.pumpAndSettle();

      expect(find.byType(PendingTransactionCancelHost), findsNothing);
      expect(popped, isTrue);
      expect(popResult, 'order-7');
    });

    const sentences = {
      CancelQuoteFailureReason.alreadyPaid:
          'Dieses Angebot ist bereits bezahlt und kann nicht mehr storniert werden.',
      CancelQuoteFailureReason.alreadyCancelled: 'Dieses Angebot wurde bereits storniert.',
      CancelQuoteFailureReason.notEligible: 'Dieses Angebot kann in der App nicht storniert werden.',
      CancelQuoteFailureReason.notFound: 'Dieses Angebot wurde nicht gefunden.',
      CancelQuoteFailureReason.unknown:
          'Das Angebot konnte nicht storniert werden. Bitte versuchen Sie es erneut.',
    };

    test('every failure reason has its own sentence', () {
      expect(sentences.keys.toSet(), CancelQuoteFailureReason.values.toSet());
      expect(sentences.values.toSet(), hasLength(CancelQuoteFailureReason.values.length));
    });

    for (final MapEntry(key: reason, value: sentence) in sentences.entries) {
      testWidgets('a failure ${reason.name} shows its sentence and keeps the page open', (
        tester,
      ) async {
        await pumpDetail(tester);

        await emitState(tester, PendingTransactionDetailFailure(reason: reason));

        expect(find.text(sentence), findsOneWidget);
        expect(find.byType(PendingTransactionCancelHost), findsOneWidget);
        expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isTrue);
        expect(popped, isFalse);
      });
    }
  });
}
