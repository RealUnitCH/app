import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pay/pay_info_page.dart';
import 'package:realunit_wallet/screens/pay/pay_intro_gate.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';

import '../../helper/helper.dart';

class _BitboxWallet extends Fake implements BitboxWallet {
  @override
  WalletType get walletType => WalletType.bitbox;
}

void main() {
  setUpAll(stubMobileScannerChannel);

  group('showPayIntro', () {
    test('a software wallet that has not seen the intro still sees it', () {
      expect(showPayIntro(payAllowed: true, alreadySeen: false), isTrue);
    });

    test('a software wallet that has seen the intro skips it', () {
      expect(showPayIntro(payAllowed: true, alreadySeen: true), isFalse);
    });

    test('a wallet that cannot pay still sees the notice', () {
      expect(showPayIntro(payAllowed: false, alreadySeen: false), isTrue);
      expect(showPayIntro(payAllowed: false, alreadySeen: true), isTrue);
    });
  });

  group('$PayIntroGate account pay access', () {
    late MockHomeBloc homeBloc;
    late MockSettingsBloc settingsBloc;
    late StreamController<SettingsState> settingsStates;

    setUp(() {
      homeBloc = MockHomeBloc();
      when(() => homeBloc.state).thenReturn(
        HomeState(
          hasWallet: true,
          openWallet: SoftwareViewWallet(
            1,
            'Software',
            '0x0000000000000000000000000000000000000001',
          ),
        ),
      );
      settingsBloc = MockSettingsBloc();
      settingsStates = StreamController<SettingsState>.broadcast();
    });

    tearDown(() async {
      await settingsStates.close();
      await GetIt.instance.reset();
    });

    void registerSettings(AccountPayAccess payAccess) {
      whenListen(
        settingsBloc,
        settingsStates.stream,
        initialState: SettingsState(walletFeaturePay: true, payAccess: payAccess),
      );
      GetIt.instance.registerSingleton<SettingsBloc>(settingsBloc);
    }

    Future<void> pumpGate(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: S.delegate.supportedLocales,
          home: BlocProvider<HomeBloc>.value(
            value: homeBloc,
            child: const PayIntroGate(initialPayload: 'https://app.dfx.swiss/pl/?lightning=X'),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('an explicit refusal of the API blocks pay opened from a link', (tester) async {
      registerSettings(AccountPayAccess.notAllowed);
      await pumpGate(tester);

      expect(find.byType(PayNotAllowedPage), findsOneWidget);
      expect(find.text(S.current.payFailureCountryNotAllowed), findsOneWidget);
      expect(find.text(S.current.next), findsNothing);
    });

    for (final payAccess in [AccountPayAccess.unknown, AccountPayAccess.allowed]) {
      testWidgets('$payAccess keeps the pay flow as before the capability', (tester) async {
        registerSettings(payAccess);
        await pumpGate(tester);

        expect(find.byType(PayNotAllowedPage), findsNothing);
        expect(find.text(S.current.payInfoBodyIntro), findsOneWidget);
      });
    }

    testWidgets('a refusal that arrives while the gate is open blocks pay at once', (
      tester,
    ) async {
      registerSettings(AccountPayAccess.unknown);
      await pumpGate(tester);
      expect(find.text(S.current.payInfoBodyIntro), findsOneWidget);

      settingsStates.add(
        const SettingsState(walletFeaturePay: true, payAccess: AccountPayAccess.notAllowed),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PayNotAllowedPage), findsOneWidget);
      expect(find.text(S.current.payInfoBodyIntro), findsNothing);
    });

    testWidgets('a BitBox wallet keeps the software-only notice', (tester) async {
      when(
        () => homeBloc.state,
      ).thenReturn(HomeState(hasWallet: true, openWallet: _BitboxWallet()));
      registerSettings(AccountPayAccess.notAllowed);
      await pumpGate(tester);

      expect(find.text(S.current.payFailurePayUnavailable), findsOneWidget);
      expect(find.byType(PayNotAllowedPage), findsNothing);
    });

    testWidgets('without the app settings the gate behaves as before', (tester) async {
      await pumpGate(tester);

      expect(find.text(S.current.payInfoBodyIntro), findsOneWidget);
    });
  });
}
