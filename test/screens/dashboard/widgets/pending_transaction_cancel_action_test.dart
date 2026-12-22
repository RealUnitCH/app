import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_buy_payment_info_service.dart';
import 'package:realunit_wallet/screens/dashboard/cubits/pending_transaction_detail/pending_transaction_detail_cubit.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/cancel_quote_confirm_sheet.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_cancel_action.dart';
import 'package:realunit_wallet/styles/themes.dart';

import '../../../helper/pending_transaction_cancel_host.dart';

class _MockBuyPaymentInfoService extends Mock implements RealUnitBuyPaymentInfoService {}

void main() {
  late _MockBuyPaymentInfoService service;
  Object? popResult;
  var popped = false;

  setUp(() {
    service = _MockBuyPaymentInfoService();
    when(() => service.deactivateQuote(any())).thenAnswer((_) async {});
    popResult = null;
    popped = false;
  });

  /// A start page that pushes the host page of the action with the real
  /// [PendingTransactionDetailCubit] over the mocked service, so a pop has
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
              builder: (_, _) => BlocProvider(
                create: (_) => PendingTransactionDetailCubit(service),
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

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('Angebot stornieren'));
    await tester.pumpAndSettle();
  }

  /// Confirms in the sheet and lets the sheet close. Pumps frames instead of
  /// settling, because a running call shows a spinner that never settles.
  Future<void> confirmInSheet(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(CancelQuoteConfirmSheet),
        matching: find.text('Angebot stornieren'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  group('$PendingTransactionCancelAction', () {
    testWidgets('tapping the button asks first and calls nothing yet', (tester) async {
      await pumpDetail(tester);

      await openSheet(tester);

      expect(find.byType(CancelQuoteConfirmSheet), findsOneWidget);
      expect(find.text('Dieses ausstehende Kaufangebot stornieren?'), findsOneWidget);
      verifyNever(() => service.deactivateQuote(any()));
    });

    testWidgets('Angebot behalten in the sheet keeps the quote', (tester) async {
      await pumpDetail(tester);
      await openSheet(tester);

      await tester.tap(find.text('Angebot behalten'));
      await tester.pumpAndSettle();

      expect(find.byType(CancelQuoteConfirmSheet), findsNothing);
      expect(find.byType(PendingTransactionCancelHost), findsOneWidget);
      verifyNever(() => service.deactivateQuote(any()));
    });

    testWidgets('dismissing the sheet keeps the quote', (tester) async {
      await pumpDetail(tester);
      await openSheet(tester);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      expect(find.byType(CancelQuoteConfirmSheet), findsNothing);
      verifyNever(() => service.deactivateQuote(any()));
    });

    testWidgets('a 2xx answer closes the page and hands the quote reference back', (
      tester,
    ) async {
      await pumpDetail(tester);
      await openSheet(tester);

      await confirmInSheet(tester);
      await tester.pumpAndSettle();

      verify(() => service.deactivateQuote('order-7')).called(1);
      expect(find.byType(PendingTransactionCancelHost), findsNothing);
      expect(popped, isTrue);
      expect(popResult, 'order-7');
    });

    testWidgets('while the call runs the button spins and the page cannot be left', (
      tester,
    ) async {
      final answer = Completer<void>();
      when(() => service.deactivateQuote(any())).thenAnswer((_) => answer.future);
      await pumpDetail(tester);
      await openSheet(tester);

      await confirmInSheet(tester);

      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PendingTransactionCancelHost), findsOneWidget);
      expect(popped, isFalse);
      verify(() => service.deactivateQuote('order-7')).called(1);

      answer.complete();
      await tester.pumpAndSettle();
      expect(popResult, 'order-7');
    });

    // The answers of PUT /v1/realunit/buy/:id/deactivate as the service
    // throws them, and the sentence each one shows.
    final failures = <String, (Object, String)>{
      '409 already completed': (
        const ApiException(
          statusCode: 409,
          code: 'UNKNOWN',
          message: 'Transaction request is already completed',
        ),
        'Dieses Angebot kann nicht mehr storniert werden. Es wurde bereits bezahlt oder storniert.',
      ),
      '409 already deactivated': (
        const ApiException(
          statusCode: 409,
          code: 'UNKNOWN',
          message: 'Transaction request is already deactivated',
        ),
        'Dieses Angebot kann nicht mehr storniert werden. Es wurde bereits bezahlt oder storniert.',
      ),
      '400 not a REALU bank-buy quote': (
        const ApiException(statusCode: 400, code: 'UNKNOWN', message: 'Not a REALU bank-buy quote'),
        'Dieses Angebot kann in der App nicht storniert werden.',
      ),
      '404 not found': (
        const ApiException(statusCode: 404, code: 'UNKNOWN', message: 'Transaction request not found'),
        'Dieses Angebot wurde nicht gefunden.',
      ),
      'an exception without an API answer': (
        TimeoutException('no answer'),
        'Das Angebot konnte nicht storniert werden. Bitte versuchen Sie es erneut.',
      ),
    };

    test('every failure reason is covered and each reason has its own sentence', () {
      final reasons = failures.values
          .map((f) => PendingTransactionDetailCubit.failureReasonOf(f.$1))
          .toSet();
      expect(reasons, CancelQuoteFailureReason.values.toSet());
      // The two 409 answers share one reason and therefore one sentence.
      expect(
        failures.values.map((f) => f.$2).toSet(),
        hasLength(CancelQuoteFailureReason.values.length),
      );
    });

    for (final MapEntry(key: answer, value: (error, sentence)) in failures.entries) {
      testWidgets('$answer shows its sentence and keeps the page open', (tester) async {
        when(() => service.deactivateQuote(any())).thenAnswer((_) async => throw error);
        await pumpDetail(tester);
        await openSheet(tester);

        await confirmInSheet(tester);
        await tester.pumpAndSettle();

        expect(find.text(sentence), findsOneWidget);
        expect(find.byType(PendingTransactionCancelHost), findsOneWidget);
        expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isTrue);
        expect(popped, isFalse);
      });
    }
  });
}
