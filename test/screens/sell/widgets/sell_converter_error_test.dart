import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/models/balance.dart';
import 'package:realunit_wallet/packages/repository/supported_fiat_repository.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_brokerbot_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/brokerbot/dfx_sell_shares_dto.dart';
import 'package:realunit_wallet/packages/utils/default_assets.dart';
import 'package:realunit_wallet/packages/utils/fiat_amount.dart';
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

class _MockDfxBrokerbotService extends Mock implements DfxBrokerbotService {}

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

  group('unreadable you-receive amount', () {
    final notice = find.byKey(const Key('sell-invalid-amount-format'));

    for (final text in ['1.000,000', '1.000.50', '1.50.', "1'00", '3,5,7']) {
      testWidgets('"$text" shows the notice with the accepted form', (tester) async {
        when(() => fiatRepo.getSellable()).thenAnswer((_) async => const [Currency.chf]);
        when(() => converterCubit.state).thenReturn(SellConverterState(fiatText: text));

        await tester.pumpApp(host());
        await tester.pumpAndSettle();

        expect(notice, findsOneWidget);
        expect(find.text(S.current.invalidAmountFormatTitle), findsOneWidget);
        expect(find.text(S.current.invalidAmountFormatDescription), findsOneWidget);
      });
    }

    for (final text in ['', '1.000', '1,000', "1'000.50", '1.000,50', '1,000.50', '300,75', '105.']) {
      testWidgets('"$text" shows no notice', (tester) async {
        when(() => fiatRepo.getSellable()).thenAnswer((_) async => const [Currency.chf]);
        when(() => converterCubit.state).thenReturn(SellConverterState(fiatText: text));

        await tester.pumpApp(host());
        await tester.pumpAndSettle();

        expect(notice, findsNothing);
      });
    }

    testWidgets('with the real cubit, pasting, correcting and typing agree', (tester) async {
      when(() => fiatRepo.getSellable()).thenAnswer((_) async => const [Currency.chf]);
      final brokerbot = _MockDfxBrokerbotService();
      // The real service reads the text with the same parser and rejects
      // what it cannot read.
      when(() => brokerbot.getSellShares(any(), any())).thenAnswer((invocation) async {
        final amount = tryParseFiatAmount(invocation.positionalArguments[0] as String);
        if (amount == null || amount <= 0) throw Exception('SellShares: amount is not valid');
        return BrokerbotSellSharesDto(
          shares: amount ~/ 1.43,
          targetAmount: amount,
          pricePerShare: 1.43,
          currency: 'CHF',
        );
      });
      final cubit = SellConverterCubit(brokerbot);
      addTearDown(cubit.close);
      final sharesController = TextEditingController();
      final fiatController = TextEditingController();
      addTearDown(sharesController.dispose);
      addTearDown(fiatController.dispose);

      await tester.pumpApp(
        MultiBlocProvider(
          providers: [
            BlocProvider<SellConverterCubit>.value(value: cubit),
            BlocProvider<SellBalanceCubit>.value(value: balanceCubit),
          ],
          child: Scaffold(
            body: SellConverter(
              amountController: sharesController,
              resultController: fiatController,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final fiatField = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.controller == fiatController,
      );

      Future<void> enter(String text) async {
        await tester.enterText(fiatField, text);
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump();
      }

      await enter('1.000,000');
      expect(notice, findsOneWidget);
      expect(fiatController.text, '1.000,000');
      expect(cubit.state.sharesText, '', reason: 'No share count may stay for an unreadable amount');

      await enter('1.000,00');
      expect(notice, findsNothing);
      expect(cubit.state.sharesText, '${1000 ~/ 1.43}');

      await enter('');
      for (final prefix in ['1', '1.', '1.0', '1.00', '1.000', '1.000,', '1.000,5', '1.000,50']) {
        await enter(prefix);
        expect(notice, findsNothing, reason: 'Typing "$prefix"');
        expect(fiatController.text, prefix);
      }
      expect(cubit.state.sharesText, '${1000.5 ~/ 1.43}');
    });
  });
}
