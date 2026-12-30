import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/wallet_storage.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';

class _MockSeedKeyService extends Mock implements SeedKeyService {}

void main() {
  late AppDatabase db;
  late _MockSeedKeyService seedKeys;
  late WalletRepository repo;

  // Deterministic 256-bit AES-GCM key — content is irrelevant for the
  // round-trip assertions, only that the encrypt/decrypt static helpers
  // get the same bytes both ways.
  final mnemonicKey = Uint8List.fromList(List<int>.generate(32, (i) => i));

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    seedKeys = _MockSeedKeyService();
    repo = WalletRepository(db, seedKeys);

    when(() => seedKeys.keyForNewSeed()).thenAnswer((_) async => mnemonicKey);
    when(() => seedKeys.keyForDecrypt()).thenAnswer((_) async => mnemonicKey);
    when(() => seedKeys.deleteAll()).thenAnswer((_) async {});
  });

  tearDown(() async {
    await db.close();
  });

  const seed = 'test mnemonic words go here twelve total for a real bip39';
  const walletName = 'Primary';
  const address = '0xabCDeF0123456789abCDeF0123456789aBCDeF01';

  group('$WalletRepository', () {
    test('createWallet encrypts the seed before persisting it', () async {
      final id = await repo.createWallet(walletName, WalletType.software, seed, address);

      expect(id, greaterThan(0));

      final row = await db.getWalletById(id);
      expect(row, isNotNull);
      expect(row!.name, walletName);
      expect(row.address, address);
      expect(row.type, WalletType.software.index);
      // The stored seed must not be the plaintext: the whole point of
      // the encrypt step is that a leaked DB row doesn't equal the
      // mnemonic.
      expect(row.seed, isNot(equals(seed)));
      expect(row.seed, isNotEmpty);

      verify(() => seedKeys.keyForNewSeed()).called(1);
    });

    test('createViewWallet stores an empty seed and bypasses the seed key', () async {
      final id = await repo.createViewWallet(walletName, WalletType.software, address);

      expect(id, greaterThan(0));

      final row = await db.getWalletById(id);
      expect(row, isNotNull);
      expect(row!.name, walletName);
      expect(row.address, address);
      expect(row.seed, isEmpty);
      // No encryption key is fetched for a view wallet because there
      // is no seed material to wrap.
      verifyNever(() => seedKeys.keyForNewSeed());
    });

    test('getWalletInfo returns the row with the seed still encrypted', () async {
      final id = await repo.createWallet(walletName, WalletType.software, seed, address);

      final info = await repo.getWalletInfo(id);
      expect(info, isNotNull);
      expect(info!.name, walletName);
      // getWalletInfo must NOT decrypt — that is the whole reason
      // the fast-path exists.
      expect(info.seed, isNot(equals(seed)));
      expect(info.seed, isNotEmpty);
      verifyNever(() => seedKeys.keyForDecrypt());
    });

    test('getWalletInfo returns null for an unknown id', () async {
      expect(await repo.getWalletInfo(99999), isNull);
    });

    test('updateAddress backfills the address column', () async {
      final id = await repo.createViewWallet(walletName, WalletType.software, '');

      const newAddress = '0xfedCBA9876543210fedCBA9876543210fEdCbA98';
      await repo.updateAddress(id, newAddress);

      final info = await repo.getWalletInfo(id);
      expect(info, isNotNull);
      expect(info!.address, newAddress);
    });

    test('getUnlockedWalletById decrypts the seed back to the plaintext', () async {
      final id = await repo.createWallet(walletName, WalletType.software, seed, address);

      final unlocked = await repo.getUnlockedWalletById(id);

      expect(unlocked, isNotNull);
      expect(unlocked!.seed, seed);
      expect(unlocked.name, walletName);
      expect(unlocked.address, address);
      verify(() => seedKeys.keyForDecrypt()).called(1);
    });

    test('getUnlockedWalletById fails while the seed key is locked', () async {
      final id = await repo.createWallet(walletName, WalletType.software, seed, address);
      when(() => seedKeys.keyForDecrypt()).thenThrow(const SeedKeyLockedException());

      await expectLater(
        repo.getUnlockedWalletById(id),
        throwsA(isA<SeedKeyLockedException>()),
      );
    });

    test('getUnlockedWalletById returns null for an unknown id', () async {
      expect(await repo.getUnlockedWalletById(99999), isNull);
    });

    test('getUnlockedWalletById short-circuits when the seed column is empty', () async {
      // View wallets have an empty seed string. The decrypt branch is
      // guarded by `if (info.seed.isEmpty) return info`; without that
      // short-circuit the GCM cipher would be handed an empty cipher
      // text and throw — so this test pins the early-return behaviour
      // and verifies the seed key is never requested.
      final id = await repo.createViewWallet(walletName, WalletType.software, address);

      final unlocked = await repo.getUnlockedWalletById(id);

      expect(unlocked, isNotNull);
      expect(unlocked!.seed, isEmpty);
      verifyNever(() => seedKeys.keyForDecrypt());
    });

    test('deleteWallet removes the wallet-account-info rows for the wallet', () async {
      // `WalletStorage.deleteWallet` (today) deletes from
      // wallet_account_infos, not from wallet_infos itself. Pin the
      // observable behaviour: a previously-created account row is gone
      // afterwards.
      final walletId = await repo.createWallet(walletName, WalletType.software, seed, address);
      await db.insertWalletAccount(walletId, 'acc-0', 0);

      final beforeAccounts = await db.getWalletAccounts(walletId);
      expect(beforeAccounts, hasLength(1));

      await repo.deleteWallet(walletId);

      final afterAccounts = await db.getWalletAccounts(walletId);
      expect(afterAccounts, isEmpty);
    });

    test('purgeWallet removes the walletInfos seed row AND every copy of the seed key', () async {
      // The user-facing delete must leave no recoverable seed material —
      // neither the encrypted row nor any copy of the AES key.
      final walletId = await repo.createWallet(walletName, WalletType.software, seed, address);
      await db.insertWalletAccount(walletId, 'acc-0', 0);
      expect(await db.getWalletById(walletId), isNotNull);

      await repo.purgeWallet(walletId);

      expect(await db.getWalletById(walletId), isNull); // encrypted seed row gone
      expect(await db.getWalletAccounts(walletId), isEmpty); // accounts gone
      verify(() => seedKeys.deleteAll()).called(1); // every key copy removed
    });

    test('listWalletInfos returns every persisted row', () async {
      final softwareId = await repo.createWallet(walletName, WalletType.software, seed, address);
      final bitboxId = await repo.createViewWallet('BitBox', WalletType.bitbox, address);

      final infos = await repo.listWalletInfos();
      expect(infos.map((row) => row.id), containsAll([softwareId, bitboxId]));
    });

    test('hasSeedKey reports whether the seed key still exists', () async {
      for (final exists in [true, false]) {
        when(() => seedKeys.hasSeedKey()).thenAnswer((_) async => exists);
        expect(await repo.hasSeedKey(), exists);
      }
    });

    // Without keepSeedKeyForOtherWallet (every delete without the hidden
    // entries) the key goes as before the feature, also beside rows an older
    // app version left behind.
    test('purgeWallet deletes the mnemonic key beside a leftover software row', () async {
      final first = await repo.createWallet(walletName, WalletType.software, seed, address);
      final leftover = await repo.createWallet('Second', WalletType.software, seed, address);

      await repo.purgeWallet(first);

      expect(await db.getWalletById(first), isNull);
      expect(await db.getWalletById(leftover), isNotNull);
      verify(() => seedKeys.deleteAll()).called(1);
    });

    test('purgeWallet deletes the mnemonic key beside a leftover BitBox row', () async {
      final software = await repo.createWallet(walletName, WalletType.software, seed, address);
      await repo.createViewWallet('BitBox', WalletType.bitbox, address);

      await repo.purgeWallet(software);

      verify(() => seedKeys.deleteAll()).called(1);
    });

    test('keepSeedKeyForOtherWallet keeps the mnemonic key when another software row remains',
        () async {
      final first = await repo.createWallet(walletName, WalletType.software, seed, address);
      await repo.createWallet('Second', WalletType.software, seed, address);

      await repo.purgeWallet(first, keepSeedKeyForOtherWallet: true);

      verifyNever(() => seedKeys.deleteAll());
    });

    test('keepSeedKeyForOtherWallet keeps the key when a BitBox row beside software goes',
        () async {
      await repo.createWallet(walletName, WalletType.software, seed, address);
      final bitboxId = await repo.createViewWallet('BitBox', WalletType.bitbox, address);

      await repo.purgeWallet(bitboxId, keepSeedKeyForOtherWallet: true);

      verifyNever(() => seedKeys.deleteAll());
    });

    test('keepSeedKeyForOtherWallet deletes the key with the software row beside a BitBox',
        () async {
      final software = await repo.createWallet(walletName, WalletType.software, seed, address);
      await repo.createViewWallet('BitBox', WalletType.bitbox, address);

      await repo.purgeWallet(software, keepSeedKeyForOtherWallet: true);

      verify(() => seedKeys.deleteAll()).called(1);
    });

    test('deleteWallet (account-only) leaves the seed row and mnemonic key intact', () async {
      // Onboarding-regenerate contract: the account-only primitive must NOT
      // wipe the seed row or the AES key.
      final walletId = await repo.createWallet(walletName, WalletType.software, seed, address);
      await db.insertWalletAccount(walletId, 'acc-0', 0);

      await repo.deleteWallet(walletId);

      expect(await db.getWalletById(walletId), isNotNull); // row survives
      expect(await db.getWalletAccounts(walletId), isEmpty); // accounts gone
      verifyNever(() => seedKeys.deleteAll()); // key untouched
    });
  });
}
