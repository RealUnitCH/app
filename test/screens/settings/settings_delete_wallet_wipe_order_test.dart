import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_summary_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/settings/settings_page.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';

import '../../helper/helper.dart';

class _MockPinAuthCubit extends MockCubit<PinAuthState> implements PinAuthCubit {}

class _MockWalletWipeService extends Mock implements WalletWipeService {}

Finder _confirmCheckbox() => find
    .descendant(
      of: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.identifier == 'wallet-logout-confirm-checkbox',
      ),
      matching: find.byType(GestureDetector),
    )
    .first;

// "Delete wallet" in the settings deletes the wallet before its PIN, so a
// deletion that stops part-way never leaves a wallet that a new PIN would open.
void main() {
  late List<String> calls;
  late MockSettingsBloc settingsBloc;
  late MockHomeBloc homeBloc;
  late _MockPinAuthCubit pinAuthCubit;
  late MockWalletService walletService;

  setUpAll(() => registerFallbackValue(const DeleteCurrentWalletEvent()));

  setUp(() async {
    await GetIt.instance.reset();
    calls = <String>[];

    settingsBloc = MockSettingsBloc();
    when(() => settingsBloc.state).thenReturn(const SettingsState());
    GetIt.instance.registerSingleton<SettingsBloc>(settingsBloc);

    final referral = MockRealUnitReferralService();
    when(() => referral.getSummary()).thenAnswer(
      (_) async => const ReferralSummaryDto(
        eligible: false,
        termsAccepted: false,
        openCount: 0,
        creditedCount: 0,
        realuSum: 0,
        chfSum: 0,
      ),
    );
    GetIt.instance.registerSingleton<RealUnitReferralService>(referral);

    final wipeService = _MockWalletWipeService();
    when(
      () => wipeService.wipe(hardwareWalletEntries: any(named: 'hardwareWalletEntries')),
    ).thenAnswer((invocation) async {
      final entries = invocation.namedArguments[#hardwareWalletEntries] as bool;
      calls.add(entries ? 'wipe(entries)' : 'wipe');
    });
    GetIt.instance.registerSingleton<WalletWipeService>(wipeService);

    walletService = MockWalletService();
    when(() => walletService.listWallets()).thenAnswer((_) async => []);
    when(() => walletService.hasOtherWallet()).thenAnswer((_) async => false);
    GetIt.instance.registerSingleton<WalletService>(walletService);

    final wallet = MockSoftwareWallet();
    when(() => wallet.walletType).thenReturn(WalletType.software);
    when(() => wallet.id).thenReturn(1);
    homeBloc = MockHomeBloc();
    when(() => homeBloc.state).thenReturn(HomeState(hasWallet: true, openWallet: wallet));

    pinAuthCubit = _MockPinAuthCubit();
    when(() => pinAuthCubit.state).thenReturn(
      const PinAuthState(isPinSetup: true, isPinVerified: true),
    );
    when(() => pinAuthCubit.reset()).thenAnswer((_) async => calls.add('resetPin'));
  });

  tearDown(() => GetIt.instance.reset());

  Future<void> pumpSettings(WidgetTester tester, {bool hardwareWalletEntries = false}) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => SettingsPage(
            unavailablePollInterval: Duration.zero,
            hardwareWalletEntries: hardwareWalletEntries,
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HomeBloc>.value(value: homeBloc),
          BlocProvider<PinAuthCubit>.value(value: pinAuthCubit),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: S.delegate.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openDeleteSheet(WidgetTester tester) async {
    final tile = find.text(S.current.settingsDeleteWallet);
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  /// [whileOpen] runs while the user still reads the confirmation.
  Future<void> confirmDelete(WidgetTester tester, {void Function()? whileOpen}) async {
    await openDeleteSheet(tester);
    whileOpen?.call();
    await tester.tap(_confirmCheckbox());
    await tester.pump();
    await tester.tap(find.text(S.current.reset));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  testWidgets('Delete wallet deletes the wallet before the PIN', (tester) async {
    await pumpSettings(tester);
    await confirmDelete(tester);

    expect(calls, ['wipe', 'resetPin']);
    verify(() => homeBloc.add(const DeleteCurrentWalletEvent())).called(1);
  });

  // `hasOtherWallet` answers for the stored rows. A leftover BitBox row beside
  // the software wallet has the shape of a kept BitBox (true); a leftover
  // software row never counts (false, see the WalletService tests).
  group('without the hidden entries (every build today)', () {
    for (final (name, other) in [
      ('a leftover software row', false),
      ('a leftover BitBox row', true),
    ]) {
      testWidgets('$name: deletes everything and the PIN, as before the feature', (tester) async {
        when(() => walletService.hasOtherWallet()).thenAnswer((_) async => other);
        await pumpSettings(tester);
        await confirmDelete(tester);

        expect(calls, ['wipe', 'resetPin']);
        verifyNever(() => walletService.hasOtherWallet());
        verify(() => homeBloc.add(const DeleteCurrentWalletEvent())).called(1);
      });
    }
  });

  group('with the hidden entries', () {
    testWidgets('a leftover software row: deletes everything and the PIN', (tester) async {
      when(() => walletService.hasOtherWallet()).thenAnswer((_) async => false);
      await pumpSettings(tester, hardwareWalletEntries: true);
      await confirmDelete(tester);

      expect(calls, ['wipe(entries)', 'resetPin']);
      verify(
        () => homeBloc.add(const DeleteCurrentWalletEvent(hardwareWalletEntries: true)),
      ).called(1);
    });

    testWidgets('a BitBox beside the wallet: only the current wallet goes, the PIN stays', (
      tester,
    ) async {
      when(() => walletService.hasOtherWallet()).thenAnswer((_) async => true);
      await pumpSettings(tester, hardwareWalletEntries: true);
      await confirmDelete(tester);

      expect(calls, isEmpty);
      verify(
        () => homeBloc.add(
          const DeleteCurrentWalletEvent(hardwareWalletEntries: true, walletId: 1),
        ),
      ).called(1);
      expect(find.text(S.current.settingsDeleteWalletFailed), findsNothing);
    });

    testWidgets('stored wallets that cannot be read: deletes nothing and says so', (
      tester,
    ) async {
      when(() => walletService.hasOtherWallet()).thenThrow(StateError('disk error'));
      await pumpSettings(tester, hardwareWalletEntries: true);
      await confirmDelete(tester);

      expect(calls, isEmpty);
      verifyNever(() => homeBloc.add(any()));
      expect(find.text(S.current.settingsDeleteWalletFailed), findsOneWidget);
    });

    // An earlier delete can finish while the sheet is open: the wallet that
    // stayed is the only one then, and the confirmation was not for it.
    testWidgets('another wallet opened meanwhile: deletes nothing and says so', (tester) async {
      final other = MockSoftwareWallet();
      when(() => other.walletType).thenReturn(WalletType.software);
      when(() => other.id).thenReturn(2);
      await pumpSettings(tester, hardwareWalletEntries: true);
      await confirmDelete(
        tester,
        whileOpen: () => when(
          () => homeBloc.state,
        ).thenReturn(HomeState(hasWallet: true, openWallet: other)),
      );

      expect(calls, isEmpty);
      verifyNever(() => homeBloc.add(any()));
      expect(find.text(S.current.settingsDeleteWalletFailed), findsOneWidget);
    });

    testWidgets('a delete still running: a second one does nothing', (tester) async {
      await pumpSettings(tester, hardwareWalletEntries: true);
      final running = homeBloc.state.copyWith(isLoadingWallet: true);
      await confirmDelete(
        tester,
        whileOpen: () => when(() => homeBloc.state).thenReturn(running),
      );

      expect(calls, isEmpty);
      verifyNever(() => homeBloc.add(any()));
    });

    for (final (name, fails) in [
      ('a failed delete of one of two wallets says so', true),
      ('a finished delete of one of two wallets says nothing', false),
    ]) {
      testWidgets(name, (tester) async {
        when(() => walletService.hasOtherWallet()).thenAnswer((_) async => true);
        when(() => homeBloc.add(any())).thenAnswer((invocation) {
          final event = invocation.positionalArguments.single as DeleteCurrentWalletEvent;
          if (fails) {
            event.completer!.completeError(StateError('disk error'));
          } else {
            event.completer!.complete();
          }
        });
        await pumpSettings(tester, hardwareWalletEntries: true);
        await confirmDelete(tester);

        expect(
          find.text(S.current.settingsDeleteWalletFailed),
          fails ? findsOneWidget : findsNothing,
        );
      });
    }
  });

  testWidgets('closing the sheet deletes nothing', (tester) async {
    await pumpSettings(tester);
    await openDeleteSheet(tester);

    await tester.tap(find.text(S.current.close));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));

    expect(calls, isEmpty);
    verifyNever(() => homeBloc.add(any()));
  });
}
