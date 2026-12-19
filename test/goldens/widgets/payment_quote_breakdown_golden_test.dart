import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/styles/language.dart';
import 'package:realunit_wallet/widgets/payment_quote_breakdown.dart';

import '../../helper/helper.dart';

// The breakdown is rendered from the widget itself: no page mounts it until the
// pull request that wires FEATURE_ENV shows it on the payment detail page.
// This test does not commit a PNG; the regenerate workflow writes it.
void main() {
  late MockSettingsBloc settingsBloc;

  // 3 whole shares sold for a bill of 2.00 CHF at 1.20 CHF per share.
  const quote = PayQuoteDto(
    merchantName: 'Café Zürich',
    billChf: 2,
    shares: 3,
    proceedsChf: 3.6,
    feeChf: 0.05,
    feeRealu: 0.05 / 1.2,
  );

  const noMerchant = PayQuoteDto(
    merchantName: null,
    billChf: 2,
    shares: 3,
    proceedsChf: 3.6,
    feeChf: 0.05,
    feeRealu: 0.05 / 1.2,
  );

  const noFee = PayQuoteDto(
    merchantName: 'Café Zürich',
    billChf: 2,
    shares: 3,
    proceedsChf: 3.6,
    feeChf: null,
    feeRealu: null,
  );

  // The euro figures of the confirmation at a rate of 1.07 EUR per CHF.
  const eur = PayQuoteDto(
    merchantName: 'Café Zürich',
    billChf: 2,
    shares: 3,
    proceedsChf: 3.6,
    feeChf: 0.05,
    feeRealu: 0.05 / 1.2,
    billEur: 2.14,
    feeEur: 0.0535,
    roundingEur: 1.6585,
    totalEur: 3.852,
  );

  setUp(() {
    settingsBloc = MockSettingsBloc();
    when(() => settingsBloc.state).thenReturn(const SettingsState(language: Language.de));
  });

  Widget breakdown(PayQuoteDto dto, {SettingsState? state}) {
    if (state != null) when(() => settingsBloc.state).thenReturn(state);
    return wrapForGolden(
      BlocProvider<SettingsBloc>.value(
        value: settingsBloc,
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: PaymentQuoteBreakdown(breakdown: dto),
          ),
        ),
      ),
    );
  }

  group('$PaymentQuoteBreakdown', () {
    goldenTest(
      'pay quote breakdown with recipient and fee',
      fileName: 'payment_quote_breakdown',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Empfänger'), findsOneWidget);
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('1.66666667 REALU'), findsOneWidget);
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('0.04166667 REALU'), findsOneWidget);
        expect(find.text('0.05 CHF'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.29166667 REALU'), findsOneWidget);
        expect(find.text('1.55 CHF'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.00 REALU'), findsOneWidget);
        expect(find.text('3.60 CHF'), findsOneWidget);
      },
      builder: () => breakdown(quote),
    );

    goldenTest(
      'pay quote breakdown with hidden amounts',
      fileName: 'payment_quote_breakdown_hidden',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('***.**'), findsNWidgets(8));
        expect(find.text('2.00 CHF'), findsNothing);
        expect(find.text('3.00 REALU'), findsNothing);
      },
      builder: () => breakdown(
        quote,
        state: const SettingsState(language: Language.de, hideAmounts: true),
      ),
    );

    goldenTest(
      'pay quote breakdown without a recipient',
      fileName: 'payment_quote_breakdown_no_merchant',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Empfänger'), findsNothing);
        expect(find.text('Café Zürich'), findsNothing);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
      },
      builder: () => breakdown(noMerchant),
    );

    goldenTest(
      'pay quote breakdown without a fee',
      fileName: 'payment_quote_breakdown_no_fee',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsNothing);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.33333333 REALU'), findsOneWidget);
        expect(find.text('1.60 CHF'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.60 CHF'), findsOneWidget);
      },
      builder: () => breakdown(noFee),
    );

    // With euro chosen, the euro figures the confirmation stored replace the francs; the bill
    // the till asked for stays in francs with its euro value below.
    goldenTest(
      'pay quote breakdown in euro',
      fileName: 'payment_quote_breakdown_eur',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('2.14 EUR'), findsOneWidget);
        expect(find.text('0.05 EUR'), findsOneWidget);
        expect(find.text('1.66 EUR'), findsOneWidget);
        expect(find.text('3.85 EUR'), findsOneWidget);
        expect(find.text('0.05 CHF'), findsNothing);
        expect(find.text('3.60 CHF'), findsNothing);
      },
      builder: () => breakdown(
        eur,
        state: const SettingsState(language: Language.de, currency: Currency.eur),
      ),
    );
  });
}
