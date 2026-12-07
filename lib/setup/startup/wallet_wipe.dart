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
  /// removes seed-key material that no stored wallet needs (on iOS the keychain
  /// outlives an uninstall, the wallet database does not). Runs at app start
  /// before the PIN state and the wallet are read.
  Future<void> finishPending() async {
    if (await _secureStorage.isWalletWipePending()) await wipe();
    await _walletService.discardOrphanedSeedKeys();
  }
}
