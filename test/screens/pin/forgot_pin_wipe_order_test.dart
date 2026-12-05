import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/service/biometric_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/pin/verify_pin_page.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';

import '../../helper/golden_mocks.dart';

class _MockPinAuthCubit extends MockCubit<PinAuthState> implements PinAuthCubit {}

class _MockSecureStorage extends Mock implements SecureStorage {}

class _MockBiometricService extends Mock implements BiometricService {}

class _MockWalletWipeService extends Mock implements WalletWipeService {}

class _MockSeedKeyService extends Mock implements SeedKeyService {}

// "Forgot PIN" on the lock screen deletes the wallet before its PIN, so a reset
// that stops part-way never leaves a wallet that a new PIN would open.
void main() {
  late List<String> calls;
  late _MockPinAuthCubit pinAuthCubit;
  late MockHomeBloc homeBloc;

  setUpAll(() => registerFallbackValue(const DeleteCurrentWalletEvent()));

  setUp(() {
    calls = <String>[];
    final getIt = GetIt.instance;

    final secureStorage = _MockSecureStorage();
    when(() => secureStorage.getPinLockedUntil()).thenAnswer((_) async => null);
    when(() => secureStorage.getPinFailedAttempts()).thenAnswer((_) async => 0);
    getIt.registerSingleton<SecureStorage>(secureStorage);

    final biometricService = _MockBiometricService();
    when(() => biometricService.isEnabled()).thenAnswer((_) async => false);
    when(() => biometricService.isAvailable()).thenAnswer((_) async => false);
    getIt.registerSingleton<BiometricService>(biometricService);
    getIt.registerSingleton<SeedKeyService>(_MockSeedKeyService());

    final wipeService = _MockWalletWipeService();
    when(() => wipeService.wipe()).thenAnswer((_) async => calls.add('wipe'));
    getIt.registerSingleton<WalletWipeService>(wipeService);

    pinAuthCubit = _MockPinAuthCubit();
    when(() => pinAuthCubit.state).thenReturn(
      const PinAuthState(isPinSetup: true),
    );
    when(() => pinAuthCubit.reset()).thenAnswer((_) async => calls.add('resetPin'));
    getIt.registerSingleton<PinAuthCubit>(pinAuthCubit);

    homeBloc = MockHomeBloc();
    when(() => homeBloc.state).thenReturn(const HomeState(hasWallet: true));
  });

  tearDown(() => GetIt.instance.reset());

  Future<void> pumpLockScreen(WidgetTester tester) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => VerifyPinPage.appLock())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<PinAuthCubit>.value(value: pinAuthCubit),
          BlocProvider<HomeBloc>.value(value: homeBloc),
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

  Future<void> confirmForgotPin(WidgetTester tester) async {
    await tester.tap(find.text(S.current.pinForgotten));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.current.reset));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  testWidgets('Forgot PIN deletes the wallet before the PIN', (tester) async {
    await pumpLockScreen(tester);

    await confirmForgotPin(tester);

    expect(calls, ['wipe', 'resetPin']);
    verify(() => homeBloc.add(const DeleteCurrentWalletEvent())).called(1);
  });

  testWidgets('closing the sheet deletes nothing', (tester) async {
    await pumpLockScreen(tester);

    await tester.tap(find.text(S.current.pinForgotten));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.current.close));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));

    expect(calls, isEmpty);
    verifyNever(() => homeBloc.add(any()));
  });
}
