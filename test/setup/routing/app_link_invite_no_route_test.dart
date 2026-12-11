import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_bind_result_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/referral/referral_confirm_code_dialog.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/referral_bind.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';

import '../../helper/helper.dart';

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

// Invite and promo links only hand over their code. Whatever path they carry,
// a warm open keeps the current screen, locked or unlocked. `/settings` stands
// in for any in-app route a link path could name.
void main() {
  late _MockPinAuthCubit pinAuthCubit;

  const inviteLinks = <String, String>{
    'custom scheme': 'realunit-wallet://invite/settings',
    'https': 'https://realunit.app/invite/settings',
    'intent': 'intent://realunit.app/invite/settings#Intent;scheme=https;end',
    'android-app': 'android-app://swiss.realunit.app/https/realunit.app/invite/settings',
    'ios-app': 'ios-app://6759720010/realunit-wallet/invite/settings',
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await clearPendingReferralCode();
    debugResetBindInFlight();
    pinAuthCubit = _MockPinAuthCubit();
    GetIt.instance.registerSingleton<PinAuthCubit>(pinAuthCubit);
    final service = MockRealUnitReferralService();
    when(
      () => service.bind(code: any(named: 'code')),
    ).thenAnswer((_) => Completer<ReferralBindResultDto>().future);
    GetIt.instance.registerSingleton<RealUnitReferralService>(service);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await clearPendingReferralCode();
    debugResetBindInFlight();
  });

  void pinState({required bool isPinSetup, required bool isPinVerified}) => when(
    () => pinAuthCubit.state,
  ).thenReturn(PinAuthState(isPinSetup: isPinSetup, isPinVerified: isPinVerified));

  Future<GoRouter> pump(WidgetTester tester, {required String initial}) async {
    late final GoRouter router;
    router = GoRouter(
      initialLocation: initial,
      redirect: (context, state) => appLinkSchemeRedirect(
        state,
        effectiveLocation(router.routerDelegate.currentConfiguration),
        router,
      ),
      onException: appLinkOnException,
      routes: [
        GoRoute(
          path: '/home',
          builder: (_, _) => const Scaffold(body: Text('HOME', key: Key('home'))),
        ),
        GoRoute(
          path: '/dashboard',
          builder: (_, _) => const Scaffold(body: Text('DASH', key: Key('dashboard'))),
        ),
        GoRoute(
          path: '/settings',
          builder: (_, _) => const Scaffold(body: Text('SET', key: Key('settings'))),
        ),
        GoRoute(
          path: '/verifyPin',
          builder: (_, _) => const Scaffold(body: Text('VERIFY', key: Key('verifyPin'))),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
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
    return router;
  }

  for (final MapEntry(key: kind, value: link) in inviteLinks.entries) {
    testWidgets('$kind invite link keeps the unlocked app on its screen and asks first', (
      tester,
    ) async {
      pinState(isPinSetup: true, isPinVerified: true);
      final router = await pump(tester, initial: '/dashboard');

      router.go(link);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('dashboard')), findsOneWidget);
      expect(find.byKey(const Key('settings')), findsNothing);
      expect(find.byType(ReferralConfirmCodeDialog), findsOneWidget);
      verifyNever(() => GetIt.instance<RealUnitReferralService>().bind(code: any(named: 'code')));
    });

    testWidgets('$kind invite link keeps the locked app on the PIN prompt', (tester) async {
      pinState(isPinSetup: true, isPinVerified: false);
      final router = await pump(tester, initial: '/verifyPin');

      router.go(link);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('verifyPin')), findsOneWidget);
      expect(find.byKey(const Key('settings')), findsNothing);
      expect(
        await peekPendingReferral(),
        const PendingReferral(code: 'SETTINGS', kind: ReferralLinkKind.invite),
      );
    });

    testWidgets('$kind invite link keeps a pushed screen and its back stack', (tester) async {
      pinState(isPinSetup: true, isPinVerified: false);
      final router = await pump(tester, initial: '/dashboard');
      unawaited(router.push('/verifyPin'));
      await tester.pumpAndSettle();

      router.go(link);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('verifyPin')), findsOneWidget);
      expect(router.canPop(), isTrue);
    });

    testWidgets('$kind invite link on a cold start boots to the normal entry', (tester) async {
      pinState(isPinSetup: true, isPinVerified: false);
      final router = await pump(tester, initial: link);

      expect(router.routerDelegate.currentConfiguration.uri.path, appLinkColdStartLocation);
      expect(find.byKey(const Key('home')), findsOneWidget);
      expect(
        await peekPendingReferral(),
        const PendingReferral(code: 'SETTINGS', kind: ReferralLinkKind.invite),
      );
    });
  }

  testWidgets('https link without an invite code keeps the app on its screen', (tester) async {
    pinState(isPinSetup: true, isPinVerified: true);
    final router = await pump(tester, initial: '/dashboard');

    router.go('https://realunit.app/settings');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('dashboard')), findsOneWidget);
    expect(find.byKey(const Key('settings')), findsNothing);
  });

  testWidgets('https link without an invite code on a cold start boots to the normal entry', (
    tester,
  ) async {
    pinState(isPinSetup: true, isPinVerified: false);
    final router = await pump(tester, initial: 'https://realunit.app/settings');

    expect(router.routerDelegate.currentConfiguration.uri.path, appLinkColdStartLocation);
    expect(find.byKey(const Key('settings')), findsNothing);
  });

  // go_router drops one trailing `/` of the path before the redirect runs, so
  // `…/AB12CD//` would reach it as `…/AB12CD/`. The rule reads the link the
  // platform delivered: `//` after the kind rejects (R3).
  group('the link is read as delivered, before go_router trims it', () {
    const doubleSlash = <String, String>{
      'https': 'https://realunit.app/invite/AB12CD//',
      'custom scheme': 'realunit-wallet://invite/AB12CD//',
      'intent': 'intent://realunit.app/invite/AB12CD//#Intent;scheme=https;end',
    };
    const plain = <String, String>{
      'https': 'https://realunit.app/invite/AB12CD',
      'https with /': 'https://realunit.app/invite/AB12CD/',
      'custom scheme': 'realunit-wallet://invite/AB12CD',
      'custom scheme with /': 'realunit-wallet://invite/AB12CD/',
      'intent with /': 'intent://realunit.app/invite/AB12CD/#Intent;scheme=https;end',
    };

    // The way the engine hands a link to a running app.
    Future<void> platformPush(WidgetTester tester, String link) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(
          MethodCall('pushRouteInformation', {'location': link, 'state': null}),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    for (final MapEntry(key: kind, value: link) in doubleSlash.entries) {
      test('$kind: the raw link is rejected, the trimmed one would carry a code', () {
        expect(readReferralLink(link).status, ReferralLinkStatus.rejected);
        // go_router's trim (parser.dart): one trailing `/` of the path.
        final uri = Uri.parse(link);
        final trimmed = uri.replace(path: uri.path.substring(0, uri.path.length - 1));
        expect(readReferralLink(trimmed.toString()).code, 'AB12CD');
      });

      testWidgets('$kind …/AB12CD// on a cold start stashes nothing', (tester) async {
        pinState(isPinSetup: true, isPinVerified: false);
        final router = await pump(tester, initial: link);

        expect(router.routerDelegate.currentConfiguration.uri.path, appLinkColdStartLocation);
        expect(await peekPendingReferral(), isNull);
      });

      testWidgets('$kind …/AB12CD// from the platform stashes nothing and asks nothing', (
        tester,
      ) async {
        pinState(isPinSetup: true, isPinVerified: true);
        await pump(tester, initial: '/dashboard');

        await platformPush(tester, link);

        expect(find.byKey(const Key('dashboard')), findsOneWidget);
        expect(find.byType(ReferralConfirmCodeDialog), findsNothing);
        expect(await peekPendingReferral(), isNull);
      });

      testWidgets('$kind …/AB12CD// through go stashes nothing and asks nothing', (tester) async {
        pinState(isPinSetup: true, isPinVerified: true);
        final router = await pump(tester, initial: '/dashboard');

        router.go(link);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dashboard')), findsOneWidget);
        expect(find.byType(ReferralConfirmCodeDialog), findsNothing);
        expect(await peekPendingReferral(), isNull);
      });
    }

    testWidgets('a redirect reads the delivered link only for the state of that link', (
      tester,
    ) async {
      pinState(isPinSetup: true, isPinVerified: true);
      final read = <String, String>{};
      late final GoRouter router;
      router = GoRouter(
        initialLocation: '/dashboard',
        redirect: (context, state) {
          read[state.uri.toString()] = deliveredLinkUri(state, router).toString();
          return appLinkSchemeRedirect(
            state,
            effectiveLocation(router.routerDelegate.currentConfiguration),
            router,
          );
        },
        onException: appLinkOnException,
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (_, _) => const Scaffold(body: Text('DASH')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      router.go('https://realunit.app/invite/AB12CD//');
      await tester.pump();

      expect(read, {
        '/dashboard': '/dashboard',
        // The redirect sees the trimmed link and reads the delivered one.
        'https://realunit.app/invite/AB12CD/': 'https://realunit.app/invite/AB12CD//',
      });

      // A state of another link than the router's route information (a later
      // pass, a restored state) reads its own link.
      GoRouterState stateOf(String uri) => GoRouterState(
        router.configuration,
        uri: Uri.parse(uri),
        matchedLocation: '',
        fullPath: null,
        pathParameters: const {},
        pageKey: const ValueKey<String>('state'),
      );
      for (final other in [appLinkUrl, 'https://realunit.app/invite/XY99ZZ/']) {
        expect(deliveredLinkUri(stateOf(other), router).toString(), other);
      }
    });

    for (final MapEntry(key: kind, value: link) in plain.entries) {
      testWidgets('$kind link on a cold start still stashes its code', (tester) async {
        pinState(isPinSetup: true, isPinVerified: false);
        await pump(tester, initial: link);

        expect(
          await peekPendingReferral(),
          const PendingReferral(code: 'AB12CD', kind: ReferralLinkKind.invite),
        );
      });

      testWidgets('$kind link from the platform still stashes its code and asks', (tester) async {
        pinState(isPinSetup: true, isPinVerified: true);
        await pump(tester, initial: '/dashboard');

        await platformPush(tester, link);

        expect(find.byType(ReferralConfirmCodeDialog), findsOneWidget);
        expect(
          await peekPendingReferral(),
          const PendingReferral(code: 'AB12CD', kind: ReferralLinkKind.invite),
        );
      });
    }
  });

  test('every invite link of this file carries an invite code', () {
    for (final link in inviteLinks.values) {
      expect(extractReferralInviteCode(Uri.parse(link)), isNotNull, reason: link);
    }
  });
}
