import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

/// Deletes the current wallet together with the PIN that protects it, for
/// "Forgot PIN" and "Delete wallet".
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

  Future<void> wipe() async {
    await _secureStorage.setWalletWipePending();
    if (_walletService.hasWallet()) {
      await _walletService.deleteCurrentWallet();
    }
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
  /// keychain and the stored wallet id but not the wallet database. When such
  /// an orphaned binding is removed and no existing wallet is current, the
  /// rest of that left-over state goes with it through [wipe], so the app
  /// starts cleanly at onboarding. Nothing is touched while a wallet row with
  /// a seed exists; a current wallet without a seed (BitBox) keeps its id and
  /// PIN.
  Future<void> finishPending() async {
    if (await _secureStorage.isWalletWipePending()) await wipe();
    final discarded = await _walletService.discardOrphanedSeedKeys();
    if (discarded && !await _walletService.currentWalletExists()) await wipe();
  }
}
