import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/packages/storage/wallet_storage.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:web3dart/web3dart.dart';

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

  /// Returns the row id of an existing BitBox wallet with [address], or null.
  /// Used by the migration wizard to make committing a paired device idempotent.
  Future<int?> getBitboxWalletIdByAddress(String address) async {
    final normalizedAddress = _normalizedAddress(address);
    if (normalizedAddress == null) return null;
    final candidates = await _appDatabase.getWalletsByType(
      WalletType.bitbox.index,
    );
    for (final candidate in candidates) {
      if (_normalizedAddress(candidate.address) == normalizedAddress) {
        return candidate.id;
      }
    }
    return null;
  }

  String? _normalizedAddress(String address) {
    try {
      return EthereumAddress.fromHex(address).hexEip55;
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  /// Returns the wallet row with the encrypted seed *still encrypted*. Use this
  /// at app startup so we don't pay the mnemonic-decrypt / BIP32-derivation
  /// cost just to render the dashboard — the cached address is enough.
  Future<WalletInfo?> getWalletInfo(int id) => _appDatabase.getWalletById(id);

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
  Future<void> purgeWallet(int id) async {
    await _appDatabase.deleteWalletCompletely(id);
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
