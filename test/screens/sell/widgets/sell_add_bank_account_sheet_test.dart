import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/screens/sell/cubits/sell_bank_accounts/sell_bank_accounts_cubit.dart';
import 'package:realunit_wallet/screens/sell/widgets/sell_add_bank_account_sheet.dart';

import '../../../helper/helper.dart';

class _MockSellBankAccountsCubit extends MockCubit<SellBankAccountsState>
    implements SellBankAccountsCubit {}

void main() {
  late _MockSellBankAccountsCubit accountsCubit;

  setUp(() {
    accountsCubit = _MockSellBankAccountsCubit();
    whenListen(
      accountsCubit,
      const Stream<SellBankAccountsState>.empty(),
      initialState: const SellBankAccountsSuccess([]),
    );
    when(
      () => accountsCubit.add(iban: any(named: 'iban'), label: any(named: 'label')),
    ).thenAnswer((_) async {});
  });

  Future<void> pumpSheet(WidgetTester tester) => tester.pumpApp(
    BlocProvider<SellBankAccountsCubit>.value(
      value: accountsCubit,
      child: const Scaffold(body: SellAddBankAccountSheet()),
    ),
  );

  Finder field(int index) => find.byType(TextFormField).at(index);

  Future<void> tapNext(WidgetTester tester) async {
    await tester.tap(find.text(S.current.next));
    await tester.pump();
  }

  testWidgets('a valid IBAN with a label adds the account with both', (tester) async {
    await pumpSheet(tester);

    await tester.enterText(field(0), 'CH9300762011623852957');
    await tester.enterText(field(1), 'Raiffeisen');
    await tapNext(tester);

    final iban = verify(
      () => accountsCubit.add(iban: captureAny(named: 'iban'), label: 'Raiffeisen'),
    ).captured.single as String;
    expect(iban.replaceAll(' ', ''), 'CH9300762011623852957');
  });

  testWidgets('without a label the account is added with no label', (tester) async {
    await pumpSheet(tester);

    await tester.enterText(field(0), 'CH9300762011623852957');
    await tapNext(tester);

    verify(() => accountsCubit.add(iban: any(named: 'iban'), label: null)).called(1);
  });

  testWidgets('an invalid IBAN shows the error and adds nothing', (tester) async {
    await pumpSheet(tester);

    await tester.enterText(field(0), 'CH12');
    await tapNext(tester);

    expect(find.text(S.current.ibanInvalid), findsOneWidget);
    verifyNever(() => accountsCubit.add(iban: any(named: 'iban'), label: any(named: 'label')));
  });
}
