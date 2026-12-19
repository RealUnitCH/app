import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/repository/supported_fiat_repository.dart';
import 'package:realunit_wallet/screens/buy/cubits/buy_converter/buy_converter_cubit.dart';
import 'package:realunit_wallet/screens/buy/widgets/payment_converter.dart';
import 'package:realunit_wallet/styles/currency.dart';

import '../../../helper/helper.dart';

class _MockBuyConverterCubit extends MockCubit<BuyConverterState>
    implements BuyConverterCubit {}

class _MockSupportedFiatRepository extends Mock implements SupportedFiatRepository {}

void main() {
  late _MockSupportedFiatRepository fiatRepo;
  late _MockBuyConverterCubit converterCubit;

  setUp(() {
    fiatRepo = _MockSupportedFiatRepository();
    converterCubit = _MockBuyConverterCubit();
    when(() => converterCubit.state).thenReturn(const BuyConverterState());

    final getIt = GetIt.instance;
    if (getIt.isRegistered<SupportedFiatRepository>()) {
      getIt.unregister<SupportedFiatRepository>();
    }
    getIt.registerSingleton<SupportedFiatRepository>(fiatRepo);
  });

  setUpAll(() => registerFallbackValue(Currency.chf));

  tearDown(() async => GetIt.instance.reset());

  Widget host() => BlocProvider<BuyConverterCubit>.value(
        value: converterCubit,
        child: Scaffold(
          body: PaymentConverter(
            amountController: TextEditingController(),
            resultController: TextEditingController(),
          ),
        ),
      );

  testWidgets(
    'when getBuyable fails the picker is disabled and a SnackBar is shown',
    (tester) async {
      when(() => fiatRepo.getBuyable())
          .thenAnswer((_) async => Future.error(Exception('API down')));

      await tester.pumpApp(host());
      // Drives the failed Future + post-frame SnackBar.
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('buy-currency-picker-disabled')),
        findsOneWidget,
        reason: 'picker must switch to its disabled key on load failure',
      );
      expect(find.byKey(const Key('buy-currency-picker')), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    },
  );

  testWidgets('a load failure after the converter is gone changes nothing', (tester) async {
    final buyable = Completer<List<Currency>>();
    when(() => fiatRepo.getBuyable()).thenAnswer((_) => buyable.future);

    await tester.pumpApp(host());
    await tester.pumpApp(const Scaffold(body: SizedBox()));
    buyable.completeError(Exception('API down'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('the failure SnackBar is dropped when the converter leaves before it shows', (
    tester,
  ) async {
    final buyable = Completer<List<Currency>>();
    when(() => fiatRepo.getBuyable()).thenAnswer((_) => buyable.future);

    await tester.pumpApp(host());
    buyable.completeError(Exception('API down'));
    // The failure is handled while the converter is still there; the frame
    // that removes it runs the deferred SnackBar callback afterwards.
    await tester.pumpApp(const Scaffold(body: SizedBox()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'on success the picker is enabled (no SnackBar, no disabled key)',
    (tester) async {
      when(() => fiatRepo.getBuyable())
          .thenAnswer((_) async => const [Currency.chf, Currency.eur]);

      await tester.pumpApp(host());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('buy-currency-picker')), findsOneWidget);
      expect(find.byKey(const Key('buy-currency-picker-disabled')), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  group('currency picker', () {
    setUp(() {
      when(() => fiatRepo.getBuyable()).thenAnswer((_) async => const [Currency.chf, Currency.eur]);
      when(() => converterCubit.onCurrencyChanged(any())).thenAnswer((_) async {});
    });

    Future<void> openPicker(WidgetTester tester) async {
      await tester.pumpApp(host());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('buy-currency-picker')));
      await tester.pumpAndSettle();
    }

    testWidgets('choosing another currency switches the converter to it', (tester) async {
      await openPicker(tester);

      await tester.tap(find.text(Currency.eur.code).last);
      await tester.pumpAndSettle();

      verify(() => converterCubit.onCurrencyChanged(Currency.eur)).called(1);
    });

    testWidgets('choosing the current currency changes nothing', (tester) async {
      await openPicker(tester);

      await tester.tap(find.text(Currency.chf.code).last);
      await tester.pumpAndSettle();

      verifyNever(() => converterCubit.onCurrencyChanged(any()));
    });
  });
}
