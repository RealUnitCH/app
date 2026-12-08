import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

/// Deletes every stored wallet together with the PIN that protects them, for
/// "Forgot PIN" and "Delete wallet" of the last wallet.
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
    // The PIN protects every stored wallet (a BitBox kept beside the software
    // wallet included), so each of them goes before the PIN.
    while (_walletService.hasWallet()) {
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

  /// Completes a wipe that an earlier run started and did not finish. Runs at
  /// app start before the PIN state and the wallet are read.
  Future<void> finishPending() async {
    if (await _secureStorage.isWalletWipePending()) await wipe();
  }
}
