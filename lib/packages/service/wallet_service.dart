import 'dart:async';

import 'package:bip39/bip39.dart' as bip39;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/bitbox_address_unavailable_exception.dart';
import 'package:realunit_wallet/packages/storage/database.dart' show WalletInfo;
import 'package:realunit_wallet/packages/wallet/exceptions/wallet_already_exists_exception.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/wallet_switch_cancelled_exception.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:web3dart/web3dart.dart';

/// Proof of one [WalletService.ensureCurrentWalletUnlocked] call. Pass it to
/// [WalletService.lockCurrentWallet] exactly once. Holds compare by identity,
/// so only the instance the service handed out releases anything.
class WalletUnlockHold {
  WalletUnlockHold._();

  /// A hold for test doubles of [WalletService]; the real service ignores it.
  @visibleForTesting
  WalletUnlockHold.forTest();
}

class WalletService {
  final WalletRepository _repository;
  final SettingsRepository _settingsRepository;
  final BitboxService _bitboxService;
  final AppStore _appStore;

  /// Auto-lock 60 s after each unlock, regardless of subsequent activity. The
  /// timer is armed in [ensureCurrentWalletUnlocked] and is NOT reset by user
  /// interaction — it caps the maximum lifetime of the in-memory mnemonic
  /// after an explicit unlock, not an idle window. Sized to comfortably
  /// outlast a normal sign-then-broadcast round-trip.
  static const Duration _postUnlockLockTimeout = Duration(seconds: 60);

  /// Cancellation guard for the post-unlock timer so a lock-during-test or a
  /// concurrent explicit lock doesn't double-fire.
  Timer? _postUnlockLockTimer;

  /// The holds of the unlocked-wallet contract that are still active. Each
  /// [ensureCurrentWalletUnlocked] call adds its own [WalletUnlockHold], and
  /// the matching [lockCurrentWallet] removes exactly that hold — the wallet
  /// only flips back to a view-wallet once the last hold is gone. Closes the
  /// race where flow A locks between flow B's ensure and its sign, leaving B
  /// with a [SoftwareViewWallet] mid-flight and an [UnsupportedError] from the
  /// locked-credentials sentinel. [forceLockCurrentWallet] clears the set, so
  /// a dropped hold releases nothing later: it can neither lock the wallet
  /// under a newer holder nor keep a newer holder's release from locking it.
  final Set<WalletUnlockHold> _activeHolds = {};

  /// True while [deleteCurrentWallet] runs; no unlock may start meanwhile.
  bool _deleting = false;

  /// Shared future for the currently-in-flight unlock, so two overlapping
  /// [ensureCurrentWalletUnlocked] calls reuse the same DB read + AES-GCM
  /// decrypt instead of triggering it twice. Cleared in `finally` so the
  /// next post-lock ensure starts a fresh unlock.
  Future<SoftwareWallet>? _unlockInFlight;

  /// Stops the balance sync of a wallet that is being deleted.
  final BalanceService _balanceService;

  WalletService(
    this._bitboxService,
    this._repository,
    this._settingsRepository,
    this._appStore,
    this._balanceService,
  );

  /// Generates a fresh bip39 mnemonic and returns a [SoftwareWallet] that
  /// is **not yet persisted** — `id` is the `0` sentinel and no row has
  /// been written to `walletInfos`. Pair with [commitGeneratedWallet] once
  /// the user has confirmed the seed (e.g. via the verify-seed quiz) so the
  /// encrypted mnemonic only lands on disk for seeds the user has actually
  /// kept. Prevents N+1 encrypted-seed rows from accumulating when the
  /// onboarding cubit regenerates the mnemonic on every `hidden` cycle.
  Future<SoftwareWallet> generateUncommittedSeedWallet(String name) async {
    final mnemonic = bip39.generateMnemonic();
    return SoftwareWallet(0, name, mnemonic);
  }

  /// Persists a [draft] [SoftwareWallet] returned from
  /// [generateUncommittedSeedWallet] into `walletInfos` (encrypted seed +
  /// cached address) and returns a new [SoftwareWallet] carrying the
  /// DB-assigned id. The draft is expected to carry the `0` sentinel id; a
  /// different id indicates a misuse (commit called on an already-persisted
  /// wallet) — surfaced via [assert] in dev and tolerated in release by
  /// re-using the draft's seed.
  ///
  /// Throws a [WalletAlreadyExistsException] and writes nothing while a current wallet exists:
  /// a new wallet is only set up after the existing one was removed.
  Future<SoftwareWallet> commitGeneratedWallet(SoftwareWallet draft) async {
    assert(
      draft.id == 0,
      'commitGeneratedWallet expects an uncommitted draft (id == 0); '
      'got id=${draft.id} — likely double-commit or wrong caller.',
    );
    _ensureNoCurrentWallet();
    return _persistSoftwareWallet(draft.name, draft.seed);
  }

  /// Throws a [WalletAlreadyExistsException] while a current wallet exists.
  void _ensureNoCurrentWallet() {
    if (hasWallet()) throw const WalletAlreadyExistsException();
  }

  /// Generate-and-commit convenience for callers that persist immediately
  /// (e.g. [restoreWallet]). Onboarding callers should NOT use this — they
  /// must call [generateUncommittedSeedWallet] and defer [commitGeneratedWallet]
  /// until the user has confirmed the seed, otherwise every regenerate on
  /// `hidden` writes an undeletable encrypted-seed row to `walletInfos`.
  Future<SoftwareWallet> createSeedWallet(String name) async {
    final draft = await generateUncommittedSeedWallet(name);
    return commitGeneratedWallet(draft);
  }

  /// [createBitboxWallet] for the first wallet of the app (the pairing on the
  /// welcome screen). Throws a [WalletAlreadyExistsException] and does not talk to the device
  /// while a current wallet exists.
  Future<BitboxWallet> createInitialBitboxWallet(String name) async {
    _ensureNoCurrentWallet();
    return createBitboxWallet(name);
  }

  /// Wallet step of a BitBox pairing.
  ///
  /// Without a current wallet it stores a new BitBox view wallet and makes it
  /// the current one. With a current wallet (reconnecting the device, e.g.
  /// from the reconnect sheet or the KYC pages) it stores nothing: it returns
  /// the current wallet when that is a BitBox wallet with the address the
  /// device reports, and throws a [WalletAlreadyExistsException] otherwise.
  Future<BitboxWallet> createBitboxWallet(String name) async {
    // [BitboxService.getEthAddress] already retries the transient empty read
    // the SDK produces when it coerces a native `null` into `""` (its
    // `return result ?? ''` transport boundary) and throws on a persistent
    // one. The format guard below is defence-in-depth — it also rejects the
    // rarer non-empty-but-malformed read before `EthereumAddress.fromHex`
    // would crash the dashboard build on the next launch.
    final rawAddress = await _bitboxService.getEthAddress();
    if (!_isValidEthAddress(rawAddress)) {
      throw const BitboxAddressUnavailableException();
    }
    final address = _checksummed(rawAddress);
    final currentId = _settingsRepository.currentWalletId;
    if (currentId != null) return _currentBitboxWalletFor(currentId, address);
    final walletId = await _repository.createViewWallet(name, WalletType.bitbox, address);
    await setCurrentWallet(walletId);
    return BitboxWallet(walletId, name, address, _bitboxService);
  }

  /// The one path that stores a second wallet: a BitBox kept beside the
  /// current software wallet. It is separate from the wallet setup
  /// ([createInitialBitboxWallet], [restoreWallet], [commitGeneratedWallet]),
  /// which keeps refusing to run while a wallet exists.
  ///
  /// Requires a current software wallet that is the only stored one apart from
  /// BitBox rows; it checks this before it talks to the device, otherwise it
  /// throws a [WalletAlreadyExistsException] and writes nothing. Beside a
  /// software row an older app version left behind the BitBox would not be a
  /// pair ([hasOtherWallet]): deleting it would then take the software
  /// wallet's key along.
  ///
  /// The address the device reports is remembered as the paired BitBox
  /// ([SettingsRepository.pairedBitboxAddress]); only that BitBox counts as the
  /// second wallet. The pairing can be repeated, e.g. after the user left it
  /// once the row was stored: a stored BitBox with the reported address is
  /// returned as it is, otherwise one without a usable address gets the
  /// address. Another BitBox beside a paired one throws a
  /// [WalletAlreadyExistsException]; a BitBox row that was never paired here is
  /// left alone.
  ///
  /// Same address read and validation as [createBitboxWallet]; the address is
  /// stored in its EIP-55 form. Does **not** call [setCurrentWallet], so the
  /// software wallet stays current.
  Future<BitboxWallet> addBitboxWallet(String name) async {
    await _bitboxRowsForPairing();
    final rawAddress = await _bitboxService.getEthAddress();
    if (!_isValidEthAddress(rawAddress)) {
      throw const BitboxAddressUnavailableException();
    }
    final address = _checksummed(rawAddress);
    // Checked again after the device read: the stored wallets may have
    // changed while the user confirmed on the device.
    final rows = await _bitboxRowsForPairing(newAddress: address);
    if (rows.any((info) => _isPairedBitbox(info) && !_sameAddress(info.address, address))) {
      throw const WalletAlreadyExistsException();
    }
    final same = rows.where((info) => _sameAddress(info.address, address)).firstOrNull;
    // Before the row: a row without it would not count as the second wallet.
    await _settingsRepository.savePairedBitboxAddress(address);
    if (same != null) return BitboxWallet(same.id, same.name, address, _bitboxService);
    final unusable = rows.where(_isUnusableBitbox).firstOrNull;
    if (unusable != null) {
      await _repository.updateAddress(unusable.id, address);
      return BitboxWallet(unusable.id, unusable.name, address, _bitboxService);
    }
    final walletId = await _repository.createViewWallet(name, WalletType.bitbox, address);
    return BitboxWallet(walletId, name, address, _bitboxService);
  }

  /// The BitBox rows stored beside the current software wallet. Throws a
  /// [WalletAlreadyExistsException] when the stored rows allow no pairing
  /// beside it, or when [newAddress] is the software wallet's own.
  Future<List<WalletInfo>> _bitboxRowsForPairing({String? newAddress}) async {
    final currentId = _settingsRepository.currentWalletId;
    final infos = await _repository.listWalletInfos();
    final current = infos.where((info) => info.id == currentId).firstOrNull;
    final others = infos.where((info) => info.id != currentId).toList();
    if (current == null ||
        WalletType.values[current.type] != WalletType.software ||
        (newAddress != null && _sameAddress(current.address, newAddress)) ||
        others.any((info) => WalletType.values[info.type] != WalletType.bitbox)) {
      throw const WalletAlreadyExistsException();
    }
    return others;
  }

  /// A BitBox row an older app version stored without a usable address. Beside
  /// another wallet it counts as not paired: opening it would crash, and
  /// [addBitboxWallet] gives it its address.
  static bool _isUnusableBitbox(WalletInfo info) =>
      WalletType.values[info.type] == WalletType.bitbox && !_isValidEthAddress(info.address);

  static bool _sameAddress(String a, String b) => a.toLowerCase() == b.toLowerCase();

  /// Whether [info] is the BitBox the user paired beside the software wallet.
  bool _isPairedBitbox(WalletInfo info) {
    final paired = _settingsRepository.pairedBitboxAddress;
    return paired != null &&
        WalletType.values[info.type] == WalletType.bitbox &&
        _sameAddress(info.address, paired);
  }

  /// Whether the current wallet has a BitBox kept beside a software wallet
  /// ([addBitboxWallet]), so deleting the current wallet with the hidden
  /// entries on leaves that other wallet behind.
  ///
  /// Only the one software row and the BitBox the user paired beside it, one of
  /// them current, count. Rows an older app version left on the device (an
  /// earlier delete that kept the row, an onboarding that stored a row per
  /// attempt) never do: no shares move to them, and with them the delete
  /// removes every wallet as before.
  Future<bool> hasOtherWallet() async => await _pairIn(await _repository.listWalletInfos()) != null;

  /// The software wallet and the BitBox paired beside it when one of them is
  /// the current wallet, or null. The one rule for the list, the move, the
  /// reconnect and the delete. Beside a current BitBox the software row counts
  /// only while the seed key exists: without it nothing could sign with that
  /// row.
  Future<({WalletInfo software, WalletInfo bitbox})?> _pairIn(List<WalletInfo> infos) async {
    final currentId = _settingsRepository.currentWalletId;
    final current = infos.where((info) => info.id == currentId).firstOrNull;
    final software = infos
        .where((info) => WalletType.values[info.type] == WalletType.software)
        .toList();
    if (current == null || software.length != 1) return null;
    final bitbox = current.id == software.single.id
        ? infos.where(_isPairedBitbox).firstOrNull
        : current;
    if (bitbox == null || !_isPairedBitbox(bitbox)) return null;
    if (bitbox.id == currentId && !await _repository.hasSeedKey()) return null;
    return (software: software.single, bitbox: bitbox);
  }

  /// The paired BitBox of the current wallet: the current row when it is a
  /// BitBox, otherwise the BitBox kept beside the current software wallet
  /// ([hasOtherWallet]: the one the user paired). Rows an older app version left
  /// on the device never count, and no software row is read, so no mnemonic is
  /// decrypted.
  /// Does not create a row and does not change the current wallet.
  /// Throws [StateError] with message `No paired BitBox` when none exists.
  /// Throws [BitboxAddressMismatchException] when the connected device's
  /// address is not the stored one; the device is detached first.
  Future<BitboxWallet> existingBitboxWallet() async {
    final found = await _pairedBitboxInfo();
    if (found == null) {
      throw StateError('No paired BitBox');
    }
    final derived = await _bitboxService.getEthAddress();
    if (!_isValidEthAddress(derived) || derived.toLowerCase() != found.address.toLowerCase()) {
      await _bitboxService.detachConnectedDevice();
      throw const BitboxAddressMismatchException();
    }
    return BitboxWallet(found.id, found.name, found.address, _bitboxService);
  }

  /// The row [existingBitboxWallet] resolves, or null.
  Future<WalletInfo?> _pairedBitboxInfo() async {
    final currentId = _settingsRepository.currentWalletId;
    final infos = await _repository.listWalletInfos();
    final current = infos.where((info) => info.id == currentId).firstOrNull;
    if (current != null && WalletType.values[current.type] == WalletType.bitbox) return current;
    return (await _pairIn(infos))?.bitbox;
  }

  /// The stored wallets of the user as [AWallet]s, via the same switch as
  /// [getWalletById]: the software wallet and the BitBox paired beside it
  /// ([hasOtherWallet]), or else the current wallet. Beside a current software
  /// wallet the other rows that allow no pairing ([addBitboxWallet]) are listed
  /// too, so no screen offers it. A current BitBox row without a usable address
  /// is left out: opening it would crash. A software row always becomes a
  /// [SoftwareViewWallet], never a decrypted seed: a legacy row without an
  /// address gets its address backfilled by [getWalletById], and only that
  /// address is kept.
  Future<List<AWallet>> listWallets() async {
    final currentId = _settingsRepository.currentWalletId;
    final infos = await _repository.listWalletInfos();
    final pair = await _pairIn(infos);
    final current = infos.where((info) => info.id == currentId).firstOrNull;
    final besideSoftware =
        current != null && WalletType.values[current.type] == WalletType.software;
    final listed = pair != null
        ? infos.where((info) => info.id == pair.software.id || info.id == pair.bitbox.id)
        : infos.where(
            (info) =>
                info.id == currentId ||
                (besideSoftware && WalletType.values[info.type] != WalletType.bitbox),
          );
    final wallets = <AWallet>[];
    for (final info in listed.where((info) => !_isUnusableBitbox(info))) {
      final wallet = await getWalletById(info.id);
      wallets.add(
        wallet is SoftwareWallet
            ? SoftwareViewWallet(
                wallet.id,
                wallet.name,
                wallet.currentAccount.primaryAddress.address.hexEip55,
              )
            : wallet,
      );
    }
    return wallets;
  }

  /// Makes [id] the current wallet. Locks an in-memory [SoftwareWallet] the
  /// same way [lockCurrentWallet] does, then clears the session cache so the
  /// next authenticated call signs as the new address.
  ///
  /// [mayStore] is called synchronously right before [id] is stored; when it
  /// returns false nothing is stored and a [WalletSwitchCancelledException] is
  /// thrown, so the current wallet stays as it was.
  Future<AWallet> switchCurrentWallet(int id, {bool Function()? mayStore}) async {
    // The mnemonic of the wallet the user leaves must not stay in memory.
    forceLockCurrentWallet();
    // Read the row first: a row that cannot be read leaves the current
    // wallet as it was instead of pointing it at a wallet nobody loaded.
    final wallet = await getWalletById(id);
    await _appStore.sessionCache.clear();
    if (mayStore != null && !mayStore()) throw const WalletSwitchCancelledException();
    await setCurrentWallet(id);
    return wallet;
  }

  /// The current wallet [id] when it is a BitBox wallet stored with [address];
  /// throws a [WalletAlreadyExistsException] otherwise.
  Future<BitboxWallet> _currentBitboxWalletFor(int id, String address) async {
    final info = await _repository.getWalletInfo(id);
    if (info == null ||
        WalletType.values[info.type] != WalletType.bitbox ||
        info.address.toLowerCase() != address.toLowerCase()) {
      throw const WalletAlreadyExistsException();
    }
    return BitboxWallet(info.id, info.name, info.address, _bitboxService);
  }

  /// The EIP-55 form of a BitBox address that passed [_isValidEthAddress].
  /// Every BitBox address is stored in this one form, whatever casing the
  /// device reports, so stored addresses compare and display the same way.
  /// Lower-casing first lets a read with a broken checksum through: the
  /// device, not the casing, is the source of the address.
  static String _checksummed(String address) =>
      EthereumAddress.fromHex(address.toLowerCase()).hexEip55;

  /// True when [address] parses as a canonical 20-byte Ethereum address.
  ///
  /// Uses the same web3dart parser that every wallet credential class relies on
  /// so the validity boundary here matches exactly the one that would otherwise
  /// throw deep in the dashboard build. An empty string fails fast through the
  /// [FormatException]/[ArgumentError] catch — no need to special-case it.
  static bool _isValidEthAddress(String address) {
    try {
      EthereumAddress.fromHex(address);
      return true;
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }

  /// Non-throwing probe used at app load to decide whether the current wallet
  /// is a BitBox row that was persisted with an empty/invalid address (the
  /// pre-fix data corruption). Returns false for software/debug wallets, for a
  /// missing current id, for an absent row, and for a BitBox row whose address
  /// parses cleanly — i.e. it only flags the rows that would crash the
  /// dashboard build, leaving every healthy wallet on the normal load path.
  Future<bool> currentWalletNeedsAddressRecovery() async {
    final id = _settingsRepository.currentWalletId;
    if (id == null) return false;
    final info = await _repository.getWalletInfo(id);
    if (info == null) return false;
    return _isUnusableBitbox(info);
  }

  /// Re-derives the ETH address from a freshly re-paired BitBox and backfills it
  /// onto the current wallet row, replacing the empty/invalid one. This is local
  /// crypto/device recovery — the address is a deterministic function of the
  /// device, not account state owned by the API — so it does not belong behind a
  /// network round-trip. Throws [BitboxAddressUnavailableException] if the device
  /// still returns an unusable address so the recovery UI can retry rather than
  /// re-persist the corruption. Throws a [StateError] when the current wallet
  /// is no BitBox: a device address must never land on another wallet's row.
  Future<BitboxWallet> healCurrentBitboxAddress() async {
    final id = _settingsRepository.currentWalletId!;
    final info = (await _repository.getWalletInfo(id))!;
    if (WalletType.values[info.type] != WalletType.bitbox) {
      throw StateError('The current wallet is no BitBox');
    }
    // Shares the retry + empty-guard boundary with createBitboxWallet; the
    // format check stays as defence-in-depth (see that method).
    final rawAddress = await _bitboxService.getEthAddress();
    if (!_isValidEthAddress(rawAddress)) {
      throw const BitboxAddressUnavailableException();
    }
    final address = _checksummed(rawAddress);
    await _repository.updateAddress(id, address);
    return BitboxWallet(id, info.name, address, _bitboxService);
  }

  /// Persists a user-supplied seed phrase immediately — the user typed an
  /// existing mnemonic, so there is no verify-seed quiz to gate the write
  /// behind. Deferring would not help: the seed is already known and the
  /// user expects to land on the dashboard on `restore` success.
  ///
  /// Throws a [WalletAlreadyExistsException] and writes nothing while a current wallet exists.
  Future<SoftwareWallet> restoreWallet(String name, String seed) async {
    _ensureNoCurrentWallet();
    final wallet = await _persistSoftwareWallet(name, seed);
    await _settingsRepository.saveCurrentWalletId(wallet.id);
    return wallet;
  }

  /// Builds the BIP32 wallet once to derive the public address, then persists
  /// `(encryptedSeed, address)` so app-start can render the dashboard from the
  /// cached address without re-running the derivation.
  Future<SoftwareWallet> _persistSoftwareWallet(String name, String seed) async {
    final fullWallet = SoftwareWallet(0, name, seed);
    final address = fullWallet.currentAccount.primaryAddress.address.hexEip55;
    final id = await _repository.createWallet(name, WalletType.software, seed, address);
    return SoftwareWallet(id, name, seed);
  }

  Future<DebugWallet> createDebugWallet(String address) async {
    final walletId = await _repository.createViewWallet('Debug', WalletType.debug, address);
    await _settingsRepository.saveCurrentWalletId(walletId);
    return DebugWallet(walletId, 'Debug', address);
  }

  /// Loads a wallet using only what's persisted in clear text — for software
  /// wallets this means a [SoftwareViewWallet] (address only, no mnemonic in
  /// memory). Use [unlockWalletById] when the private key is actually needed.
  Future<AWallet> getWalletById(int id) async {
    final info = (await _repository.getWalletInfo(id))!;
    final walletType = WalletType.values[info.type];
    switch (walletType) {
      case WalletType.software:
        // Legacy rows created before address-caching landed have an empty
        // address column — decrypt the mnemonic this one time, persist the
        // derived address back to the row, then keep using the fast path on
        // subsequent loads.
        if (info.address.isEmpty) {
          final unlocked = (await _repository.getUnlockedWalletById(id))!;
          final wallet = SoftwareWallet(unlocked.id, unlocked.name, unlocked.seed);
          await _repository.updateAddress(
            id,
            wallet.currentAccount.primaryAddress.address.hexEip55,
          );
          return wallet;
        }
        return SoftwareViewWallet(info.id, info.name, info.address);
      case WalletType.bitbox:
        return BitboxWallet(info.id, info.name, info.address, _bitboxService);
      case WalletType.debug:
        return DebugWallet(info.id, info.name, info.address);
    }
  }

  /// Decrypts the mnemonic and returns a [SoftwareWallet] ready to sign.
  /// Throws if the wallet type is not software.
  Future<SoftwareWallet> unlockWalletById(int id) async {
    final info = (await _repository.getUnlockedWalletById(id))!;
    if (WalletType.values[info.type] != WalletType.software) {
      throw StateError('unlockWalletById called for non-software wallet');
    }
    return SoftwareWallet(info.id, info.name, info.seed);
  }

  Future<void> setCurrentWallet(int walletId) async =>
      await _settingsRepository.saveCurrentWalletId(walletId);

  Future<AWallet> getCurrentWallet() async {
    final id = _settingsRepository.currentWalletId!;
    return getWalletById(id);
  }

  Future<SoftwareWallet> unlockCurrentWallet() async {
    final id = _settingsRepository.currentWalletId!;
    return unlockWalletById(id);
  }

  /// Promotes the currently loaded wallet from [SoftwareViewWallet] (address
  /// only) to a fully unlocked [SoftwareWallet] (mnemonic in memory) so the
  /// next sign operation can run. No-op for wallets that aren't locked.
  ///
  /// Owning the lifecycle here — instead of behind a callback wired onto
  /// [AppStore] — keeps the latter as a pure state container.
  ///
  /// Every call that returns normally returns a new [WalletUnlockHold];
  /// callers must pass it to exactly one [lockCurrentWallet] in a finally so
  /// concurrent sign flows don't tear the unlocked state out from under each
  /// other. A call that throws holds nothing, so the caller has nothing to
  /// release.
  Future<WalletUnlockHold> ensureCurrentWalletUnlocked() async {
    // Checked before the hold exists, so a refused caller holds nothing.
    if (_deleting) throw StateError('The wallet is being deleted');
    final hold = WalletUnlockHold._();
    _activeHolds.add(hold);
    try {
      await _unlockForHolder();
    } catch (_) {
      // A no-op when a force lock already dropped the hold.
      _activeHolds.remove(hold);
      rethrow;
    }
    return hold;
  }

  Future<void> _unlockForHolder() async {
    // Tracks whether THIS call's unlock landed in [AppStore.wallet]. When a
    // lock during the flight (the last hold's release, or a force lock)
    // invalidates the slot, the write is skipped and arming the post-unlock
    // timer would just point at a [SoftwareViewWallet] — `_lockWalletInPlace`
    // would safely no-op via `is! SoftwareWallet`, so it's dead work, not a
    // correctness bug. Skip the arm in that case.
    var landedInStore = false;
    if (_appStore.wallet is SoftwareViewWallet) {
      // Coalesce overlapping unlocks onto a single in-flight future so we
      // don't hammer the DB and re-run AES-GCM for every concurrent caller.
      final inFlight = _unlockInFlight ??= unlockCurrentWallet();
      try {
        final unlocked = await inFlight;
        // If the wallet was locked while this unlock was in flight (the last
        // hold's [lockCurrentWallet], or [forceLockCurrentWallet] on
        // background or delete), the slot was invalidated
        // (`_unlockInFlight = null`). Skip the write so the mnemonic doesn't
        // resurface in [AppStore.wallet] after that lock.
        if (identical(_unlockInFlight, inFlight)) {
          _appStore.wallet = unlocked;
          landedInStore = true;
        }
      } finally {
        // Only the caller that started the unlock clears the slot; later
        // joiners observe the field already nulled and skip the clear.
        if (identical(_unlockInFlight, inFlight)) _unlockInFlight = null;
      }
    } else {
      // Wallet was already unlocked (a previous holder's write is still in
      // place). Re-arming the safety net is the right call — extends the
      // 60 s window for the joining holder.
      landedInStore = true;
    }
    // Safety net: if a caller forgets to call lockCurrentWallet() after the
    // sign, drop the mnemonic anyway once the post-unlock window elapses. The
    // reviewer flagged "user signs once then leaves the app foregrounded" —
    // that path now caps at [_postUnlockLockTimeout]. Skip the arm when the
    // intervening lock invalidated our write: the timer would just fire
    // against a view-wallet (no-op) and we'd be doing dead work.
    if (landedInStore) _schedulePostUnlockLock();
  }

  /// Replaces the in-memory [SoftwareWallet] with its lock-screen-safe
  /// [SoftwareViewWallet] counterpart, dropping the mnemonic. Called after a
  /// sign operation completes so the private key isn't kept resident for the
  /// rest of the foreground session. No-op for wallet types that don't hold
  /// a mnemonic, and no-op when no wallet has been loaded yet.
  ///
  /// Releases [hold] — a second concurrent caller still holding the unlocked
  /// contract keeps the wallet unlocked. A hold that was already released, or
  /// that [forceLockCurrentWallet] dropped, releases nothing. The 60s safety
  /// net and the background lock run through [forceLockCurrentWallet]
  /// instead so they can bypass the holds.
  Future<void> lockCurrentWallet(WalletUnlockHold hold) async {
    if (!_activeHolds.remove(hold)) return;
    if (_activeHolds.isNotEmpty) return;
    // Pre-load guard: a sign flow cannot have unlocked a wallet that was never
    // loaded into [AppStore.wallet], so there is nothing to lock.
    if (!_appStore.isWalletLoaded) return;
    _releaseUnlockState();
    _lockWalletInPlace();
  }

  /// Replaces the unlocked wallet held in [AppStore.wallet] with its view
  /// form now, whatever the number of active holders. Used when the app goes
  /// to the background, when the wallet is deleted and by the 60 s safety
  /// net. A pending unlock is discarded so it cannot write the unlocked
  /// wallet back, and the post-unlock timer is cancelled.
  ///
  /// It does not reach copies made before the call: a sign flow that already
  /// took its credentials from the wallet keeps them until it finishes, and
  /// the recovery-phrase page keeps the phrase it shows while it is open.
  /// Holders that unlock afterwards see the locked wallet and unlock again.
  /// Every active hold is dropped, so the dropped holders' later
  /// [lockCurrentWallet] calls release nothing: they do not lock the wallet
  /// under a holder that unlocked after this call, and a dropped holder that
  /// never releases does not keep a later holder's release from locking it.
  void forceLockCurrentWallet() {
    _activeHolds.clear();
    _releaseUnlockState();
    if (!_appStore.isWalletLoaded) return;
    _lockWalletInPlace();
  }

  void _releaseUnlockState() {
    // Invalidate any in-flight unlock so its resolution doesn't write the
    // unlocked [SoftwareWallet] back into [AppStore.wallet] after this lock.
    _unlockInFlight?.ignore();
    _unlockInFlight = null;
    _postUnlockLockTimer?.cancel();
    _postUnlockLockTimer = null;
  }

  /// Hard cap on the in-memory mnemonic lifetime: a stuck holder can't keep
  /// the key resident past the safety window.
  void _schedulePostUnlockLock() {
    _postUnlockLockTimer?.cancel();
    _postUnlockLockTimer = Timer(_postUnlockLockTimeout, forceLockCurrentWallet);
  }

  void _lockWalletInPlace() {
    final current = _appStore.wallet;
    if (current is! SoftwareWallet) return;
    final address = current.currentAccount.primaryAddress.address.hexEip55;
    _appStore.wallet = SoftwareViewWallet(current.id, current.name, address);
  }

  /// Shared delete path of "Delete wallet", "Forgot PIN" (both through
  /// `WalletWipeService.wipe`) and the BitBox recovery cancel.
  ///
  /// Without [hardwareWalletEntries] (every build today, see
  /// `SettingsPage.hardwareWalletEntries`) this is the delete of the app
  /// before the feature: the current row and every copy of the mnemonic key
  /// go, the current id is removed and this returns null, whatever other rows
  /// an older app version left on the device.
  ///
  /// With [hardwareWalletEntries], and only while the current wallet has a
  /// BitBox kept beside a software wallet ([hasOtherWallet]), only the
  /// current row goes; the mnemonic key stays while the software row remains,
  /// [SettingsRepository.currentWalletId] points at the other wallet and its
  /// id is returned. Any other set of rows takes the delete above.
  ///
  /// [walletId] names the wallet the user confirmed: when another one is the
  /// current wallet, nothing is deleted and a [StateError] is thrown.
  Future<int?> deleteCurrentWallet({bool hardwareWalletEntries = false, int? walletId}) async {
    final id = _settingsRepository.currentWalletId!;
    if (walletId != null && walletId != id) {
      throw StateError('The wallet to delete is not the current wallet');
    }
    final pair = hardwareWalletEntries
        ? await _pairIn(await _repository.listWalletInfos())
        : null;
    final remainingId = pair == null
        ? null
        : (pair.software.id == id ? pair.bitbox.id : pair.software.id);
    _deleting = true;
    final syncedAddress = _appStore.isWalletLoaded ? _appStore.primaryAddress : null;
    try {
      // The deleted wallet's balance must not be fetched or stored again.
      if (syncedAddress != null) _balanceService.stopSync(syncedAddress);
      // The mnemonic of a wallet that is being deleted must not stay in memory.
      forceLockCurrentWallet();
      // Full purge (seed row + mnemonic key), not an account-only delete — so
      // no recoverable seed survives delete.
      //
      // The wallet that stays becomes the current one first: an app that is
      // killed during the purge must not start again with the id of a deleted
      // row while the other wallet's row and key are still there.
      if (remainingId != null) await _settingsRepository.saveCurrentWalletId(remainingId);
      try {
        await _repository.purgeWallet(id, keepSeedKeyForOtherWallet: remainingId != null);
      } catch (_) {
        // A purge that failed before the wallet row was deleted leaves the
        // wallet in place: it stays the current one and its balance is kept up
        // to date. A purge that deleted the row and failed later leaves no
        // wallet to sync.
        if ((syncedAddress != null || remainingId != null) && await _isWalletStored(id)) {
          if (remainingId != null) await _settingsRepository.saveCurrentWalletId(id);
          if (syncedAddress != null) _balanceService.startSync(syncedAddress);
        }
        rethrow;
      }
      if (remainingId == null) await _settingsRepository.removeCurrentWalletId();
      // No pair is left, whichever wallet went.
      if (_settingsRepository.pairedBitboxAddress != null) {
        await _settingsRepository.removePairedBitboxAddress();
      }
      return remainingId;
    } finally {
      _deleting = false;
      // Again, for an unlock that was already in the repository when the
      // delete started.
      forceLockCurrentWallet();
    }
  }

  /// Whether the wallet row [id] still exists; false when that cannot be read.
  Future<bool> _isWalletStored(int id) async {
    try {
      return await _repository.getWalletInfo(id) != null;
    } catch (_) {
      return false;
    }
  }

  bool hasWallet() => _settingsRepository.currentWalletId != null;

  /// Whether seed-key material is stored that no stored wallet needs (see
  /// [WalletRepository.hasOrphanedSeedKeys]).
  Future<bool> hasOrphanedSeedKeys() => _repository.hasOrphanedSeedKeys();

  /// Removes seed-key material that no stored wallet needs (see
  /// [WalletRepository.discardOrphanedSeedKeys]). Returns whether a binding was
  /// removed.
  Future<bool> discardOrphanedSeedKeys() => _repository.discardOrphanedSeedKeys();

  /// Removes all seed-key material when no stored wallet holds a seed, also
  /// without a stored binding (see
  /// [WalletRepository.clearSeedKeysWithoutSeedWallet]). Returns whether
  /// anything was deleted.
  Future<bool> clearSeedKeysWithoutSeedWallet() => _repository.clearSeedKeysWithoutSeedWallet();

  /// Whether a current wallet id is stored and its wallet row exists. False
  /// when the id is left over without its row (the wallet database does not
  /// move with a device backup, the stored id does).
  Future<bool> currentWalletExists() async {
    final id = _settingsRepository.currentWalletId;
    if (id == null) return false;
    return await _repository.getWalletInfo(id) != null;
  }

  bool validateSeed(String seed) => bip39.validateMnemonic(seed);
}
