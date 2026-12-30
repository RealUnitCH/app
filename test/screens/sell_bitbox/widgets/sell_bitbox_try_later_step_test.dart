import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/screens/sell_bitbox/cubit/sell_bitbox_cubit.dart';
import 'package:realunit_wallet/screens/sell_bitbox/widgets/sell_bitbox_try_later_step.dart';

import '../../../helper/helper.dart';

class _MockSellBitboxCubit extends MockCubit<SellBitboxState> implements SellBitboxCubit {}

void main() {
  late _MockSellBitboxCubit cubit;

  setUp(() {
    cubit = _MockSellBitboxCubit();
    when(() => cubit.state).thenReturn(SellBitboxTryLater());
    when(() => cubit.retryLater()).thenAnswer((_) async {});
  });

  Future<void> pump(WidgetTester tester) => tester.pumpApp(
    BlocProvider<SellBitboxCubit>.value(
      value: cubit,
      child: const SellBitboxTryLaterStep(),
    ),
  );

  testWidgets('tells the seller to try again later, not a plain error', (tester) async {
    await pump(tester);

    expect(find.text('Earlier sale in progress'), findsOneWidget);
    expect(
      find.text('An earlier sale is still being processed. Please try again in a few minutes.'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });

  testWidgets('the retry button retries through the cubit', (tester) async {
    await pump(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
    await tester.pump();

    verify(() => cubit.retryLater()).called(1);
  });
}
