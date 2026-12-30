import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/account_sync.dart';
import 'package:realunit_wallet/setup/account_sync_listener.dart';

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

class _MockAccountSync extends Mock implements AccountSync {}

void main() {
  late _MockHomeBloc homeBloc;
  late _MockAccountSync accountSync;
  late StreamController<HomeState> states;

  final walletA = SoftwareViewWallet(1, 'A', '0x0000000000000000000000000000000000000001');
  final walletB = SoftwareViewWallet(2, 'B', '0x0000000000000000000000000000000000000002');

  setUpAll(() => registerFallbackValue(walletA));

  setUp(() {
    homeBloc = _MockHomeBloc();
    accountSync = _MockAccountSync();
    states = StreamController<HomeState>.broadcast();
    whenListen(homeBloc, states.stream, initialState: const HomeState(hasWallet: true));
  });

  tearDown(() => states.close());

  Future<void> pumpListener(WidgetTester tester) => tester.pumpWidget(
    BlocProvider<HomeBloc>.value(
      value: homeBloc,
      child: AccountSyncListener(accountSync: accountSync, child: const SizedBox.shrink()),
    ),
  );

  Future<void> emit(WidgetTester tester, HomeState state) async {
    states.add(state);
    await tester.pump();
  }

  testWidgets('a wallet that opens reaches AccountSync.onOpened', (tester) async {
    await pumpListener(tester);

    await emit(tester, HomeState(hasWallet: true, openWallet: walletA));

    verify(() => accountSync.onOpened(walletA)).called(1);
    verifyNever(() => accountSync.onSwitched(any()));
    verifyNever(() => accountSync.onClosed());
  });

  testWidgets('a wallet replaced by another reaches AccountSync.onSwitched', (tester) async {
    await pumpListener(tester);
    await emit(tester, HomeState(hasWallet: true, openWallet: walletA));

    await emit(tester, HomeState(hasWallet: true, openWallet: walletB));

    verify(() => accountSync.onSwitched(walletB)).called(1);
    verify(() => accountSync.onOpened(walletA)).called(1);
    verifyNever(() => accountSync.onClosed());
  });

  testWidgets('a wallet that closes reaches AccountSync.onClosed', (tester) async {
    await pumpListener(tester);
    await emit(tester, HomeState(hasWallet: true, openWallet: walletA));

    await emit(tester, const HomeState(hasWallet: true));

    verify(() => accountSync.onClosed()).called(1);
    verifyNever(() => accountSync.onSwitched(any()));
  });

  testWidgets('another state of the same open wallet reaches nothing', (tester) async {
    await pumpListener(tester);
    await emit(tester, HomeState(hasWallet: true, openWallet: walletA));

    await emit(tester, HomeState(hasWallet: true, openWallet: walletA, isLoadingWallet: true));

    verify(() => accountSync.onOpened(walletA)).called(1);
    verifyNever(() => accountSync.onSwitched(any()));
    verifyNever(() => accountSync.onClosed());
  });
}
