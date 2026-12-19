import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/screens/dashboard/cubits/pending_transaction_detail/pending_transaction_detail_cubit.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/cancel_quote_confirm_sheet.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/pending_transaction_detail_page.dart';

import '../../../helper/helper.dart';
import '../../../helper/pending_transaction_cancel_host.dart';

class _MockDetailCubit extends MockCubit<PendingTransactionDetailState>
    implements PendingTransactionDetailCubit {}

void main() {
  // This test does not commit a PNG; the regenerate workflow writes it.

  final buy = TransactionDto(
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

  final sell = TransactionDto(
    type: TransactionType.sell,
    inputAmount: 30,
    inputAsset: 'REALU',
    outputAmount: 2970,
    outputAsset: 'CHF',
    state: TransactionState.waitingForPayment,
    date: DateTime.utc(2026, 5, 20, 12),
    sourceAccount: 'CH9300762011623852957',
    targetAccount: '0x1111111111111111111111111111111111111111',
  );

  final buyWaitingForPayment = TransactionDto(
    uid: 'Q7B2K9',
    type: TransactionType.buy,
    inputAmount: 5000,
    inputAsset: 'CHF',
    outputAmount: 50,
    outputAsset: 'REALU',
    state: TransactionState.waitingForPayment,
    date: DateTime.utc(2026, 5, 15, 10),
    sourceAccount: 'CH9300762011623852957',
    targetAccount: '0x1111111111111111111111111111111111111111',
  );

  goldenTest(
    'pending transaction detail',
    fileName: 'pending_transaction_detail',
    constraints: phoneConstraints,
    pumpBeforeTest: (tester) async {
      await tester.pump();
      expect(find.text('Kauf'), findsOneWidget);
      expect(find.text('5000.00 CHF'), findsOneWidget);
      expect(find.text('In Bearbeitung'), findsOneWidget);
      expect(find.text('Betrag in REALU'), findsOneWidget);
      expect(find.text('ca. 50.00'), findsOneWidget);
      expect(find.text('CH9300762011623852957'), findsNothing);
      expect(find.text('IBAN'), findsNothing);
      expect(
        find.text('0x1111111111111111111111111111111111111111'),
        findsNothing,
      );
    },
    builder: () => wrapForGolden(
      PendingTransactionDetailPage(
        args: PendingTransactionDetailArgs(transaction: buy),
      ),
    ),
  );

  // This test does not commit a PNG; the regenerate workflow writes it.
  goldenTest(
    'pending sell transaction detail',
    fileName: 'pending_transaction_detail_sell',
    constraints: phoneConstraints,
    pumpBeforeTest: (tester) async {
      await tester.pump();
      expect(find.text('Verkauf'), findsOneWidget);
      expect(find.text('30.00 REALU'), findsOneWidget);
      expect(find.text('Warte auf REALU'), findsOneWidget);
      expect(find.text('Warte auf Zahlung'), findsNothing);
      expect(find.text('Auszahlung in CHF'), findsOneWidget);
      expect(find.text('ca. 2970.00'), findsOneWidget);
      expect(find.text('CH9300762011623852957'), findsNothing);
      expect(find.text('IBAN'), findsNothing);
      expect(
        find.text('0x1111111111111111111111111111111111111111'),
        findsNothing,
      );
      expect(find.text('Beleg'), findsNothing);
      expect(find.text('RealUnit-Verkauf'), findsNothing);
    },
    builder: () => wrapForGolden(
      PendingTransactionDetailPage(
        args: PendingTransactionDetailArgs(transaction: sell),
      ),
    ),
  );

  // This test does not commit a PNG; the regenerate workflow writes it.
  goldenTest(
    'pending buy transaction detail waiting for payment',
    fileName: 'pending_transaction_detail_waiting_for_payment',
    constraints: phoneConstraints,
    pumpBeforeTest: (tester) async {
      await tester.pump();
      expect(find.text('Kauf'), findsOneWidget);
      expect(find.text('5000.00 CHF'), findsOneWidget);
      expect(find.text('Warte auf Zahlung'), findsOneWidget);
      expect(find.text('Warte auf REALU'), findsNothing);
      expect(find.text('Betrag in REALU'), findsOneWidget);
      expect(find.text('ca. 50.00'), findsOneWidget);
      // The cancel action waits for the FEATURE_ENV wiring.
      expect(find.text('Angebot stornieren'), findsNothing);
    },
    builder: () => wrapForGolden(
      PendingTransactionDetailPage(
        args: PendingTransactionDetailArgs(transaction: buyWaitingForPayment),
      ),
    ),
  );

  // The baselines below show the cancel action, its confirm sheet and its
  // messages in PendingTransactionCancelHost: no page mounts the action until
  // the FEATURE_ENV wiring of AppFeature.cancelBuyQuote.
  late _MockDetailCubit detailCubit;

  setUp(() {
    detailCubit = _MockDetailCubit();
    when(() => detailCubit.state).thenReturn(const PendingTransactionDetailInitial());
  });

  Widget cancelHost() => BlocProvider<PendingTransactionDetailCubit>.value(
    value: detailCubit,
    child: PendingTransactionCancelHost(
      quoteId: buyWaitingForPayment.quoteReference!,
    ),
  );

  // This test does not commit a PNG; the regenerate workflow writes it.
  goldenTest(
    'cancel quote confirm sheet over the cancel action',
    fileName: 'pending_transaction_detail_cancel_confirm_sheet',
    constraints: phoneConstraints,
    pumpBeforeTest: (tester) async {
      await tester.pump();
      await tester.tap(find.text('Angebot stornieren'));
      await tester.pumpAndSettle();
      expect(find.byType(CancelQuoteConfirmSheet), findsOneWidget);
      expect(find.text('Dieses ausstehende Kaufangebot stornieren?'), findsOneWidget);
      expect(find.text('Angebot behalten'), findsOneWidget);
    },
    builder: () => wrapForGolden(cancelHost()),
  );

  // This test does not commit a PNG; the regenerate workflow writes it.
  goldenTest(
    'pending buy transaction detail while the quote is being cancelled',
    fileName: 'pending_transaction_detail_cancelling',
    constraints: phoneConstraints,
    // The loading button hosts a CupertinoActivityIndicator; freeze it on the
    // first frame instead of letting pumpAndSettle time out.
    pumpBeforeTest: pumpOnce,
    builder: () {
      when(() => detailCubit.state).thenReturn(const PendingTransactionDetailLoading());
      return wrapForGolden(cancelHost());
    },
  );

  // One baseline per failure sentence. `unknown` is the fallback for every
  // answer without a known refusal (network, timeout, other status).
  const failures = <(CancelQuoteFailureReason, String, String, String)>[
    (
      CancelQuoteFailureReason.unknown,
      'pending buy transaction detail when the quote could not be cancelled',
      'pending_transaction_detail_cancel_failed',
      'Das Angebot konnte nicht storniert werden. Bitte versuchen Sie es erneut.',
    ),
    (
      CancelQuoteFailureReason.alreadyPaid,
      'pending buy transaction detail when the quote is already paid',
      'pending_transaction_detail_cancel_already_paid',
      'Dieses Angebot ist bereits bezahlt und kann nicht mehr storniert werden.',
    ),
    (
      CancelQuoteFailureReason.alreadyCancelled,
      'pending buy transaction detail when the quote is already cancelled',
      'pending_transaction_detail_cancel_already_cancelled',
      'Dieses Angebot wurde bereits storniert.',
    ),
    (
      CancelQuoteFailureReason.notEligible,
      'pending buy transaction detail when the quote cannot be cancelled in the app',
      'pending_transaction_detail_cancel_not_eligible',
      'Dieses Angebot kann in der App nicht storniert werden.',
    ),
    (
      CancelQuoteFailureReason.notFound,
      'pending buy transaction detail when the quote is not found',
      'pending_transaction_detail_cancel_not_found',
      'Dieses Angebot wurde nicht gefunden.',
    ),
  ];

  for (final (reason, description, fileName, sentence) in failures) {
    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      description,
      fileName: fileName,
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pump(); // deliver the whenListen emission to the listener
        await tester.pumpAndSettle(); // run the SnackBar entrance to completion
        expect(find.text(sentence), findsOneWidget);
      },
      builder: () {
        whenListen(
          detailCubit,
          Stream<PendingTransactionDetailState>.value(
            PendingTransactionDetailFailure(reason: reason),
          ),
          initialState: const PendingTransactionDetailInitial(),
        );
        return wrapForGolden(cancelHost());
      },
    );
  }
}
