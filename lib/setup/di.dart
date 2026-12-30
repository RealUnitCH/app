import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/io/install_referrer_adapter.dart';
import 'package:realunit_wallet/packages/repository/asset_repository.dart';
import 'package:realunit_wallet/packages/repository/balance_repository.dart';
import 'package:realunit_wallet/packages/repository/cache_repository.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/supported_fiat_repository.dart';
import 'package:realunit_wallet/packages/repository/supported_language_repository.dart';
import 'package:realunit_wallet/packages/repository/transaction_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/security/seed_key_channel_adapter.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/biometric_service.dart';
import 'package:realunit_wallet/packages/service/debug_auth_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_bank_account_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_blockchain_api_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_brokerbot_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_country_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_fiat_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_language_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_price_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_support_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_widget_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_account_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_buy_payment_info_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_client_policy_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_hardware_transfer_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_legal_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_pay_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_pdf_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_registration_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_sell_payment_info_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_transfer_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_wallet_features_service.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/service/settings_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/packages/walletconnect/reown_walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/update_required/bloc/client_policy_cubit.dart';
import 'package:realunit_wallet/setup/account_sync.dart';
import 'package:realunit_wallet/setup/database.dart';
import 'package:realunit_wallet/setup/error_handling/crash_reporting.dart';
import 'package:realunit_wallet/setup/routing/capture_install_referrer.dart';
import 'package:realunit_wallet/setup/startup/startup_exceptions.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final getIt = GetIt.instance;

/// Clears all [getIt] registrations so initialization can run again.
///
/// A disposer that throws must not leave registrations behind: the next
/// registration of the same type would then fail.
Future<void> resetServiceLocator() async {
  try {
    await getIt.reset();
  } catch (error, stackTrace) {
    reportNonFatal(error, stackTrace: stackTrace);
    await getIt.reset(dispose: false);
  }
}

/// Boots the essentials the rest of `main()` depends on and returns the
/// SQLCipher database encryption key. It registers [SharedPreferences], the
/// [SettingsRepository] factory and [SecureStorage] in [getIt], migrates the
/// legacy security flags, then resolves the key lifecycle: return the stored
/// key if one exists; on a clean first boot (no key AND no database) mint,
/// persist and return a fresh key while dropping any stale current-wallet id;
/// and fail loud if a database is present WITHOUT a usable key rather than
/// silently minting a new one (which would strand the encrypted data
/// permanently). Distinguishes [DatabaseKeyMissingException] (key verifiably
/// absent — only a wallet reset helps) from
/// [DatabaseKeyUnreadableException] (key could not be read right now — retry,
/// never reset).
///
/// [secureStorage] and [databaseFileExists] are injection seams with production
/// defaults (`const SecureStorage()` and the real path_provider-backed check),
/// so the key lifecycle is unit-testable on the host without a keystore or
/// filesystem — same default-injection pattern as `const PathProviderAdapter()`.
Future<String> setupEssentials({
  SecureStorage secureStorage = const SecureStorage(),
  Future<bool> Function() databaseFileExists = _existsDatabaseFile,
}) async {
  final sharedPreferences = await SharedPreferences.getInstance();
  getIt.registerSingleton(sharedPreferences);

  getIt.registerFactory(() => SettingsRepository(getIt<SharedPreferences>()));

  getIt.registerSingleton(secureStorage);
  // Singleton: it holds the released seed key for the unlocked session.
  getIt.registerSingleton(SeedKeyService(secureStorage, const SeedKeyChannelAdapter()));

  await migrateSecurityFlags(sharedPreferences, secureStorage);

  final encryptionKey = await secureStorage.getEncryptionKey();

  if (encryptionKey == null) {
    if (await databaseFileExists()) {
      if (await secureStorage.isEncryptionKeyAbsent()) {
        throw DatabaseKeyMissingException(
          walletConfigured: getIt<SettingsRepository>().currentWalletId != null,
        );
      }
      throw DatabaseKeyUnreadableException(
        protectedDataAvailable: await secureStorage.isProtectedDataAvailable(),
      );
    }
    final freshEncryptionKey = SecureStorage.getNewEncryptionKey();
    await secureStorage.setEncryptionKey(freshEncryptionKey);
    await getIt<SettingsRepository>().removeCurrentWalletId();

    return freshEncryptionKey;
  }

  return encryptionKey;
}

Future<void> finishSetup(String encryptionKey) async {
  await captureInstallReferrer(
    prefs: getIt<SharedPreferences>(),
    port: const InstallReferrerAdapter(),
  );

  getIt.registerSingleton(AppDatabase(encryptionKey), dispose: (db) => db.close());
  setupRepositories();

  getIt.registerSingleton(
    AppStore(
      () => ApiConfig(networkMode: getIt<SettingsRepository>().networkMode),
      SessionCache(getIt<CacheRepository>()),
    ),
    dispose: (store) => store.httpClient.close(),
  );

  setupServices();
  await setupBlocs();

  await setupDefaultAssets();

  // `setupDefaultAssets` has now opened the SQLCipher file, so it exists on
  // disk. Keep the encrypted seed database out of the iOS iCloud/iTunes backup
  // (#298 / NEW-20). Best-effort and idempotent; `unawaited` so a platform
  // hiccup surfaces in the zone instead of blocking boot. No-op off iOS.
  unawaited(AppDatabase.excludeDatabaseFromBackup());
}

void setupRepositories() {
  getIt.registerFactory(
    () => WalletRepository(
      getIt<AppDatabase>(),
      getIt<SeedKeyService>(),
    ),
  );
  getIt.registerFactory(() => BalanceRepository(getIt<AppDatabase>()));
  getIt.registerFactory(() => AssetRepository(getIt<AppDatabase>()));
  getIt.registerFactory(() => CacheRepository(getIt<AppDatabase>()));
  getIt.registerFactory(
    () => TransactionRepository(
      getIt<AppDatabase>(),
      getIt<AssetRepository>(),
    ),
  );
}

void setupServices() {
  getIt.registerSingleton(
    BalanceService(
      getIt<BalanceRepository>(),
      getIt<AppStore>(),
    ),
  );
  getIt.registerFactory(
    () => BiometricService(
      getIt<SecureStorage>(),
      seedKeys: getIt<SeedKeyService>(),
    ),
  );
  getIt.registerSingleton(BitboxService());
  getIt.registerLazySingleton(
    () => WalletService(
      getIt<BitboxService>(),
      getIt<WalletRepository>(),
      getIt<SettingsRepository>(),
      getIt<AppStore>(),
      getIt<BalanceService>(),
    ),
  );
  getIt.registerFactory(
    () => WalletWipeService(
      getIt<SecureStorage>(),
      getIt<WalletService>(),
      getIt<SettingsRepository>(),
    ),
  );
  getIt.registerLazySingleton<WalletConnectService>(
    () => WalletConnectService(
      engine: ReownWalletConnectEngine(),
      walletService: getIt<WalletService>(),
      appStore: getIt<AppStore>(),
      settingsRepository: getIt<SettingsRepository>(),
    ),
  );
  getIt.registerFactory(
    () => TransactionHistoryService(
      getIt<AppStore>(),
      getIt<WalletService>(),
      getIt<TransactionRepository>(),
    ),
  );

  getIt.registerCachedFactory(() => DfxCountryService(getIt<AppStore>()));
  getIt.registerLazySingleton(() => DfxFiatService(getIt<AppStore>()));
  getIt.registerLazySingleton(() => DfxLanguageService(getIt<AppStore>()));
  getIt.registerLazySingleton(
    () => SupportedFiatRepository(getIt<DfxFiatService>()),
  );
  getIt.registerLazySingleton(
    () => SupportedLanguageRepository(getIt<DfxLanguageService>()),
  );
  getIt.registerFactory(
    () => DfxBankAccountService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => DfxBrokerbotService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => DfxKycService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(() => DFXPriceService(getIt<AppStore>()));
  getIt.registerFactory(
    () => DfxSupportService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => DfxFaucetService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => DfxBlockchainApiService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => DfxWidgetService(getIt<AppStore>(), getIt<WalletService>()),
  );

  getIt.registerFactory(() => RealUnitAccountService(getIt<AppStore>()));
  getIt.registerFactory(
    () => RealUnitBuyPaymentInfoService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitHardwareTransferService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitLegalService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitReferralService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitPayService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitPdfService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitRegistrationService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitSellPaymentInfoService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(
    () => RealUnitTransferService(getIt<AppStore>(), getIt<WalletService>()),
  );
  getIt.registerFactory(() => RealUnitWalletFeaturesService(getIt<AppStore>()));
  getIt.registerFactory(() => SettingsService(getIt<SettingsRepository>()));
  getIt.registerFactory(
    () => DebugAuthService(getIt<AppStore>(), getIt<SharedPreferences>()),
  );
  getIt.registerSingleton(RealUnitClientPolicyService(getIt<AppStore>()));
}

/// Creates the [PinAuthCubit] from the stored PIN. A wallet wipe that an earlier
/// run did not finish is completed first, so the PIN state is never read for a
/// wallet whose PIN that wipe already removed.
@visibleForTesting
Future<PinAuthCubit> createPinAuthCubit(
  SecureStorage secureStorage,
  WalletWipeService walletWipe, {
  SeedKeyService? seedKeys,
  WalletConnectService? walletConnectService,
}) async {
  await walletWipe.finishPending();
  final pinAuthCubit = PinAuthCubit(
    secureStorage,
    seedKeys: seedKeys,
    walletConnectService: walletConnectService,
  );
  await pinAuthCubit.initialize();
  return pinAuthCubit;
}

/// The app's [SettingsBloc]. It persists a network switch and refreshes the
/// auth token first, then calls [onBackendNetworkChanged]; a failed refresh
/// reverts the switch and calls nothing. Services are read from [locator]
/// when used, so the bloc can be built before [AccountSync] is registered.
SettingsBloc createSettingsBloc(GetIt locator) => SettingsBloc(
  locator<SettingsRepository>(),
  () => locator<DfxWidgetService>().refreshAuthToken(),
  onNetworkModeChanged: () => onBackendNetworkChanged(locator),
  fetchWalletFeatures: () => locator<RealUnitWalletFeaturesService>().get(),
);

/// Mainnet and testnet are separate backends: drop the reference-data caches
/// (fiats, languages) and the account state of the previous backend.
void onBackendNetworkChanged(GetIt locator) {
  locator<DfxFiatService>().invalidateCache();
  locator<DfxLanguageService>().invalidateCache();
  locator<AccountSync>().onNetworkChanged();
}

/// The app's [AccountSync]; the open wallet is the one of [HomeBloc].
AccountSync createAccountSync(GetIt locator) => AccountSync(
  settings: locator<SettingsBloc>(),
  kyc: locator<DfxKycService>(),
  currentWallet: () => locator<HomeBloc>().state.openWallet,
);

/// Registers the app's [SettingsBloc] ([createSettingsBloc]), closed when
/// [locator] is reset.
void registerSettingsBloc(GetIt locator) => locator.registerSingleton<SettingsBloc>(
  createSettingsBloc(locator),
  dispose: (bloc) => bloc.close(),
);

/// Registers the app's [AccountSync] ([createAccountSync]); needs the
/// [SettingsBloc] registered first.
void registerAccountSync(GetIt locator) =>
    locator.registerSingleton<AccountSync>(createAccountSync(locator));

Future<void> setupBlocs() async {
  // First, before HomeBloc reads the wallet.
  final pinAuthCubit = await createPinAuthCubit(
    getIt<SecureStorage>(),
    getIt<WalletWipeService>(),
    seedKeys: getIt<SeedKeyService>(),
    walletConnectService: getIt<WalletConnectService>(),
  );

  registerSettingsBloc(getIt);
  getIt.registerSingleton(
    HomeBloc(
      getIt<WalletService>(),
      getIt<BalanceService>(),
      getIt<TransactionHistoryService>(),
      getIt<SettingsService>(),
      getIt<AppStore>(),
      getIt<BitboxService>(),
      walletConnectService: getIt<WalletConnectService>(),
    ),
    dispose: (bloc) => bloc.close(),
  );
  registerAccountSync(getIt);

  getIt.registerSingleton(pinAuthCubit, dispose: (cubit) => cubit.close());

  final clientPolicyCubit = ClientPolicyCubit(
    getIt<RealUnitClientPolicyService>(),
    getIt<CacheRepository>(),
    getIt<SettingsRepository>(),
  );
  getIt.registerSingleton(clientPolicyCubit, dispose: (cubit) => cubit.close());
  getIt<AppStore>().httpClient.onUpgradeRequired =
      clientPolicyCubit.reportUpgradeRequired;
  await clientPolicyCubit.initialize();
}

Future<bool> _existsDatabaseFile() async => File(await AppDatabase.getDatabasePath()).exists();

/// Moves the security flags that used to live in [SharedPreferences]
/// (biometric-enabled, the PIN lockout attempt counter, and the lock-until
/// timestamp) into [SecureStorage], and drops the legacy `isPinEnabled` flag.
/// Runs once on every boot from [setupEssentials] and is idempotent once the
/// prefs are cleared.
///
/// Exposed for unit testing (via [SecureStorage.withStorage] + mocked
/// [SharedPreferences]) because the boot path is otherwise unreachable without
/// standing up the real service locator.
@visibleForTesting
Future<void> migrateSecurityFlags(
  SharedPreferences prefs,
  SecureStorage secureStorage,
) async {
  // Migrate isBiometricEnabled from SharedPreferences to SecureStorage
  final biometricEnabled = prefs.getBool('isBiometricEnabled');
  if (biometricEnabled != null) {
    await secureStorage.setIsBiometricEnabled(enabled: biometricEnabled);
    await prefs.remove('isBiometricEnabled');
  }

  // Migrate lockout state from SharedPreferences to SecureStorage
  final failedAttempts = prefs.getInt('pinFailedAttempts');
  if (failedAttempts != null) {
    await secureStorage.setPinFailedAttempts(failedAttempts);
    await prefs.remove('pinFailedAttempts');
  }

  final lockedUntil = prefs.getString('pinLockedUntil');
  if (lockedUntil != null) {
    final parsed = DateTime.tryParse(lockedUntil);
    if (parsed != null) await secureStorage.setPinLockedUntil(parsed);
    await prefs.remove('pinLockedUntil');
  }

  // Clean up legacy isPinEnabled flag (now derived from PIN hash existence)
  await prefs.remove('isPinEnabled');
}
