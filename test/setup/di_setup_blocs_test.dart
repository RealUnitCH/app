import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/repository/cache_repository.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/dfx/api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_fiat_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_language_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_widget_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_client_policy_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_wallet_features_service.dart';
import 'package:realunit_wallet/packages/service/settings_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/update_required/bloc/client_policy_cubit.dart';
import 'package:realunit_wallet/setup/account_sync.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSecureStorage extends Mock implements SecureStorage {}

class _MockWalletWipeService extends Mock implements WalletWipeService {}

class _MockSeedKeyService extends Mock implements SeedKeyService {}

class _MockWalletConnectService extends Mock implements WalletConnectService {}

class _MockWalletService extends Mock implements WalletService {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockTransactionHistoryService extends Mock implements TransactionHistoryService {}

class _MockSettingsService extends Mock implements SettingsService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockClientPolicyService extends Mock implements RealUnitClientPolicyService {}

class _MockCacheRepository extends Mock implements CacheRepository {}

class _MockDfxWidgetService extends Mock implements DfxWidgetService {}

class _MockWalletFeaturesService extends Mock implements RealUnitWalletFeaturesService {}

class _MockDfxFiatService extends Mock implements DfxFiatService {}

class _MockDfxLanguageService extends Mock implements DfxLanguageService {}

class _MockDfxKycService extends Mock implements DfxKycService {}

/// Runs the real [setupBlocs] against mocked services and checks what it
/// registers and wires: SettingsBloc, HomeBloc, AccountSync, PinAuthCubit and
/// ClientPolicyCubit, and a network switch on the registered SettingsBloc
/// reaching the registered AccountSync.
void main() {
  final getIt = GetIt.instance;
  late RealUnitApiClient apiClient;
  late _MockDfxFiatService fiat;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});

    final secureStorage = _MockSecureStorage();
    when(() => secureStorage.hasPinHash()).thenAnswer((_) async => false);
    final walletWipe = _MockWalletWipeService();
    when(() => walletWipe.finishPending()).thenAnswer((_) async {});
    final walletService = _MockWalletService();
    when(() => walletService.hasWallet()).thenReturn(false);
    final settingsService = _MockSettingsService();
    when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
    when(() => settingsService.isTermsAccepted).thenReturn(false);
    apiClient = RealUnitApiClient();
    final appStore = _MockAppStore();
    when(() => appStore.httpClient).thenReturn(apiClient);
    final policyService = _MockClientPolicyService();
    when(() => policyService.fetch()).thenAnswer((_) async => throw Exception('offline'));
    final cache = _MockCacheRepository();
    when(() => cache.read(any())).thenAnswer((_) async => null);
    final widgetService = _MockDfxWidgetService();
    when(() => widgetService.refreshAuthToken()).thenAnswer((_) async => 'token');
    final features = _MockWalletFeaturesService();
    when(() => features.get()).thenAnswer((_) async => throw Exception('offline'));
    fiat = _MockDfxFiatService();

    getIt
      ..registerSingleton<SecureStorage>(secureStorage)
      ..registerSingleton<WalletWipeService>(walletWipe)
      ..registerSingleton<SeedKeyService>(_MockSeedKeyService())
      ..registerSingleton<WalletConnectService>(_MockWalletConnectService())
      ..registerSingleton<WalletService>(walletService)
      ..registerSingleton<BalanceService>(_MockBalanceService())
      ..registerSingleton<TransactionHistoryService>(_MockTransactionHistoryService())
      ..registerSingleton<SettingsService>(settingsService)
      ..registerSingleton<AppStore>(appStore)
      ..registerSingleton<BitboxService>(_MockBitboxService())
      ..registerSingleton<RealUnitClientPolicyService>(policyService)
      ..registerSingleton<CacheRepository>(cache)
      ..registerSingleton(SettingsRepository(await SharedPreferences.getInstance()))
      ..registerSingleton<DfxWidgetService>(widgetService)
      ..registerSingleton<RealUnitWalletFeaturesService>(features)
      ..registerSingleton<DfxFiatService>(fiat)
      ..registerSingleton<DfxLanguageService>(_MockDfxLanguageService())
      ..registerSingleton<DfxKycService>(_MockDfxKycService());
  });

  tearDown(() => getIt.reset());

  test('registers the blocs and AccountSync of the app', () async {
    await setupBlocs();

    expect(getIt.isRegistered<SettingsBloc>(), isTrue);
    expect(getIt.isRegistered<HomeBloc>(), isTrue);
    expect(getIt.isRegistered<AccountSync>(), isTrue);
    expect(getIt.isRegistered<PinAuthCubit>(), isTrue);
    expect(getIt.isRegistered<ClientPolicyCubit>(), isTrue);
    expect(apiClient.onUpgradeRequired, isNotNull);
  });

  test(
    'a network switch on the registered SettingsBloc reaches the registered AccountSync',
    () async {
      await setupBlocs();
      final settings = getIt<SettingsBloc>();
      settings.add(const ApplyAccountPayAccessEvent(false));
      await pumpEventQueue();
      expect(settings.state.payAccess, AccountPayAccess.notAllowed);

      settings.add(const SetNetworkModeEvent(NetworkMode.testnet));
      await pumpEventQueue();

      // Only AccountSync.onNetworkChanged forgets the pay access on a switch.
      expect(settings.state.networkMode, NetworkMode.testnet);
      expect(settings.state.payAccess, AccountPayAccess.unknown);
      verify(() => fiat.invalidateCache()).called(1);
    },
  );
}
