import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/styles/language.dart';
import 'package:realunit_wallet/styles/themes.dart';
import 'package:realunit_wallet/widgets/payment_quote_breakdown.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState> implements SettingsBloc {}

PayQuoteDto _quote({
  String? merchantName = 'Café Zürich',
  double? feeChf = 0.05,
  double? feeRealu = 0.05 / 1.2,
  bool withEur = false,
}) => PayQuoteDto(
  merchantName: merchantName,
  billChf: 2,
  shares: 3,
  proceedsChf: 3.6,
  feeChf: feeChf,
  feeRealu: feeRealu,
  billEur: withEur ? 2.14 : null,
  feeEur: withEur ? 0.0535 : null,
  roundingEur: withEur ? 1.6050000000000002 : null,
  totalEur: withEur ? 3.852 : null,
);

void main() {
  late _MockSettingsBloc settings;

  void useSettings(SettingsState state) {
    when(() => settings.state).thenReturn(state);
    whenListen(settings, const Stream<SettingsState>.empty(), initialState: state);
  }

  setUp(() {
    settings = _MockSettingsBloc();
    useSettings(const SettingsState(language: Language.de));
  });

  Future<void> pumpBreakdown(WidgetTester tester, PayQuoteDto quote) {
    return tester.pumpWidget(
      MaterialApp(
        theme: realUnitTheme,
        locale: const Locale('de'),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: S.delegate.supportedLocales,
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(body: PaymentQuoteBreakdown(breakdown: quote)),
        ),
      ),
    );
  }

  testWidgets('shows the recipient and the quote figures', (tester) async {
    await pumpBreakdown(tester, _quote());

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
  });

  testWidgets('masks every figure when amounts are hidden', (tester) async {
    useSettings(const SettingsState(language: Language.de, hideAmounts: true));

    await pumpBreakdown(tester, _quote());

    expect(find.text('Empfänger'), findsOneWidget);
    expect(find.text('Café Zürich'), findsOneWidget);
    expect(find.text('Geforderter Betrag'), findsOneWidget);
    expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
    expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
    expect(find.text('Total'), findsOneWidget);
    expect(find.text('1.66666667 REALU'), findsNothing);
    expect(find.text('2.00 CHF'), findsNothing);
    expect(find.text('0.04166667 REALU'), findsNothing);
    expect(find.text('0.05 CHF'), findsNothing);
    expect(find.text('1.29166667 REALU'), findsNothing);
    expect(find.text('1.55 CHF'), findsNothing);
    expect(find.text('3.00 REALU'), findsNothing);
    expect(find.text('3.60 CHF'), findsNothing);
    expect(find.text('***.**'), findsNWidgets(8));
  });

  testWidgets('a zero fee the confirmation showed keeps its fee row', (tester) async {
    await pumpBreakdown(tester, _quote(feeChf: 0, feeRealu: 0));

    expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
    expect(find.text('0.00 CHF'), findsOneWidget);
  });

  testWidgets('a quote without a fee shows no fee row', (tester) async {
    await pumpBreakdown(tester, _quote(feeChf: null, feeRealu: null));

    expect(find.text('Geforderter Betrag'), findsOneWidget);
    expect(find.text('Ethereum Transaction Fee'), findsNothing);
  });

  testWidgets('a quote without a recipient name shows no recipient', (tester) async {
    await pumpBreakdown(tester, _quote(merchantName: '   '));

    expect(find.text('Empfänger'), findsNothing);
    expect(find.text('Geforderter Betrag'), findsOneWidget);
  });

  testWidgets('with euro chosen the stored euro figures replace the francs', (tester) async {
    useSettings(const SettingsState(language: Language.de, currency: Currency.eur));

    await pumpBreakdown(tester, _quote(withEur: true));

    // The bill the till asked for stays in francs, with its euro value below.
    expect(find.text('2.00 CHF'), findsOneWidget);
    expect(find.text('2.14 EUR'), findsOneWidget);
    expect(find.text('0.05 EUR'), findsOneWidget);
    expect(find.text('1.61 EUR'), findsOneWidget);
    expect(find.text('3.85 EUR'), findsOneWidget);
    expect(find.text('0.05 CHF'), findsNothing);
    expect(find.text('3.60 CHF'), findsNothing);
  });

  testWidgets('with euro chosen an older quote without euro figures stays in francs', (
    tester,
  ) async {
    useSettings(const SettingsState(language: Language.de, currency: Currency.eur));

    await pumpBreakdown(tester, _quote());

    expect(find.text('2.00 CHF'), findsOneWidget);
    expect(find.text('0.05 CHF'), findsOneWidget);
    expect(find.text('3.60 CHF'), findsOneWidget);
    expect(find.textContaining('EUR'), findsNothing);
  });
}
