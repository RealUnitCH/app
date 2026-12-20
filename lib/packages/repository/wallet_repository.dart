import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/packages/storage/wallet_storage.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';

class WalletRepository {
  final AppDatabase _appDatabase;
  final SeedKeyService _seedKeys;

  const WalletRepository(this._appDatabase, this._seedKeys);

  Future<int> createWallet(
    String name,
    WalletType type,
    String seed,
    String address,
  ) async {
    final encryptedSeed = await _encryptSeed(seed);
    return _appDatabase.insertWallet(name, encryptedSeed, address, type.index);
  }

  Future<int> createViewWallet(String name, WalletType type, String address) =>
      _appDatabase.insertWallet(name, '', address, type.index);

  /// Returns the wallet row with the encrypted seed *still encrypted*. Use this
  /// at app startup so we don't pay the mnemonic-decrypt / BIP32-derivation
  /// cost just to render the dashboard — the cached address is enough.
  Future<WalletInfo?> getWalletInfo(int id) => _appDatabase.getWalletById(id);

  Future<List<WalletInfo>> listWalletInfos() => _appDatabase.listWalletInfos();

  /// Backfills the address column for legacy software-wallet rows that were
  /// created before address-caching landed. After this runs once, subsequent
  /// loads of the same row stay on the fast view-wallet path.
  Future<void> updateAddress(int id, String address) =>
      _appDatabase.updateWalletAddress(id, address);

  /// Returns the wallet row with the seed decrypted. Only call this when the
  /// private key is actually needed (signing a sell, revealing the seed).
  Future<WalletInfo?> getUnlockedWalletById(int id) async {
    final info = await _appDatabase.getWalletById(id);
    if (info == null) return null;
    if (info.seed.isEmpty) return info;
    return _decryptWalletInfo(info);
  }

  Future<void> deleteWallet(int id) => _appDatabase.deleteWallet(id);

  /// Full purge for the user-facing delete: removes the encrypted-seed row AND
  /// every copy of the AES-GCM mnemonic key (unbound, PIN/device-bound and
  /// biometric), so no recoverable seed material remains on device.
  ///
  /// Only with [keepSeedKeyForOtherWallet] (a delete that keeps the BitBox or
  /// software wallet beside the deleted one, `WalletService.deleteCurrentWallet`)
  /// is the key kept while a software-wallet row remains, and a BitBox/debug
  /// row (empty seed) never removes it while another row exists — the
  /// software seed would become unreadable. Without it the key always goes,
  /// as before the feature, whatever rows an older app version left behind.
  Future<void> purgeWallet(int id, {bool keepSeedKeyForOtherWallet = false}) async {
    if (!keepSeedKeyForOtherWallet) {
      await _appDatabase.deleteWalletCompletely(id);
      await _seedKeys.deleteAll();
      return;
    }
    final info = await _appDatabase.getWalletById(id);
    await _appDatabase.deleteWalletCompletely(id);
    final remaining = await _appDatabase.listWalletInfos();
    final softwareRemains = remaining.any((row) => row.seed.isNotEmpty);
    if (softwareRemains) {
      return;
    }
    final deletedHadEmptySeed = info == null || info.seed.isEmpty;
    if (remaining.isNotEmpty && deletedHadEmptySeed) {
      return;
    }
    await _seedKeys.deleteAll();
  }

  /// Whether a seed-key binding is stored although no wallet holds a seed
  /// (left over by an iOS reinstall or a restored device backup). Reads only.
  Future<bool> hasOrphanedSeedKeys() async =>
      !await _appDatabase.hasSeedWallet && await _seedKeys.hasStoredBinding();

  /// Removes seed-key material left behind without any wallet that holds a
  /// seed (for example the keychain entries after an iOS reinstall). The key of
  /// an existing software wallet is never touched: its row holds the seed.
  /// Returns whether a binding was removed.
  Future<bool> discardOrphanedSeedKeys() async {
    if (await _appDatabase.hasSeedWallet) return false;
    return _seedKeys.discardOrphanedBinding();
  }

  /// Removes every copy of the seed key and both hardware keys when no stored
  /// wallet holds a seed, also when no binding is stored any more. For the
  /// wipe: a clean-up cut off after the keychain copies were deleted still
  /// removes the hardware keys on the next start. The key of an existing
  /// software wallet is never touched. Returns whether anything was deleted.
  Future<bool> clearSeedKeysWithoutSeedWallet() async {
    if (await _appDatabase.hasSeedWallet) return false;
    await _seedKeys.deleteAll();
    return true;
  }

  Future<WalletInfo> _decryptWalletInfo(WalletInfo info) async {
    final key = await _seedKeys.keyForDecrypt();
    final decryptedSeed = SecureStorage.decryptSeed(key, info.seed);
    return info.copyWith(seed: decryptedSeed);
  }

  Future<String> _encryptSeed(String seed) async {
    final key = await _seedKeys.keyForNewSeed();
    return SecureStorage.encryptSeed(key, seed);
  }
}
