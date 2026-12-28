import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

/// Deletes the current wallet, and with the hidden entries also the wallet
/// paired beside it, together with the PIN that protects them, for "Forgot PIN"
/// and "Delete wallet" of the last wallet. Rows an older app version left on
/// the device stay, as before.
///
/// The wallet goes first and the PIN last, and a marker in secure storage
/// spans both steps. A wipe that stops part-way (the app is closed, the
/// process dies, a delete fails) therefore never leaves a wallet without its
/// PIN: either the PIN still guards the wallet, or [finishPending] completes
/// the wipe on the next start, before any screen is shown.
class WalletWipeService {
  WalletWipeService(this._secureStorage, this._walletService, this._settingsRepository);

  final SecureStorage _secureStorage;
  final WalletService _walletService;
  final SettingsRepository _settingsRepository;

  /// Without [hardwareWalletEntries] (every caller today) the current wallet
  /// goes as before the feature. With it, a BitBox kept beside the software
  /// wallet goes too (`WalletService.deleteCurrentWallet` then returns the
  /// other wallet, which becomes current and is deleted next).
  Future<void> wipe({bool hardwareWalletEntries = false}) async {
    await _secureStorage.setWalletWipePending();
    // The PIN protects both wallets of a pair, so each of them goes before the
    // PIN. Without the hidden entries the first delete clears the current id,
    // so this runs once.
    while (_walletService.hasWallet()) {
      await _walletService.deleteCurrentWallet(hardwareWalletEntries: hardwareWalletEntries);
    }
    // All seed-key material, including the hardware keys, whenever no stored
    // wallet holds a seed (also when no wallet id or binding is left, as after
    // an iOS reinstall or a clean-up cut off after the keychain copies were
    // deleted). Runs under the marker, so an interruption is finished on the
    // next start.
    await _walletService.clearSeedKeysWithoutSeedWallet();
    _settingsRepository.termsAccepted = false;
    await clearPendingReferralCode();
    await Future.wait([
      _secureStorage.deletePinHash(),
      _secureStorage.deleteBiometricEnabled(),
      _secureStorage.resetPinLockout(),
    ]);
    await _secureStorage.clearWalletWipePending();
  }

  /// Completes a wipe that an earlier run started and did not finish, and
  /// clears seed-key material that no stored wallet needs. Runs at app start
  /// before the PIN state and the wallet are read.
  ///
  /// On iOS the keychain (seed-key binding, PIN credential) outlives an
  /// uninstall, and a device backup restored on another phone brings the
  /// keychain and the stored wallet id but not the wallet database. The
  /// decision is taken from the stored state before anything is deleted: with
  /// such an orphaned binding and no existing current wallet, the whole
  /// left-over state (wallet id, PIN, biometric flag, lockout, seed-key
  /// material) goes through [wipe], whose marker makes an interrupted run
  /// finish on the next start, so the app starts cleanly at onboarding.
  /// Nothing is touched while a wallet row with a seed exists; a current
  /// wallet without a seed (BitBox) keeps its id and PIN and only loses the
  /// orphaned binding.
  Future<void> finishPending() async {
    if (await _secureStorage.isWalletWipePending()) await wipe();
    if (!await _walletService.hasOrphanedSeedKeys()) return;
    if (await _walletService.currentWalletExists()) {
      await _walletService.discardOrphanedSeedKeys();
    } else {
      await wipe();
    }
  }
}
