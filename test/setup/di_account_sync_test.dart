import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_fiat_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_language_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_widget_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/kyc/kyc_level.dart';
import 'package:realunit_wallet/packages/service/dfx/models/user/dto/user_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_wallet_features_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/setup/account_sync.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockDfxWidgetService extends Mock implements DfxWidgetService {}

class _MockWalletFeaturesService extends Mock implements RealUnitWalletFeaturesService {}

class _MockDfxFiatService extends Mock implements DfxFiatService {}

class _MockDfxLanguageService extends Mock implements DfxLanguageService {}

class _MockAccountSync extends Mock implements AccountSync {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState> implements SettingsBloc {}

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

class _MockDfxKycService extends Mock implements DfxKycService {}

void main() {
  // setupBlocs needs the whole app DI and runs in no test; like
  // di_pin_state_test, its source pins that it registers both through the
  // tested helpers below, SettingsBloc before and AccountSync after HomeBloc.
  test('setupBlocs registers SettingsBloc and AccountSync through the helpers', () {
    final source = File('lib/setup/di.dart').readAsStringSync();
    final start = source.indexOf('Future<void> setupBlocs() async {');
    expect(start, isNot(-1));
    final body = source.substring(start);

    final settings = body.indexOf('registerSettingsBloc(getIt);');
    final homeBloc = body.indexOf('HomeBloc(');
    final accountSync = body.indexOf('registerAccountSync(getIt);');
    expect(settings, isNot(-1), reason: 'setupBlocs must call registerSettingsBloc');
    expect(accountSync, isNot(-1), reason: 'setupBlocs must call registerAccountSync');
    expect(settings, lessThan(homeBloc));
    expect(homeBloc, lessThan(accountSync));
    expect(RegExp(r'\bSettingsBloc\(').hasMatch(body), isFalse, reason: 'no second SettingsBloc');
    expect(RegExp(r'\bAccountSync\(').hasMatch(body), isFalse, reason: 'no second AccountSync');
  });

  group('createSettingsBloc network switch', () {
    late GetIt locator;
    late _MockDfxWidgetService widgetService;
    late _MockDfxFiatService fiat;
    late _MockDfxLanguageService languages;
    late _MockAccountSync accountSync;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      locator = GetIt.asNewInstance();
      widgetService = _MockDfxWidgetService();
      fiat = _MockDfxFiatService();
      languages = _MockDfxLanguageService();
      accountSync = _MockAccountSync();
      final features = _MockWalletFeaturesService();
      when(() => features.get()).thenThrow(Exception('offline'));
      locator
        ..registerSingleton(SettingsRepository(await SharedPreferences.getInstance()))
        ..registerSingleton<DfxWidgetService>(widgetService)
        ..registerSingleton<RealUnitWalletFeaturesService>(features)
        ..registerSingleton<DfxFiatService>(fiat)
        ..registerSingleton<DfxLanguageService>(languages)
        ..registerSingleton<AccountSync>(accountSync);
    });

    tearDown(() => locator.reset());

    test('calls AccountSync.onNetworkChanged only after the auth refresh', () async {
      final auth = Completer<String?>();
      when(() => widgetService.refreshAuthToken()).thenAnswer((_) => auth.future);
      final bloc = createSettingsBloc(locator);
      addTearDown(bloc.close);

      bloc.add(const SetNetworkModeEvent(NetworkMode.testnet));
      await pumpEventQueue();
      verify(() => widgetService.refreshAuthToken()).called(1);
      verifyNever(() => accountSync.onNetworkChanged());
      verifyNever(() => fiat.invalidateCache());

      auth.complete('token');
      await pumpEventQueue();

      verifyInOrder([
        () => fiat.invalidateCache(),
        () => languages.invalidateCache(),
        () => accountSync.onNetworkChanged(),
      ]);
      expect(bloc.state.networkMode, NetworkMode.testnet);
    });

    test(
      'registerSettingsBloc registers the bloc of createSettingsBloc and closes it on reset',
      () async {
        when(() => widgetService.refreshAuthToken()).thenAnswer((_) async => 'token');

        registerSettingsBloc(locator);
        final bloc = locator<SettingsBloc>();
        bloc.add(const SetNetworkModeEvent(NetworkMode.testnet));
        await pumpEventQueue();

        verify(() => accountSync.onNetworkChanged()).called(1);
        expect(bloc.state.networkMode, NetworkMode.testnet);

        await locator.reset();
        expect(bloc.isClosed, isTrue);
      },
    );

    test('a failed auth refresh reverts the switch and leaves AccountSync alone', () async {
      when(() => widgetService.refreshAuthToken()).thenAnswer((_) async => throw Exception('401'));
      final bloc = createSettingsBloc(locator);
      addTearDown(bloc.close);

      bloc.add(const SetNetworkModeEvent(NetworkMode.testnet));
      await pumpEventQueue();

      verifyNever(() => accountSync.onNetworkChanged());
      expect(bloc.state.networkMode, NetworkMode.mainnet);
    });
  });

  group('createAccountSync', () {
    late GetIt locator;
    late _MockSettingsBloc settings;
    late _MockHomeBloc homeBloc;

    final walletA = SoftwareViewWallet(1, 'A', '0x0000000000000000000000000000000000000001');
    final walletB = SoftwareViewWallet(2, 'B', '0x0000000000000000000000000000000000000002');
    const user = UserDto(
      kyc: UserKycDto(hash: 'h', level: KycLevel.level0, dataComplete: false),
      capabilities: UserCapabilitiesDto(canPayWithRealUnit: false),
    );

    setUpAll(() => registerFallbackValue(const ClearAccountPayAccessEvent()));

    setUp(() {
      locator = GetIt.asNewInstance();
      settings = _MockSettingsBloc();
      homeBloc = _MockHomeBloc();
      locator
        ..registerSingleton<SettingsBloc>(settings)
        ..registerSingleton<HomeBloc>(homeBloc)
        ..registerSingleton<DfxKycService>(_MockDfxKycService());
    });

    tearDown(() => locator.reset());

    test('reads the open wallet from HomeBloc and writes to SettingsBloc', () {
      when(() => homeBloc.state).thenReturn(HomeState(hasWallet: true, openWallet: walletA));
      final sync = createAccountSync(locator);

      sync.applyFromUser(user, captured: sync.capture());

      verify(() => settings.add(const ApplyAccountPayAccessEvent(false))).called(1);
    });

    test('registerAccountSync registers the AccountSync of createAccountSync', () {
      when(() => homeBloc.state).thenReturn(HomeState(hasWallet: true, openWallet: walletA));

      registerAccountSync(locator);
      final sync = locator<AccountSync>();
      sync.applyFromUser(user, captured: sync.capture());

      verify(() => settings.add(const ApplyAccountPayAccessEvent(false))).called(1);
    });

    test('drops an answer once HomeBloc has another wallet open', () {
      when(() => homeBloc.state).thenReturn(HomeState(hasWallet: true, openWallet: walletA));
      final sync = createAccountSync(locator);
      final captured = sync.capture();

      when(() => homeBloc.state).thenReturn(HomeState(hasWallet: true, openWallet: walletB));
      sync.applyFromUser(user, captured: captured);

      verifyNever(() => settings.add(any()));
    });
  });
}
