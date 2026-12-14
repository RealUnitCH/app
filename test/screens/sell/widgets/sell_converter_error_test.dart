import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/models/balance.dart';
import 'package:realunit_wallet/packages/repository/supported_fiat_repository.dart';
import 'package:realunit_wallet/packages/utils/default_assets.dart';
import 'package:realunit_wallet/screens/sell/cubits/sell_balance/sell_balance_cubit.dart';
import 'package:realunit_wallet/screens/sell/cubits/sell_converter/sell_converter_cubit.dart';
import 'package:realunit_wallet/screens/sell/widgets/sell_converter.dart';
import 'package:realunit_wallet/styles/currency.dart';

import '../../../helper/helper.dart';

class _MockSellConverterCubit extends MockCubit<SellConverterState>
    implements SellConverterCubit {}

class _MockSellBalanceCubit extends MockCubit<Balance>
    implements SellBalanceCubit {}

class _MockSupportedFiatRepository extends Mock implements SupportedFiatRepository {}

Balance _emptyBalance() => Balance(
      chainId: realUnitAsset.chainId,
      contractAddress: realUnitAsset.address,
      walletAddress: '0x0000000000000000000000000000000000000000',
      balance: BigInt.zero,
      asset: realUnitAsset,
    );

void main() {
  late _MockSupportedFiatRepository fiatRepo;
  late _MockSellConverterCubit converterCubit;
  late _MockSellBalanceCubit balanceCubit;

  setUp(() {
    fiatRepo = _MockSupportedFiatRepository();
    converterCubit = _MockSellConverterCubit();
    balanceCubit = _MockSellBalanceCubit();
    when(() => converterCubit.state).thenReturn(const SellConverterState());
    when(() => balanceCubit.state).thenReturn(_emptyBalance());

    final getIt = GetIt.instance;
    if (getIt.isRegistered<SupportedFiatRepository>()) {
      getIt.unregister<SupportedFiatRepository>();
    }
    getIt.registerSingleton<SupportedFiatRepository>(fiatRepo);
  });

  setUpAll(() => registerFallbackValue(Currency.chf));

  tearDown(() async => GetIt.instance.reset());

  Widget host() => MultiBlocProvider(
        providers: [
          BlocProvider<SellConverterCubit>.value(value: converterCubit),
          BlocProvider<SellBalanceCubit>.value(value: balanceCubit),
        ],
        child: Scaffold(
          body: SellConverter(
            amountController: TextEditingController(),
            resultController: TextEditingController(),
          ),
        ),
      );

  testWidgets(
    'when getSellable fails the picker is disabled and a SnackBar is shown',
    (tester) async {
      when(() => fiatRepo.getSellable())
          .thenAnswer((_) async => Future.error(Exception('API down')));

      await tester.pumpApp(host());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sell-currency-picker-disabled')), findsOneWidget);
      expect(find.byKey(const Key('sell-currency-picker')), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    },
  );

  testWidgets(
    'on success the picker is enabled (no SnackBar, no disabled key)',
    (tester) async {
      when(() => fiatRepo.getSellable())
          .thenAnswer((_) async => const [Currency.chf]);

      await tester.pumpApp(host());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sell-currency-picker')), findsOneWidget);
      expect(find.byKey(const Key('sell-currency-picker-disabled')), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'the you-receive field keeps Swiss apostrophe grouping as typed, like the buy field',
    (tester) async {
      when(() => fiatRepo.getSellable()).thenAnswer((_) async => const [Currency.chf]);
      when(() => converterCubit.onFiatChanged(any())).thenAnswer((_) async {});

      final fiatController = TextEditingController();
      addTearDown(fiatController.dispose);

      await tester.pumpApp(
        MultiBlocProvider(
          providers: [
            BlocProvider<SellConverterCubit>.value(value: converterCubit),
            BlocProvider<SellBalanceCubit>.value(value: balanceCubit),
          ],
          child: Scaffold(
            body: SellConverter(
              amountController: TextEditingController(),
              resultController: fiatController,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fiatField = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.controller == fiatController,
      );
      await tester.enterText(fiatField, "1'000.50");
      await tester.pump();

      expect(fiatController.text, "1'000.50");
      verify(() => converterCubit.onFiatChanged("1'000.50")).called(1);
    },
  );
}
