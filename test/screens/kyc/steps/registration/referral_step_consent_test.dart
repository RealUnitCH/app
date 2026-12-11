import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_bind_result_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_code_lookup_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/kyc/cubits/kyc/kyc_cubit.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/cubits/registration_step/kyc_registration_step_cubit.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/cubits/registration_submit/kyc_registration_submit_cubit.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/kyc_registration_page.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/setup/routing/referral_bind.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/styles/themes.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

class _MockStepCubit extends MockCubit<KycRegistrationStepState>
    implements KycRegistrationStepCubit {}

class _MockSubmitCubit extends MockCubit<KycRegistrationSubmitState>
    implements KycRegistrationSubmitCubit {}

class _MockKycCubit extends MockCubit<KycState> implements KycCubit {}

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

class _MockService extends Mock implements RealUnitReferralService {}

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

/// The registration referral step reads the clipboard only after a tap on
/// paste, looks nothing from it up before Continue, Done or an edit, and
/// stores (and later binds) a typed or pasted code only after Continue.
void main() {
  late _MockService service;
  late int clipboardReads;
  late String clipboardText;

  const phrase =
      'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
    debugResetBindInFlight();
    await GetIt.instance.reset();
    service = _MockService();
    when(() => service.lookupCode(any())).thenAnswer(
      (_) async => const ReferralCodeLookupDto(kind: 'invite', inviterName: 'Björn'),
    );
    when(() => service.bind(code: any(named: 'code'))).thenAnswer(
      (_) async => const ReferralBindResultDto(kind: 'Invite'),
    );
    GetIt.instance.registerSingleton<RealUnitReferralService>(service);
    final pin = _MockPinAuthCubit();
    when(() => pin.state).thenReturn(const PinAuthState(isPinSetup: true, isPinVerified: true));
    GetIt.instance.registerSingleton<PinAuthCubit>(pin);

    clipboardReads = 0;
    clipboardText = '';
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        clipboardReads++;
        return <String, dynamic>{'text': clipboardText};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await clearPendingReferralCode();
    debugResetBindInFlight();
  });

  Future<GoRouter> pumpKyc(WidgetTester tester) async {
    final stepCubit = _MockStepCubit();
    when(() => stepCubit.state).thenReturn(
      const KycRegistrationStepState(
        step: KycRegistrationStep.referral,
        steps: [KycRegistrationStep.referral, KycRegistrationStep.personal],
      ),
    );
    final submitCubit = _MockSubmitCubit();
    when(() => submitCubit.state).thenReturn(KycRegistrationSubmitInitial());
    final kycCubit = _MockKycCubit();
    when(() => kycCubit.state).thenReturn(const KycInitial());
    final homeBloc = _MockHomeBloc();

    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (_, _) => const Scaffold(body: Text('DASH')),
        ),
        GoRoute(
          path: '/kyc',
          builder: (_, _) => BindReferralOnKycExit(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<KycCubit>.value(value: kycCubit),
                BlocProvider<KycRegistrationStepCubit>.value(value: stepCubit),
                BlocProvider<KycRegistrationSubmitCubit>.value(value: submitCubit),
                BlocProvider<HomeBloc>.value(value: homeBloc),
              ],
              child: const KycRegistrationView(),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: realUnitTheme,
        locale: const Locale('de'),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: S.delegate.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    unawaited(router.push('/kyc'));
    await tester.pumpAndSettle();
    return router;
  }

  Future<String?> stored() => peekPendingReferralCode();

  final codeField = find.byType(TextField);
  final continueButton = find.byWidgetPredicate(
    (widget) => widget is AppFilledButton && widget.variant == FilledButtonVariant.primary,
  );

  group('no clipboard read without a tap', () {
    for (final text in ['hunter2Pass9', phrase]) {
      testWidgets('an empty step does not read "$text" from the clipboard', (tester) async {
        clipboardText = text;
        await pumpKyc(tester);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        expect(clipboardReads, 0);
        expect(tester.widget<TextField>(codeField).controller!.text, isEmpty);
        verifyNever(() => service.lookupCode(any()));
        expect(await stored(), isNull);
      });
    }

    testWidgets('paste fills the field and nothing is sent or stored before Continue', (
      tester,
    ) async {
      clipboardText = 'hunter2Pass9';
      await pumpKyc(tester);

      await tester.tap(find.byTooltip('Einfügen'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(clipboardReads, 1);
      expect(tester.widget<TextField>(codeField).controller!.text, 'HUNTER2PASS9');
      verifyNever(() => service.lookupCode(any()));
      expect(await stored(), isNull);

      await tester.tap(continueButton);
      await tester.pumpAndSettle();

      verify(() => service.lookupCode('HUNTER2PASS9')).called(1);
      expect(await stored(), 'HUNTER2PASS9');
    });

    testWidgets('a pasted phrase longer than a code is neither looked up nor stored', (
      tester,
    ) async {
      clipboardText = phrase;
      await pumpKyc(tester);

      await tester.tap(find.byTooltip('Einfügen'));
      await tester.pumpAndSettle();
      await tester.tap(continueButton);
      await tester.pumpAndSettle();

      verifyNever(() => service.lookupCode(any()));
      expect(await stored(), isNull);
    });
  });

  group('a typed code is stored only on Continue', () {
    testWidgets('typing, waiting and leaving with the back button binds nothing', (
      tester,
    ) async {
      await pumpKyc(tester);
      await tester.enterText(codeField, 'DUMMY1');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      expect(find.text('DASH'), findsOne);
      verifyNever(() => service.bind(code: any(named: 'code')));
      expect(await stored(), isNull);
    });

    testWidgets('typing and leaving with the system back binds nothing', (tester) async {
      await pumpKyc(tester);
      await tester.enterText(codeField, 'DUMMY1');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('DASH'), findsOne);
      verifyNever(() => service.bind(code: any(named: 'code')));
      expect(await stored(), isNull);
    });

    testWidgets('clearing and leaving within the debounce stores nothing', (tester) async {
      await pumpKyc(tester);
      await tester.enterText(codeField, 'DUMMY1');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      verify(() => service.lookupCode('DUMMY1')).called(1);
      await tester.enterText(codeField, '');
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      verifyNever(() => service.bind(code: any(named: 'code')));
      expect(await stored(), isNull);
    });

    testWidgets('Continue stores the code, and leaving KYC binds it without a prompt', (
      tester,
    ) async {
      await pumpKyc(tester);
      await tester.enterText(codeField, 'DUMMY1');
      await tester.pumpAndSettle();

      await tester.tap(continueButton);
      await tester.pumpAndSettle();
      expect(await stored(), 'DUMMY1');

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Code einlösen?'), findsNothing);
      verify(() => service.bind(code: 'DUMMY1')).called(1);
    });
  });
}
