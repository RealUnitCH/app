import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox_credentials.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/bitbox_address_unavailable_exception.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/wallet_already_exists_exception.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/wallet_switch_cancelled_exception.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';

class _MockWalletRepository extends Mock implements WalletRepository {}

class _MockSettingsRepository extends Mock implements SettingsRepository {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockSessionCache extends Mock implements SessionCache {}

class _MockBalanceService extends Mock implements BalanceService {}

const _testMnemonic = 'test test test test test test test test test test test junk';
const _debugAddress = '0x0000000000000000000000000000000000000001';

WalletInfo _info({
  int id = 1,
  String name = 'Main',
  String seed = '',
  String address = '',
  required WalletType type,
}) => WalletInfo(id: id, name: name, seed: seed, address: address, type: type.index);

void main() {
  late _MockWalletRepository repo;
  late _MockSettingsRepository settings;
  late _MockBitboxService bitbox;
  late _MockAppStore appStore;
  late _MockBalanceService balanceService;
  late WalletService service;

  /// The address of the BitBox paired beside the software wallet, as the
  /// settings hold it.
  String? pairedAddress;

  setUpAll(() {
    // mocktail needs a default for non-primitive types used with `any()`.
    registerFallbackValue(WalletType.software);
    registerFallbackValue(SoftwareViewWallet(0, '_fallback', _debugAddress) as AWallet);
  });

  setUp(() {
    repo = _MockWalletRepository();
    settings = _MockSettingsRepository();
    bitbox = _MockBitboxService();
    appStore = _MockAppStore();
    balanceService = _MockBalanceService();
    service = WalletService(bitbox, repo, settings, appStore, balanceService);

    when(() => appStore.primaryAddress).thenReturn(_debugAddress);
    when(() => balanceService.stopSync(any())).thenReturn(null);
    when(() => balanceService.startSync(any())).thenReturn(null);

    when(() => settings.saveCurrentWalletId(any())).thenAnswer((_) async => true);
    when(() => settings.removeCurrentWalletId()).thenAnswer((_) async => true);
    pairedAddress = null;
    when(() => settings.pairedBitboxAddress).thenAnswer((_) => pairedAddress);
    when(() => settings.savePairedBitboxAddress(any())).thenAnswer((inv) async {
      pairedAddress = inv.positionalArguments.single as String;
      return true;
    });
    when(() => settings.removePairedBitboxAddress()).thenAnswer((_) async {
      pairedAddress = null;
      return true;
    });
    when(() => repo.deleteWallet(any())).thenAnswer((_) async {});
    when(() => repo.purgeWallet(
        any(),
        keepSeedKeyForOtherWallet: any(named: 'keepSeedKeyForOtherWallet'),
      )).thenAnswer((_) async {});
    when(() => repo.updateAddress(any(), any())).thenAnswer((_) async {});
    when(() => repo.listWalletInfos()).thenAnswer((_) async => []);
    when(() => repo.hasSeedKey()).thenAnswer((_) async => true);
  });

  group('$WalletService', () {
    group('generateUncommittedSeedWallet', () {
      test(
        'returns an in-memory SoftwareWallet with the id=0 sentinel and a valid bip39 mnemonic',
        () async {
          final draft = await service.generateUncommittedSeedWallet('Main');

          expect(draft, isA<SoftwareWallet>());
          expect(
            draft.id,
            0,
            reason:
                'uncommitted drafts use the 0 sentinel until commitGeneratedWallet lands the row',
          );
          expect(draft.name, 'Main');
          expect(service.validateSeed(draft.seed), isTrue);
        },
      );

      test('does NOT write to the repository — the encrypted seed must not land on disk', () async {
        await service.generateUncommittedSeedWallet('Main');

        // Pin the disk-side guarantee: nothing flows into `walletInfos` until
        // a separate `commitGeneratedWallet` call. Without this, every
        // `_dropMnemonic` regenerate in `CreateWalletCubit` would persist a
        // fresh encrypted-seed row, and `WalletStorage.deleteWallet` only
        // touches `walletAccountInfos`, so those rows would accumulate
        // undeletable.
        verifyNever(() => repo.createWallet(any(), any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test(
        'two consecutive calls produce distinct mnemonics (entropy not pinned by the API)',
        () async {
          final a = await service.generateUncommittedSeedWallet('Main');
          final b = await service.generateUncommittedSeedWallet('Main');

          expect(
            a.seed,
            isNot(equals(b.seed)),
            reason:
                'each call must produce a fresh mnemonic — pinning entropy would '
                'silently break the "regenerate on hidden" contract',
          );
        },
      );
    });

    group('commitGeneratedWallet', () {
      test(
        'persists the draft seed and returns a SoftwareWallet carrying the DB-assigned id',
        () async {
          when(() => repo.createWallet(any(), any(), any(), any())).thenAnswer((_) async => 42);

          final draft = await service.generateUncommittedSeedWallet('Main');
          final committed = await service.commitGeneratedWallet(draft);

          expect(committed.id, 42);
          expect(committed.name, 'Main');
          expect(
            committed.seed,
            draft.seed,
            reason: 'commit must preserve the draft mnemonic — no silent re-generation',
          );
          final expectedAddress = committed.currentAccount.primaryAddress.address.hexEip55;
          verify(
            () => repo.createWallet('Main', WalletType.software, draft.seed, expectedAddress),
          ).called(1);
        },
      );

      test('writes exactly one row per call (no implicit dedup at this layer)', () async {
        // Pin the disk-side contract: each commit call is one row. The dedup
        // lives at the cubit layer (`VerifySeedCubit.verify` is invoked once
        // per successful quiz). Surfaces a regression where commit silently
        // dedups and a follow-up caller assumes idempotence.
        when(() => repo.createWallet(any(), any(), any(), any())).thenAnswer((_) async => 1);

        final draft = await service.generateUncommittedSeedWallet('Main');
        await service.commitGeneratedWallet(draft);

        verify(() => repo.createWallet(any(), any(), any(), any())).called(1);
      });

      test('does not set the wallet as current (caller is responsible)', () async {
        when(() => repo.createWallet(any(), any(), any(), any())).thenAnswer((_) async => 7);

        final draft = await service.generateUncommittedSeedWallet('Main');
        await service.commitGeneratedWallet(draft);

        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      // The `assert(draft.id == 0)` is a dev-only invariant guarding against
      // double-commit / wrong-caller — surfaces loudly in tests so a future
      // refactor can't silently regress the precondition. In release the
      // assert is stripped and the draft's seed is re-used; this test pins
      // the dev behaviour, not the release behaviour.
      test('asserts that the draft carries the id=0 sentinel', () async {
        final draft = SoftwareWallet(99, 'Main', _testMnemonic);

        expect(
          () => service.commitGeneratedWallet(draft),
          throwsA(isA<AssertionError>()),
          reason:
              'committing a draft that already carries a non-zero id is a '
              'programmer error (double-commit / wrong caller)',
        );
      });
    });

    group('createSeedWallet', () {
      test(
        'generate+commit convenience — persists a freshly generated mnemonic in one call',
        () async {
          when(() => repo.createWallet(any(), any(), any(), any())).thenAnswer((_) async => 42);

          final wallet = await service.createSeedWallet('Main');

          expect(wallet, isA<SoftwareWallet>());
          expect(wallet.id, 42);
          expect(wallet.name, 'Main');
          // Generated mnemonic must be valid bip39.
          expect(service.validateSeed(wallet.seed), isTrue);
          // Address from the wallet must match what was stored in the repo.
          final expectedAddress = wallet.currentAccount.primaryAddress.address.hexEip55;
          verify(
            () => repo.createWallet('Main', WalletType.software, wallet.seed, expectedAddress),
          ).called(1);
        },
      );

      test('does not set the wallet as current (caller is responsible)', () async {
        when(() => repo.createWallet(any(), any(), any(), any())).thenAnswer((_) async => 42);

        await service.createSeedWallet('Main');

        verifyNever(() => settings.saveCurrentWalletId(any()));
      });
    });

    group('restoreWallet', () {
      test('persists the provided seed and marks the wallet as current', () async {
        when(() => repo.createWallet(any(), any(), any(), any())).thenAnswer((_) async => 7);

        final wallet = await service.restoreWallet('Restored', _testMnemonic);

        expect(wallet.id, 7);
        expect(wallet.name, 'Restored');
        expect(wallet.seed, _testMnemonic);
        final expectedAddress = wallet.currentAccount.primaryAddress.address.hexEip55;
        verify(
          () => repo.createWallet('Restored', WalletType.software, _testMnemonic, expectedAddress),
        ).called(1);
        verify(() => settings.saveCurrentWalletId(7)).called(1);
      });
    });

    group('createBitboxWallet', () {
      // Drives the BitBox-pairing happy path end-to-end at this layer: fetch
      // the EIP-55 address from the device via the retry boundary, persist a
      // view-row in `walletInfos` (encrypted-seed column is `null` for hardware
      // wallets), mark the row current, and return a typed BitboxWallet so the
      // caller can immediately request a signature in the same flow.

      test('fetches the ETH address via the service boundary and persists a view row', () async {
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);
        when(() => repo.createViewWallet(any(), any(), any())).thenAnswer((_) async => 11);
        // BitboxWallet ctor pulls credentials from the service — return a
        // fake handle so the test exercises the WalletService logic and not
        // the credentials-cache plumbing (covered by the bitbox suite).
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));

        final wallet = await service.createBitboxWallet('Hardware');

        expect(wallet, isA<BitboxWallet>());
        expect(wallet.id, 11);
        expect(wallet.name, 'Hardware');
        // The address fetch goes through the centralised retry boundary, not a
        // raw manager call — that's where the empty-read self-heal lives.
        verify(() => bitbox.getEthAddress()).called(1);
        verify(
          () => repo.createViewWallet('Hardware', WalletType.bitbox, _debugAddress),
        ).called(1);
        // BitBox flow must persist the wallet as current so the next reload
        // lands on the dashboard rather than the onboarding chooser.
        verify(() => settings.saveCurrentWalletId(11)).called(1);
      });

      test('propagates a BitBox derivation failure without writing to the repo', () async {
        when(() => bitbox.getEthAddress()).thenThrow(Exception('USB transport dropped'));

        expect(
          () => service.createBitboxWallet('Hardware'),
          throwsA(isA<Exception>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      // The retry boundary throws on a persistent empty read; createBitboxWallet
      // must propagate it so nothing lands on disk and the pairing flow's retry
      // path takes over.
      test(
        'propagates BitboxAddressUnavailableException from the boundary — nothing persisted',
        () async {
          when(() => bitbox.getEthAddress()).thenThrow(const BitboxAddressUnavailableException());

          await expectLater(
            () => service.createBitboxWallet('Hardware'),
            throwsA(isA<BitboxAddressUnavailableException>()),
          );
          verifyNever(() => repo.createViewWallet(any(), any(), any()));
          verifyNever(() => settings.saveCurrentWalletId(any()));
        },
      );

      // Defence-in-depth: the boundary can't be empty, but a non-empty yet
      // malformed read still has to be rejected by the format guard before
      // `EthereumAddress.fromHex` would crash the dashboard build.
      test('throws BitboxAddressUnavailableException on a malformed address', () async {
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => 'not-a-hex-address');

        await expectLater(
          () => service.createBitboxWallet('Hardware'),
          throwsA(isA<BitboxAddressUnavailableException>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });
    });

    group('a wallet is only set up while there is no current wallet', () {
      setUp(() {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.createWallet(any(), any(), any(), any())).thenAnswer((_) async => 9);
        when(() => repo.createViewWallet(any(), any(), any())).thenAnswer((_) async => 9);
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));
      });

      test('restoreWallet throws and writes nothing', () async {
        await expectLater(
          () => service.restoreWallet('Restored', _testMnemonic),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => repo.createWallet(any(), any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('commitGeneratedWallet throws and writes nothing', () async {
        final draft = await service.generateUncommittedSeedWallet('Main');

        await expectLater(
          () => service.commitGeneratedWallet(draft),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => repo.createWallet(any(), any(), any(), any()));
      });

      test('createInitialBitboxWallet throws before it talks to the device', () async {
        await expectLater(
          () => service.createInitialBitboxWallet('Hardware'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => bitbox.getEthAddress());
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('createBitboxWallet reconnects the current BitBox wallet without a new row', () async {
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async => _info(
            id: 3,
            name: 'Hardware',
            address: _debugAddress.toUpperCase().replaceFirst('0X', '0x'),
            type: WalletType.bitbox,
          ),
        );

        final wallet = await service.createBitboxWallet('Hardware');

        expect(wallet.id, 3);
        expect(wallet.name, 'Hardware');
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('createBitboxWallet with another device keeps the current wallet', () async {
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async => _info(
            id: 3,
            name: 'Hardware',
            address: '0x0000000000000000000000000000000000000002',
            type: WalletType.bitbox,
          ),
        );

        await expectLater(
          () => service.createBitboxWallet('Hardware'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('createBitboxWallet keeps a current software wallet', () async {
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async => _info(id: 3, address: _debugAddress, type: WalletType.software),
        );

        await expectLater(
          () => service.createBitboxWallet('Hardware'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('createInitialBitboxWallet pairs the first wallet', () async {
        when(() => settings.currentWalletId).thenReturn(null);

        final wallet = await service.createInitialBitboxWallet('Hardware');

        expect(wallet.id, 9);
        verify(() => repo.createViewWallet('Hardware', WalletType.bitbox, _debugAddress)).called(1);
        verify(() => settings.saveCurrentWalletId(9)).called(1);
      });

      test('createInitialBitboxWallet stores the device address in its EIP-55 form', () async {
        when(() => settings.currentWalletId).thenReturn(null);
        when(
          () => bitbox.getEthAddress(),
        ).thenAnswer((_) async => '0x52908400098527886e0f7030069857d2e4169ee7');

        await service.createInitialBitboxWallet('Hardware');

        const checksummed = '0x52908400098527886E0F7030069857D2E4169EE7';
        verify(() => repo.createViewWallet('Hardware', WalletType.bitbox, checksummed)).called(1);
      });

      test('a BitBox beside the software wallet keeps the setup refused', () async {
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 4, name: 'BitBox', address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        await expectLater(
          () => service.restoreWallet('Restored', _testMnemonic),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        await expectLater(
          () => service.createInitialBitboxWallet('Hardware'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => repo.createWallet(any(), any(), any(), any()));
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
      });
    });

    group('hasOtherWallet', () {
      setUp(() => pairedAddress = _debugAddress);

      // The BitBox of an earlier install state: the user never paired it
      // beside this software wallet, so no shares may move to it.
      for (final (current, name) in [(3, 'software wallet'), (4, 'BitBox')]) {
        for (final (paired, mark) in [
          (null, 'no paired BitBox'),
          ('0x0000000000000000000000000000000000000002', 'another paired BitBox'),
        ]) {
          test('false with a leftover BitBox row, current $name, $mark', () async {
            pairedAddress = paired;
            when(() => settings.currentWalletId).thenReturn(current);
            when(() => repo.listWalletInfos()).thenAnswer(
              (_) async => [
                _info(id: 3, address: _debugAddress, type: WalletType.software),
                _info(id: 4, address: _debugAddress, type: WalletType.bitbox),
              ],
            );

            expect(await service.hasOtherWallet(), isFalse);
          });
        }
      }

      test('true with a leftover BitBox row beside the pair', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(
              id: 2,
              address: '0x0000000000000000000000000000000000000002',
              type: WalletType.bitbox,
            ),
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        expect(await service.hasOtherWallet(), isTrue);
      });

      test('false with only the current wallet', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [_info(id: 3, address: _debugAddress, type: WalletType.software)],
        );

        expect(await service.hasOtherWallet(), isFalse);
      });

      test('true with a BitBox beside the current wallet', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        expect(await service.hasOtherWallet(), isTrue);
      });

      test('false with a BitBox without a usable address beside the current wallet', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: '', type: WalletType.bitbox),
          ],
        );

        expect(await service.hasOtherWallet(), isFalse);
      });

      test('false with a software row beside a current BitBox without a usable address',
          () async {
        when(() => settings.currentWalletId).thenReturn(4);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: '', type: WalletType.bitbox),
          ],
        );

        expect(await service.hasOtherWallet(), isFalse);
      });

      test('true with a software wallet beside the current BitBox', () async {
        when(() => settings.currentWalletId).thenReturn(4);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        expect(await service.hasOtherWallet(), isTrue);
      });

      test('false with a leftover software row beside the current software wallet', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: _debugAddress, type: WalletType.software),
          ],
        );

        expect(await service.hasOtherWallet(), isFalse);
      });

      test('false with a second software row beside the pair', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: _debugAddress, type: WalletType.bitbox),
            _info(id: 5, address: _debugAddress, type: WalletType.software),
          ],
        );

        expect(await service.hasOtherWallet(), isFalse);
      });

      test('false when the current id is none of the stored rows', () async {
        when(() => settings.currentWalletId).thenReturn(7);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 3, address: _debugAddress, type: WalletType.software),
            _info(id: 4, address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        expect(await service.hasOtherWallet(), isFalse);
      });
    });

    group('currentWalletNeedsAddressRecovery', () {
      test('true for a BitBox row persisted with an empty address', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer(
          (_) async => _info(id: 5, name: 'Hardware', address: '', type: WalletType.bitbox),
        );

        expect(await service.currentWalletNeedsAddressRecovery(), isTrue);
      });

      test('true for a BitBox row persisted with a malformed address', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer(
          (_) async => _info(id: 5, name: 'Hardware', address: 'garbage', type: WalletType.bitbox),
        );

        expect(await service.currentWalletNeedsAddressRecovery(), isTrue);
      });

      test('false for a BitBox row with a valid address', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer(
          (_) async =>
              _info(id: 5, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
        );

        expect(await service.currentWalletNeedsAddressRecovery(), isFalse);
      });

      test('false for a software wallet even with an empty address', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer(
          (_) async => _info(id: 5, name: 'Main', address: '', type: WalletType.software),
        );

        expect(await service.currentWalletNeedsAddressRecovery(), isFalse);
      });

      test('false when no current wallet id is set', () async {
        when(() => settings.currentWalletId).thenReturn(null);

        expect(await service.currentWalletNeedsAddressRecovery(), isFalse);
        verifyNever(() => repo.getWalletInfo(any()));
      });

      test('false when the row is missing', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer((_) async => null);

        expect(await service.currentWalletNeedsAddressRecovery(), isFalse);
      });
    });

    group('healCurrentBitboxAddress', () {
      setUp(() {
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));
      });

      test('re-derives the address, backfills the row, and returns a BitboxWallet', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer(
          (_) async => _info(id: 5, name: 'Hardware', address: '', type: WalletType.bitbox),
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        final wallet = await service.healCurrentBitboxAddress();

        expect(wallet, isA<BitboxWallet>());
        expect(wallet.id, 5);
        expect(wallet.name, 'Hardware');
        verify(() => bitbox.getEthAddress()).called(1);
        verify(() => repo.updateAddress(5, _debugAddress)).called(1);
      });

      test('refuses a current software wallet and leaves its address alone', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer(
          (_) async =>
              _info(id: 5, name: 'Main', address: _debugAddress, type: WalletType.software),
        );

        await expectLater(() => service.healCurrentBitboxAddress(), throwsStateError);
        verifyNever(() => bitbox.getEthAddress());
        verifyNever(() => repo.updateAddress(any(), any()));
      });

      test('propagates BitboxAddressUnavailableException and does NOT persist', () async {
        when(() => settings.currentWalletId).thenReturn(5);
        when(() => repo.getWalletInfo(5)).thenAnswer(
          (_) async => _info(id: 5, name: 'Hardware', address: '', type: WalletType.bitbox),
        );
        when(() => bitbox.getEthAddress()).thenThrow(const BitboxAddressUnavailableException());

        await expectLater(
          () => service.healCurrentBitboxAddress(),
          throwsA(isA<BitboxAddressUnavailableException>()),
        );
        verifyNever(() => repo.updateAddress(any(), any()));
      });
    });

    group('createDebugWallet', () {
      test('persists a view wallet and marks it current', () async {
        when(() => repo.createViewWallet(any(), any(), any())).thenAnswer((_) async => 99);

        final wallet = await service.createDebugWallet(_debugAddress);

        expect(wallet, isA<DebugWallet>());
        expect(wallet.id, 99);
        expect(wallet.address, _debugAddress);
        verify(() => repo.createViewWallet('Debug', WalletType.debug, _debugAddress)).called(1);
        verify(() => settings.saveCurrentWalletId(99)).called(1);
      });
    });

    group('getWalletById', () {
      test('returns SoftwareViewWallet (address only) for cached-address software rows', () async {
        when(() => repo.getWalletInfo(1)).thenAnswer(
          (_) async => _info(
            id: 1,
            name: 'Main',
            address: _debugAddress,
            type: WalletType.software,
          ),
        );

        final wallet = await service.getWalletById(1);

        expect(wallet, isA<SoftwareViewWallet>());
        verifyNever(() => repo.getUnlockedWalletById(any()));
      });

      test(
        'falls back to unlocked SoftwareWallet for legacy rows and backfills the address',
        () async {
          when(() => repo.getWalletInfo(1)).thenAnswer(
            (_) async => _info(id: 1, name: 'Main', type: WalletType.software),
          );
          when(() => repo.getUnlockedWalletById(1)).thenAnswer(
            (_) async => _info(id: 1, name: 'Main', seed: _testMnemonic, type: WalletType.software),
          );

          final wallet = await service.getWalletById(1);

          expect(wallet, isA<SoftwareWallet>());
          expect((wallet as SoftwareWallet).seed, _testMnemonic);
          // The next load takes the fast path because the address has been
          // backfilled into the row.
          verify(
            () => repo.updateAddress(1, wallet.currentAccount.primaryAddress.address.hexEip55),
          ).called(1);
        },
      );

      test('returns a BitboxWallet for bitbox type — never decrypts a seed', () async {
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async => _info(
            id: 3,
            name: 'Hardware',
            address: _debugAddress,
            type: WalletType.bitbox,
          ),
        );
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));
        // Pin the contract: a hardware-wallet row never goes through the
        // mnemonic-decrypt path. If a future refactor accidentally routes
        // a bitbox row through `getUnlockedWalletById`, this verifyNever
        // catches it.
        final wallet = await service.getWalletById(3);

        expect(wallet, isA<BitboxWallet>());
        expect(wallet.id, 3);
        expect(wallet.name, 'Hardware');
        verifyNever(() => repo.getUnlockedWalletById(any()));
      });

      test('returns DebugWallet for debug type', () async {
        when(() => repo.getWalletInfo(2)).thenAnswer(
          (_) async => _info(id: 2, name: 'Debug', address: _debugAddress, type: WalletType.debug),
        );

        final wallet = await service.getWalletById(2);

        expect(wallet, isA<DebugWallet>());
        expect((wallet as DebugWallet).address, _debugAddress);
      });

      test('throws when the repository returns null (no such id)', () async {
        when(() => repo.getWalletInfo(404)).thenAnswer((_) async => null);

        expect(() => service.getWalletById(404), throwsA(isA<TypeError>()));
      });
    });

    group('unlockWalletById', () {
      test('returns a fully unlocked SoftwareWallet', () async {
        when(() => repo.getUnlockedWalletById(1)).thenAnswer(
          (_) async => _info(id: 1, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );

        final wallet = await service.unlockWalletById(1);

        expect(wallet, isA<SoftwareWallet>());
        expect(wallet.seed, _testMnemonic);
      });

      test('throws for non-software wallet types', () async {
        when(() => repo.getUnlockedWalletById(2)).thenAnswer(
          (_) async => _info(id: 2, name: 'BBox', address: _debugAddress, type: WalletType.bitbox),
        );

        expect(() => service.unlockWalletById(2), throwsA(isA<StateError>()));
      });
    });

    group('setCurrentWallet', () {
      test('delegates to SettingsRepository.saveCurrentWalletId', () async {
        await service.setCurrentWallet(5);

        verify(() => settings.saveCurrentWalletId(5)).called(1);
      });
    });

    group('getCurrentWallet', () {
      test('reads the current id and resolves it through getWalletById', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async => _info(
            id: 3,
            name: 'Saved',
            address: _debugAddress,
            type: WalletType.software,
          ),
        );

        final wallet = await service.getCurrentWallet();

        expect(wallet.id, 3);
        expect(wallet.name, 'Saved');
      });

      test('throws when no current id is set', () async {
        when(() => settings.currentWalletId).thenReturn(null);

        expect(() => service.getCurrentWallet(), throwsA(isA<TypeError>()));
      });
    });

    group('unlockCurrentWallet', () {
      test('reads the current id and resolves it through unlockWalletById', () async {
        when(() => settings.currentWalletId).thenReturn(3);
        when(() => repo.getUnlockedWalletById(3)).thenAnswer(
          (_) async => _info(id: 3, name: 'Saved', seed: _testMnemonic, type: WalletType.software),
        );

        final wallet = await service.unlockCurrentWallet();

        expect(wallet, isA<SoftwareWallet>());
        expect(wallet.seed, _testMnemonic);
      });
    });

    group('deleteCurrentWallet', () {
      test('drops an unlocked mnemonic before the wallet is purged', () async {
        final stored = <AWallet>[SoftwareViewWallet(8, 'Main', _debugAddress)];
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => repo.getUnlockedWalletById(8)).thenAnswer(
          (_) async => _info(id: 8, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        when(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).thenAnswer((_) async {
          expect(stored.last, isA<SoftwareViewWallet>(), reason: 'locked before the purge');
        });

        // Two holders, as with a sign flow and the seed page open at once.
        await service.ensureCurrentWalletUnlocked();
        await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());

        await service.deleteCurrentWallet();

        expect(stored.last, isA<SoftwareViewWallet>());
        verify(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).called(1);
      });

      test('stops the balance sync of the loaded wallet before the purge', () async {
        final calls = <String>[];
        when(() => balanceService.stopSync(any())).thenAnswer((inv) {
          calls.add('stopSync:${inv.positionalArguments.single}');
        });
        when(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).thenAnswer((_) async => calls.add('purge'));
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenReturn(SoftwareViewWallet(8, 'Main', _debugAddress));

        await service.deleteCurrentWallet();

        expect(calls, ['stopSync:$_debugAddress', 'purge']);
        verifyNever(() => balanceService.startSync(any()));
      });

      test('a failed purge restarts the sync of the wallet that is still there', () async {
        when(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).thenThrow(StateError('disk error'));
        when(() => repo.getWalletInfo(8)).thenAnswer(
          (_) async => _info(id: 8, name: 'Main', seed: 'enc', type: WalletType.software),
        );
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenReturn(SoftwareViewWallet(8, 'Main', _debugAddress));

        await expectLater(service.deleteCurrentWallet(), throwsStateError);

        verifyInOrder([
          () => balanceService.stopSync(_debugAddress),
          () => balanceService.startSync(_debugAddress),
        ]);
        verifyNever(() => settings.removeCurrentWalletId());
      });

      test('a purge that failed after deleting the row does not restart the sync', () async {
        // The row is gone; deleting the key afterwards failed.
        when(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).thenThrow(StateError('key delete failed'));
        when(() => repo.getWalletInfo(8)).thenAnswer((_) async => null);
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenReturn(SoftwareViewWallet(8, 'Main', _debugAddress));

        await expectLater(service.deleteCurrentWallet(), throwsStateError);

        verify(() => balanceService.stopSync(_debugAddress)).called(1);
        verifyNever(() => balanceService.startSync(any()));
      });

      test('a failed purge whose wallet row cannot be read does not restart the sync', () async {
        when(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).thenThrow(StateError('disk error'));
        when(() => repo.getWalletInfo(8)).thenThrow(StateError('database closed'));
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenReturn(SoftwareViewWallet(8, 'Main', _debugAddress));

        await expectLater(
          service.deleteCurrentWallet(),
          throwsA(isA<StateError>().having((e) => e.message, 'message', 'disk error')),
        );

        verifyNever(() => balanceService.startSync(any()));
      });

      test('without a loaded wallet there is no sync to stop', () async {
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(false);

        await service.deleteCurrentWallet();

        verifyNever(() => balanceService.stopSync(any()));
        verify(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).called(1);
      });

      test('refuses unlocks while the delete runs and leaves the wallet locked', () async {
        final stored = <AWallet>[SoftwareViewWallet(8, 'Main', _debugAddress)];
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => repo.getUnlockedWalletById(8)).thenAnswer(
          (_) async => _info(id: 8, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        final purge = Completer<void>();
        when(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).thenAnswer((_) => purge.future);

        final delete = service.deleteCurrentWallet();
        await Future<void>.delayed(Duration.zero);

        await expectLater(service.ensureCurrentWalletUnlocked(), throwsA(isA<StateError>()));
        // Refused before anything else: no unlock was started for it.
        verifyNever(() => repo.getUnlockedWalletById(any()));

        purge.complete();
        await delete;
        expect(stored.last, isA<SoftwareViewWallet>());
        verifyNever(() => appStore.wallet = any(that: isA<SoftwareWallet>()));

        // The refused call never held anything: a later unlock/lock pair
        // still locks the wallet again.
        final hold = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());
        await service.lockCurrentWallet(hold);
        expect(stored.last, isA<SoftwareViewWallet>());
      });

      test('locks again after the purge when an unlock was already in the repository', () async {
        final stored = <AWallet>[SoftwareViewWallet(8, 'Main', _debugAddress)];
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        // The repository hands out the unlocked wallet while the purge runs.
        when(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).thenAnswer((_) async {
          stored.add(SoftwareWallet(8, 'Main', _testMnemonic));
        });

        await service.deleteCurrentWallet();

        expect(stored.last, isA<SoftwareViewWallet>());
      });

      test('deletes the wallet and clears the current-id setting', () async {
        when(() => settings.currentWalletId).thenReturn(8);
        when(() => appStore.isWalletLoaded).thenReturn(false);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [_info(id: 8, type: WalletType.software, address: _debugAddress)],
        );

        final remaining = await service.deleteCurrentWallet();

        // User-facing delete must fully purge (seed row + mnemonic key), not
        // the account-only delete.
        expect(remaining, isNull);
        verify(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).called(1);
        verifyNever(() => repo.deleteWallet(any()));
        verify(() => settings.removeCurrentWalletId()).called(1);
      });

      // Rows an older app version may have left on a device: a software row
      // of an earlier onboarding attempt, or a BitBox row of an earlier delete.
      final leftoverSoftware = [
        _info(id: 8, type: WalletType.software, address: _debugAddress),
        _info(id: 9, name: 'Old', type: WalletType.software, address: _debugAddress),
      ];
      final bitboxBeside = [
        _info(id: 8, type: WalletType.software, address: _debugAddress),
        _info(id: 9, name: 'Hardware', type: WalletType.bitbox, address: _debugAddress),
      ];

      void expectDevelopDelete(int? remaining) {
        expect(remaining, isNull);
        verify(() => repo.purgeWallet(8, keepSeedKeyForOtherWallet: false)).called(1);
        verify(() => settings.removeCurrentWalletId()).called(1);
        verifyNever(() => settings.saveCurrentWalletId(any()));
      }

      group('without the hidden entries', () {
        for (final (name, rows) in [
          ('a leftover software row', leftoverSoftware),
          ('a leftover BitBox row', bitboxBeside),
        ]) {
          test('$name: deletes the wallet and its key and keeps no other wallet', () async {
            when(() => settings.currentWalletId).thenReturn(8);
            when(() => appStore.isWalletLoaded).thenReturn(false);
            when(() => repo.listWalletInfos()).thenAnswer((_) async => rows);

            expectDevelopDelete(await service.deleteCurrentWallet());
            // The delete of the app before the feature reads no other row.
            verifyNever(() => repo.listWalletInfos());
          });
        }
      });

      group('with the hidden entries', () {
        setUp(() => pairedAddress = _debugAddress);

        for (final current in [8, 9]) {
          test('a BitBox never paired beside the software row, current $current: deletes as '
              'without the entries', () async {
            pairedAddress = null;
            when(() => settings.currentWalletId).thenReturn(current);
            when(() => appStore.isWalletLoaded).thenReturn(false);
            when(() => repo.listWalletInfos()).thenAnswer((_) async => bitboxBeside);

            expect(await service.deleteCurrentWallet(hardwareWalletEntries: true), isNull);
            verify(() => repo.purgeWallet(current, keepSeedKeyForOtherWallet: false)).called(1);
            verify(() => settings.removeCurrentWalletId()).called(1);
            verifyNever(() => settings.saveCurrentWalletId(any()));
            verifyNever(() => settings.removePairedBitboxAddress());
          });

          test('the delete of row $current ends the pair', () async {
            when(() => settings.currentWalletId).thenReturn(current);
            when(() => appStore.isWalletLoaded).thenReturn(false);
            when(() => repo.listWalletInfos()).thenAnswer((_) async => bitboxBeside);

            await service.deleteCurrentWallet(hardwareWalletEntries: true);

            verifyInOrder([
              () => repo.purgeWallet(current, keepSeedKeyForOtherWallet: true),
              () => settings.removePairedBitboxAddress(),
            ]);
            expect(pairedAddress, isNull);
          });
        }

        test('a leftover software row: deletes as without the entries', () async {
          when(() => settings.currentWalletId).thenReturn(8);
          when(() => appStore.isWalletLoaded).thenReturn(false);
          when(() => repo.listWalletInfos()).thenAnswer((_) async => leftoverSoftware);

          expectDevelopDelete(await service.deleteCurrentWallet(hardwareWalletEntries: true));
        });

        test('a BitBox beside the software wallet: keeps it and makes it current', () async {
          when(() => settings.currentWalletId).thenReturn(8);
          when(() => appStore.isWalletLoaded).thenReturn(false);
          when(() => repo.listWalletInfos()).thenAnswer((_) async => bitboxBeside);

          final remaining = await service.deleteCurrentWallet(hardwareWalletEntries: true);

          expect(remaining, 9);
          // The remaining wallet is current before the row goes, so an app
          // killed in between starts with a wallet that exists.
          verifyInOrder([
            () => settings.saveCurrentWalletId(9),
            () => repo.purgeWallet(8, keepSeedKeyForOtherWallet: true),
          ]);
          verifyNever(() => settings.saveCurrentWalletId(8));
          verifyNever(() => settings.removeCurrentWalletId());
        });

        test('a wallet that is not the current one: deletes nothing', () async {
          when(() => settings.currentWalletId).thenReturn(8);
          when(() => appStore.isWalletLoaded).thenReturn(false);
          when(() => repo.listWalletInfos()).thenAnswer((_) async => bitboxBeside);

          await expectLater(
            service.deleteCurrentWallet(hardwareWalletEntries: true, walletId: 9),
            throwsStateError,
          );

          verifyNever(
            () => repo.purgeWallet(
              any(),
              keepSeedKeyForOtherWallet: any(named: 'keepSeedKeyForOtherWallet'),
            ),
          );
          verifyNever(() => settings.saveCurrentWalletId(any()));
          verifyNever(() => settings.removeCurrentWalletId());
        });

        test('a failed purge that kept the row keeps the wallet current', () async {
          when(() => settings.currentWalletId).thenReturn(8);
          when(() => appStore.isWalletLoaded).thenReturn(false);
          when(() => repo.listWalletInfos()).thenAnswer((_) async => bitboxBeside);
          when(
            () => repo.purgeWallet(8, keepSeedKeyForOtherWallet: true),
          ).thenThrow(StateError('disk error'));
          when(() => repo.getWalletInfo(8)).thenAnswer((_) async => bitboxBeside.first);

          await expectLater(
            service.deleteCurrentWallet(hardwareWalletEntries: true),
            throwsStateError,
          );

          verifyInOrder([
            () => settings.saveCurrentWalletId(9),
            () => settings.saveCurrentWalletId(8),
          ]);
          expect(pairedAddress, _debugAddress);
        });

        test('a failed purge that deleted the row leaves the other wallet current', () async {
          when(() => settings.currentWalletId).thenReturn(8);
          when(() => appStore.isWalletLoaded).thenReturn(false);
          when(() => repo.listWalletInfos()).thenAnswer((_) async => bitboxBeside);
          when(
            () => repo.purgeWallet(8, keepSeedKeyForOtherWallet: true),
          ).thenThrow(StateError('key delete failed'));
          when(() => repo.getWalletInfo(8)).thenAnswer((_) async => null);

          await expectLater(
            service.deleteCurrentWallet(hardwareWalletEntries: true),
            throwsStateError,
          );

          verify(() => settings.saveCurrentWalletId(9)).called(1);
          verifyNever(() => settings.saveCurrentWalletId(8));
        });

        test('a second software row beside the pair: deletes as without the entries', () async {
          when(() => settings.currentWalletId).thenReturn(8);
          when(() => appStore.isWalletLoaded).thenReturn(false);
          when(() => repo.listWalletInfos()).thenAnswer(
            (_) async => [
              ...bitboxBeside,
              _info(id: 10, name: 'Old', type: WalletType.software, address: _debugAddress),
            ],
          );

          expectDevelopDelete(await service.deleteCurrentWallet(hardwareWalletEntries: true));
        });
      });
    });

    group('addBitboxWallet', () {
      const softwareAddress = '0x0000000000000000000000000000000000000002';
      const deviceAddressLower = '0x52908400098527886e0f7030069857d2e4169ee7';
      const deviceAddressEip55 = '0x52908400098527886E0F7030069857D2E4169EE7';

      setUp(() {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: softwareAddress, type: WalletType.software),
          ],
        );
        when(() => repo.createViewWallet(any(), any(), any())).thenAnswer((_) async => 11);
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));
      });

      test('persists a view row and does not set it current', () async {
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        final wallet = await service.addBitboxWallet('BitBox');

        expect(wallet, isA<BitboxWallet>());
        expect(wallet.id, 11);
        expect(wallet.name, 'BitBox');
        verify(() => bitbox.getEthAddress()).called(1);
        // Remembered first: a row without it would not count as the second
        // wallet.
        verifyInOrder([
          () => settings.savePairedBitboxAddress(_debugAddress),
          () => repo.createViewWallet('BitBox', WalletType.bitbox, _debugAddress),
        ]);
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('stores the address the device reports in its EIP-55 form', () async {
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => deviceAddressLower);

        await service.addBitboxWallet('BitBox');

        verify(
          () => repo.createViewWallet('BitBox', WalletType.bitbox, deviceAddressEip55),
        ).called(1);
      });

      test('refuses without a current wallet and does not talk to the device', () async {
        when(() => settings.currentWalletId).thenReturn(null);

        await expectLater(
          () => service.addBitboxWallet('BitBox'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => bitbox.getEthAddress());
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
      });

      test('refuses while the current wallet is a BitBox', () async {
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Hardware', address: softwareAddress, type: WalletType.bitbox),
          ],
        );

        await expectLater(
          () => service.addBitboxWallet('BitBox'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => bitbox.getEthAddress());
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
      });

      void storeBitboxBeside(String address) {
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: softwareAddress, type: WalletType.software),
            _info(id: 2, name: 'Stored', address: address, type: WalletType.bitbox),
          ],
        );
      }

      test('leaves a BitBox row alone that was never paired and stores its own', () async {
        storeBitboxBeside(_debugAddress);
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => deviceAddressLower);

        expect((await service.addBitboxWallet('BitBox')).id, 11);

        expect(pairedAddress, deviceAddressEip55);
        verify(
          () => repo.createViewWallet('BitBox', WalletType.bitbox, deviceAddressEip55),
        ).called(1);
        verifyNever(() => repo.updateAddress(any(), any()));
      });

      test('refuses another BitBox beside the pair', () async {
        pairedAddress = _debugAddress;
        storeBitboxBeside(_debugAddress);
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => deviceAddressLower);

        await expectLater(
          () => service.addBitboxWallet('BitBox'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => repo.updateAddress(any(), any()));
      });

      test('refuses a leftover BitBox beside the pair and keeps the paired one', () async {
        pairedAddress = _debugAddress;
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: softwareAddress, type: WalletType.software),
            _info(id: 2, name: 'Stored', address: _debugAddress, type: WalletType.bitbox),
            _info(id: 3, name: 'Old', address: deviceAddressEip55, type: WalletType.bitbox),
          ],
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => deviceAddressLower);

        await expectLater(
          () => service.addBitboxWallet('BitBox'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        expect(pairedAddress, _debugAddress);
      });

      test('returns the stored row when the same BitBox is paired again', () async {
        storeBitboxBeside(deviceAddressEip55);
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => deviceAddressLower);

        final wallet = await service.addBitboxWallet('BitBox');

        expect(wallet.id, 2);
        expect(wallet.name, 'Stored');
        expect(pairedAddress, deviceAddressEip55);
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => repo.updateAddress(any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('gives a stored BitBox row without a usable address its address', () async {
        storeBitboxBeside('');
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => deviceAddressLower);

        final wallet = await service.addBitboxWallet('BitBox');

        expect(wallet.id, 2);
        verify(() => repo.updateAddress(2, deviceAddressEip55)).called(1);
        expect(pairedAddress, deviceAddressEip55);
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
      });

      for (final leftover in [WalletType.software, WalletType.debug]) {
        test('refuses beside a leftover ${leftover.name} row', () async {
          when(() => repo.listWalletInfos()).thenAnswer(
            (_) async => [
              _info(id: 5, name: 'Old', address: _debugAddress, type: leftover),
              _info(id: 1, name: 'Main', address: softwareAddress, type: WalletType.software),
            ],
          );

          await expectLater(
            () => service.addBitboxWallet('BitBox'),
            throwsA(isA<WalletAlreadyExistsException>()),
          );
          verifyNever(() => bitbox.getEthAddress());
          verifyNever(() => repo.createViewWallet(any(), any(), any()));
        });
      }

      test('refuses a device whose address is the software wallet', () async {
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => softwareAddress);

        await expectLater(
          () => service.addBitboxWallet('BitBox'),
          throwsA(isA<WalletAlreadyExistsException>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.savePairedBitboxAddress(any()));
      });

      test('throws BitboxAddressUnavailableException on a malformed address', () async {
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => 'not-a-hex-address');

        await expectLater(
          () => service.addBitboxWallet('BitBox'),
          throwsA(isA<BitboxAddressUnavailableException>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('propagates a device read failure without writing', () async {
        when(() => bitbox.getEthAddress()).thenThrow(Exception('USB dropped'));

        expect(
          () => service.addBitboxWallet('BitBox'),
          throwsA(isA<Exception>()),
        );
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
      });
    });

    group('existingBitboxWallet', () {
      const otherAddress = '0x0000000000000000000000000000000000000002';

      setUp(() {
        pairedAddress = _debugAddress;
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));
      });

      void expectNoWrite() {
        verifyNever(() => repo.createViewWallet(any(), any(), any()));
        verifyNever(() => settings.saveCurrentWalletId(any()));
        // A software row is never read, so no mnemonic is decrypted.
        verifyNever(() => repo.getUnlockedWalletById(any()));
      }

      test('returns the BitBox beside the current software wallet', () async {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        final wallet = await service.existingBitboxWallet();

        expect(wallet, isA<BitboxWallet>());
        expect(wallet.id, 2);
        verify(() => bitbox.getEthAddress()).called(1);
        verifyNever(() => bitbox.detachConnectedDevice());
        expectNoWrite();
      });

      test('returns the current BitBox, not a leftover BitBox row with another address listed '
          'first', () async {
        when(() => settings.currentWalletId).thenReturn(2);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 5, name: 'Old', address: otherAddress, type: WalletType.bitbox),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        final wallet = await service.existingBitboxWallet();

        expect(wallet.id, 2);
        verifyNever(() => bitbox.detachConnectedDevice());
        expectNoWrite();
      });

      test('returns the current BitBox, not a leftover BitBox row with the same address', () async {
        when(() => settings.currentWalletId).thenReturn(2);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 5, name: 'Old', address: _debugAddress, type: WalletType.bitbox),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        final wallet = await service.existingBitboxWallet();

        expect(wallet.id, 2);
        expectNoWrite();
      });

      test('returns the current BitBox beside a leftover legacy software row without '
          'decrypting it', () async {
        when(() => settings.currentWalletId).thenReturn(2);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Legacy', seed: 'encrypted', type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        final wallet = await service.existingBitboxWallet();

        expect(wallet.id, 2);
        verifyNever(() => repo.getWalletInfo(any()));
        expectNoWrite();
      });

      test('a leftover software row beside the pair leaves no BitBox beside the software '
          'wallet', () async {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
            _info(id: 3, name: 'Legacy', seed: 'encrypted', type: WalletType.software),
          ],
        );

        await expectLater(service.existingBitboxWallet(), throwsA(isA<StateError>()));
        verifyNever(() => bitbox.getEthAddress());
        expectNoWrite();
      });

      test('returns the paired BitBox beside a leftover BitBox row', () async {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 5, name: 'Old', address: otherAddress, type: WalletType.bitbox),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        expect((await service.existingBitboxWallet()).id, 2);
        expectNoWrite();
      });

      test('throws when the BitBox beside the software wallet was never paired', () async {
        pairedAddress = null;
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 5, name: 'Old', address: otherAddress, type: WalletType.bitbox),
          ],
        );

        await expectLater(service.existingBitboxWallet(), throwsA(isA<StateError>()));
        verifyNever(() => bitbox.getEthAddress());
        expectNoWrite();
      });

      test('throws when no BitBox row exists', () async {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
          ],
        );

        await expectLater(service.existingBitboxWallet(), throwsA(isA<StateError>()));
        verifyNever(() => bitbox.getEthAddress());
        expectNoWrite();
      });

      test('throws without a current wallet', () async {
        when(() => settings.currentWalletId).thenReturn(null);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        await expectLater(service.existingBitboxWallet(), throwsA(isA<StateError>()));
        verifyNever(() => bitbox.getEthAddress());
        expectNoWrite();
      });

      test('throws when the current id has no row', () async {
        when(() => settings.currentWalletId).thenReturn(9);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        await expectLater(service.existingBitboxWallet(), throwsA(isA<StateError>()));
        verifyNever(() => bitbox.getEthAddress());
      });

      test('throws when the current wallet is a debug wallet', () async {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Debug', address: _debugAddress, type: WalletType.debug),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );

        await expectLater(service.existingBitboxWallet(), throwsA(isA<StateError>()));
        verifyNever(() => bitbox.getEthAddress());
      });

      test('refuses the stored row when the connected device address differs', () async {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => otherAddress);
        when(() => bitbox.detachConnectedDevice()).thenAnswer((_) async {});

        await expectLater(
          service.existingBitboxWallet(),
          throwsA(isA<BitboxAddressMismatchException>()),
        );
        expectNoWrite();
        verify(() => bitbox.detachConnectedDevice()).called(1);
      });
    });

    group('listWallets', () {
      setUp(() {
        pairedAddress = _debugAddress;
        when(() => settings.currentWalletId).thenReturn(1);
      });

      for (final (current, listed) in [(1, WalletType.software), (2, WalletType.bitbox)]) {
        test('a BitBox never paired beside the software row: only the current '
            '${listed.name} wallet', () async {
          pairedAddress = null;
          final rows = [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ];
          when(() => settings.currentWalletId).thenReturn(current);
          when(() => repo.listWalletInfos()).thenAnswer((_) async => rows);
          when(() => repo.getWalletInfo(current)).thenAnswer((_) async => rows[current - 1]);
          when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));

          expect((await service.listWallets()).map((wallet) => wallet.walletType), [listed]);
        });
      }

      // The pairing refuses beside it, so the screens must not offer it.
      test('a leftover software row beside the current one is listed', () async {
        final rows = [
          _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
          _info(id: 2, name: 'Old', address: _debugAddress, type: WalletType.software),
        ];
        when(() => repo.listWalletInfos()).thenAnswer((_) async => rows);
        when(() => repo.getWalletInfo(1)).thenAnswer((_) async => rows[0]);
        when(() => repo.getWalletInfo(2)).thenAnswer((_) async => rows[1]);

        expect((await service.listWallets()).map((wallet) => wallet.id), [1, 2]);
      });

      test('returns both rows of a pair via getWalletById — software stays a view wallet', () async {
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => repo.getWalletInfo(1)).thenAnswer(
          (_) async =>
              _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
        );
        when(() => repo.getWalletInfo(2)).thenAnswer(
          (_) async =>
              _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
        );
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));

        final wallets = await service.listWallets();

        expect(wallets, hasLength(2));
        expect(wallets[0], isA<SoftwareViewWallet>());
        expect(wallets[1], isA<BitboxWallet>());
        verifyNever(() => repo.getUnlockedWalletById(any()));
      });

      test('a legacy software row without an address is listed without its seed', () async {
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [_info(id: 1, name: 'Main', type: WalletType.software)],
        );
        when(() => repo.getWalletInfo(1)).thenAnswer(
          (_) async => _info(id: 1, name: 'Main', type: WalletType.software),
        );
        when(() => repo.getUnlockedWalletById(1)).thenAnswer(
          (_) async => _info(id: 1, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        final derived = SoftwareWallet(
          1,
          'Main',
          _testMnemonic,
        ).currentAccount.primaryAddress.address.hexEip55;

        final wallets = await service.listWallets();

        expect(wallets, hasLength(1));
        expect(wallets.single, isA<SoftwareViewWallet>());
        expect(wallets.single.id, 1);
        expect(wallets.single.currentAccount.primaryAddress.address.hexEip55, derived);
        verify(() => repo.updateAddress(1, derived)).called(1);
      });

      test('leaves out a BitBox row without a usable address', () async {
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: '', type: WalletType.bitbox),
          ],
        );
        when(() => repo.getWalletInfo(1)).thenAnswer(
          (_) async =>
              _info(id: 1, name: 'Main', address: _debugAddress, type: WalletType.software),
        );

        final wallets = await service.listWallets();

        expect(wallets.single.id, 1);
        verifyNever(() => repo.getWalletInfo(2));
      });

      test('empty table returns an empty list', () async {
        when(() => repo.listWalletInfos()).thenAnswer((_) async => []);

        expect(await service.listWallets(), isEmpty);
      });
    });

    // A pair the screens show must be a pair for the delete too: otherwise the
    // delete of the BitBox would take the software wallet's key along.
    group('a pair beside a BitBox row without a usable address', () {
      final software = _info(id: 1, address: _debugAddress, type: WalletType.software);
      final hardware = _info(
        id: 2,
        name: 'Hardware',
        address: '0x0000000000000000000000000000000000000002',
        type: WalletType.bitbox,
      );
      final unusable = _info(id: 3, address: '', type: WalletType.bitbox);

      setUp(() {
        pairedAddress = hardware.address;
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => repo.listWalletInfos()).thenAnswer((_) async => [unusable, software, hardware]);
        when(() => repo.getWalletInfo(1)).thenAnswer((_) async => software);
        when(() => repo.getWalletInfo(2)).thenAnswer((_) async => hardware);
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(hardware.address));
        when(() => appStore.isWalletLoaded).thenReturn(false);
      });

      test('is listed as the pair', () async {
        expect((await service.listWallets()).map((wallet) => wallet.id), [1, 2]);
      });

      for (final (current, other) in [(1, 2), (2, 1)]) {
        test('deleting row $current keeps row $other and the seed key', () async {
          when(() => settings.currentWalletId).thenReturn(current);

          expect(await service.hasOtherWallet(), isTrue);
          expect(await service.deleteCurrentWallet(hardwareWalletEntries: true), other);
          verify(() => repo.purgeWallet(current, keepSeedKeyForOtherWallet: true)).called(1);
          verify(() => settings.saveCurrentWalletId(other)).called(1);
        });
      }

      test('reconnects and pairs the usable BitBox', () async {
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => hardware.address);

        expect((await service.existingBitboxWallet()).id, 2);
        expect((await service.addBitboxWallet('BitBox')).id, 2);
        verifyNever(() => repo.updateAddress(any(), any()));
      });

      test('two unusable rows alone still take a pairing', () async {
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [unusable, _info(id: 4, address: '', type: WalletType.bitbox), software],
        );
        when(() => settings.currentWalletId).thenReturn(1);
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => hardware.address);

        expect((await service.addBitboxWallet('BitBox')).id, 3);
        verify(() => repo.updateAddress(3, hardware.address)).called(1);
      });
    });

    // An older app version kept the row of a software wallet whose key a later
    // delete removed; the BitBox was set up fresh afterwards.
    group('a BitBox beside a software row without its seed key', () {
      setUp(() {
        pairedAddress = _debugAddress;
        when(() => repo.hasSeedKey()).thenAnswer((_) async => false);
        when(() => repo.listWalletInfos()).thenAnswer(
          (_) async => [
            _info(id: 1, name: 'Old', address: '0x0000000000000000000000000000000000000002', type: WalletType.software),
            _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          ],
        );
        when(() => repo.getWalletInfo(2)).thenAnswer(
          (_) async =>
              _info(id: 2, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
        );
        when(() => settings.currentWalletId).thenReturn(2);
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));
        when(() => appStore.isWalletLoaded).thenReturn(false);
      });

      test('the software row is no wallet beside it and is not listed', () async {
        expect(await service.hasOtherWallet(), isFalse);
        expect((await service.listWallets()).map((wallet) => wallet.id), [2]);
      });

      test('the delete of the BitBox leaves no current wallet', () async {
        expect(await service.deleteCurrentWallet(hardwareWalletEntries: true), isNull);

        verify(() => repo.purgeWallet(2, keepSeedKeyForOtherWallet: false)).called(1);
        verify(() => settings.removeCurrentWalletId()).called(1);
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('the reconnect still finds the current BitBox', () async {
        when(() => bitbox.getEthAddress()).thenAnswer((_) async => _debugAddress);

        expect((await service.existingBitboxWallet()).id, 2);
      });

      test('with the key the same rows are a pair', () async {
        when(() => repo.hasSeedKey()).thenAnswer((_) async => true);

        expect(await service.hasOtherWallet(), isTrue);
      });

      test('a current software wallet counts whatever the key says', () async {
        when(() => settings.currentWalletId).thenReturn(1);

        expect(await service.hasOtherWallet(), isTrue);
        verifyNever(() => repo.hasSeedKey());
      });

      test('a key that cannot be read deletes nothing', () async {
        when(() => repo.hasSeedKey()).thenThrow(Exception('keychain'));

        await expectLater(
          service.deleteCurrentWallet(hardwareWalletEntries: true),
          throwsException,
        );

        verifyNever(
          () => repo.purgeWallet(
            any(),
            keepSeedKeyForOtherWallet: any(named: 'keepSeedKeyForOtherWallet'),
          ),
        );
      });
    });

    group('switchCurrentWallet', () {
      test('locks an unlocked SoftwareWallet, clears the session, and returns the new row',
          () async {
        final session = _MockSessionCache();
        when(() => session.clear()).thenAnswer((_) async {});
        when(() => appStore.sessionCache).thenReturn(session);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        final unlocked = SoftwareWallet(9, 'Main', _testMnemonic);
        AWallet? written;
        when(() => appStore.wallet).thenReturn(unlocked);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          written = newWallet;
          return newWallet;
        });
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async =>
              _info(id: 3, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
        );
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));

        final switched = await service.switchCurrentWallet(3);

        expect(written, isA<SoftwareViewWallet>());
        verify(() => session.clear()).called(1);
        verify(() => settings.saveCurrentWalletId(3)).called(1);
        expect(switched, isA<BitboxWallet>());
        expect(switched.id, 3);
      });

      test('does not lock a view wallet or BitBox, still clears the session', () async {
        final session = _MockSessionCache();
        when(() => session.clear()).thenAnswer((_) async {});
        when(() => appStore.sessionCache).thenReturn(session);
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenReturn(
          SoftwareViewWallet(9, 'Main', _debugAddress),
        );
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async =>
              _info(id: 3, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
        );
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));

        await service.switchCurrentWallet(3);

        verifyNever(() => appStore.wallet = any(that: isA<AWallet>()));
        verify(() => session.clear()).called(1);
        verify(() => settings.saveCurrentWalletId(3)).called(1);
      });

      test('skips lock when no wallet is loaded yet', () async {
        final session = _MockSessionCache();
        when(() => session.clear()).thenAnswer((_) async {});
        when(() => appStore.sessionCache).thenReturn(session);
        when(() => appStore.isWalletLoaded).thenReturn(false);
        when(() => repo.getWalletInfo(3)).thenAnswer(
          (_) async =>
              _info(id: 3, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
        );
        when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));

        await service.switchCurrentWallet(3);

        verifyNever(() => appStore.wallet);
        verify(() => session.clear()).called(1);
      });

      test('a row that cannot be read keeps the current wallet and the session', () async {
        final session = _MockSessionCache();
        when(() => session.clear()).thenAnswer((_) async {});
        when(() => appStore.sessionCache).thenReturn(session);
        when(() => appStore.isWalletLoaded).thenReturn(false);
        when(() => repo.getWalletInfo(3)).thenThrow(StateError('db'));

        await expectLater(service.switchCurrentWallet(3), throwsStateError);

        verifyNever(() => settings.saveCurrentWalletId(any()));
        verifyNever(() => session.clear());
      });

      group('mayStore', () {
        setUp(() {
          final session = _MockSessionCache();
          when(() => session.clear()).thenAnswer((_) async {});
          when(() => appStore.sessionCache).thenReturn(session);
          when(() => appStore.isWalletLoaded).thenReturn(false);
          when(() => repo.getWalletInfo(3)).thenAnswer(
            (_) async =>
                _info(id: 3, name: 'Hardware', address: _debugAddress, type: WalletType.bitbox),
          );
          when(() => bitbox.getCredentials(any())).thenReturn(BitboxCredentials(_debugAddress));
        });

        test('false stores nothing and throws WalletSwitchCancelledException', () async {
          var asked = 0;

          await expectLater(
            service.switchCurrentWallet(
              3,
              mayStore: () {
                asked++;
                return false;
              },
            ),
            throwsA(isA<WalletSwitchCancelledException>()),
          );

          expect(asked, 1);
          verifyNever(() => settings.saveCurrentWalletId(any()));
        });

        test('true stores the id once it was asked', () async {
          var asked = 0;
          when(() => settings.saveCurrentWalletId(3)).thenAnswer((_) async {
            expect(asked, 1);
            return true;
          });

          final switched = await service.switchCurrentWallet(
            3,
            mayStore: () {
              asked++;
              return true;
            },
          );

          expect(switched.id, 3);
          verify(() => settings.saveCurrentWalletId(3)).called(1);
        });

        test('is not asked when the row cannot be read', () async {
          when(() => repo.getWalletInfo(3)).thenThrow(StateError('db'));
          var asked = 0;

          await expectLater(
            service.switchCurrentWallet(3, mayStore: () => ++asked > 0),
            throwsStateError,
          );

          expect(asked, 0);
          verifyNever(() => settings.saveCurrentWalletId(any()));
        });
      });
    });

    group('discardOrphanedSeedKeys', () {
      test('delegates to the repository, which keeps the key of an existing wallet', () async {
        when(() => repo.discardOrphanedSeedKeys()).thenAnswer((_) async => true);

        expect(await service.discardOrphanedSeedKeys(), isTrue);

        verify(() => repo.discardOrphanedSeedKeys()).called(1);
        verifyNever(() => repo.purgeWallet(
        any(),
        keepSeedKeyForOtherWallet: any(named: 'keepSeedKeyForOtherWallet'),
      ));
      });
    });

    group('clearSeedKeysWithoutSeedWallet', () {
      test('delegates to the repository, which keeps the key of an existing wallet', () async {
        when(() => repo.clearSeedKeysWithoutSeedWallet()).thenAnswer((_) async => true);

        expect(await service.clearSeedKeysWithoutSeedWallet(), isTrue);

        verify(() => repo.clearSeedKeysWithoutSeedWallet()).called(1);
        verifyNever(() => repo.purgeWallet(
        any(),
        keepSeedKeyForOtherWallet: any(named: 'keepSeedKeyForOtherWallet'),
      ));
      });
    });

    group('hasOrphanedSeedKeys', () {
      test('delegates to the repository and deletes nothing', () async {
        when(() => repo.hasOrphanedSeedKeys()).thenAnswer((_) async => true);

        expect(await service.hasOrphanedSeedKeys(), isTrue);

        verify(() => repo.hasOrphanedSeedKeys()).called(1);
        verifyNever(() => repo.discardOrphanedSeedKeys());
      });
    });

    group('currentWalletExists', () {
      test('is false without a current wallet id', () async {
        when(() => settings.currentWalletId).thenReturn(null);

        expect(await service.currentWalletExists(), isFalse);
        verifyNever(() => repo.getWalletInfo(any()));
      });

      test('is false when the current wallet id has no row', () async {
        when(() => settings.currentWalletId).thenReturn(4);
        when(() => repo.getWalletInfo(4)).thenAnswer((_) async => null);

        expect(await service.currentWalletExists(), isFalse);
      });

      test('is true when the current wallet row exists', () async {
        when(() => settings.currentWalletId).thenReturn(4);
        when(() => repo.getWalletInfo(4)).thenAnswer(
          (_) async => _info(id: 4, name: 'BitBox', address: '0x1', type: WalletType.bitbox),
        );

        expect(await service.currentWalletExists(), isTrue);
      });
    });

    group('hasWallet', () {
      test('returns true when a current id is set', () {
        when(() => settings.currentWalletId).thenReturn(1);

        expect(service.hasWallet(), isTrue);
      });

      test('returns false when no current id is set', () {
        when(() => settings.currentWalletId).thenReturn(null);

        expect(service.hasWallet(), isFalse);
      });
    });

    group('validateSeed', () {
      test('accepts a valid bip39 mnemonic', () {
        expect(service.validateSeed(_testMnemonic), isTrue);
      });

      test('rejects an obviously invalid mnemonic', () {
        expect(service.validateSeed('not a valid seed phrase at all'), isFalse);
      });

      test('rejects an empty string', () {
        expect(service.validateSeed(''), isFalse);
      });

      test('rejects a mnemonic with a wrong checksum word', () {
        // Replace the final checksum word with a different valid bip39 word.
        const broken = 'test test test test test test test test test test test ability';
        expect(service.validateSeed(broken), isFalse);
      });
    });

    group('ensureCurrentWalletUnlocked', () {
      test('promotes a SoftwareViewWallet to a SoftwareWallet', () async {
        final view = SoftwareViewWallet(7, 'Main', _debugAddress);
        final stored = <AWallet>[view];
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);
        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );

        await service.ensureCurrentWalletUnlocked();

        expect(stored.last, isA<SoftwareWallet>());
        expect((stored.last as SoftwareWallet).seed, _testMnemonic);
      });

      test('is a no-op when the current wallet is not a SoftwareViewWallet', () async {
        final unlocked = SoftwareWallet(7, 'Main', _testMnemonic);
        when(() => appStore.wallet).thenReturn(unlocked);

        await service.ensureCurrentWalletUnlocked();

        verifyNever(() => repo.getUnlockedWalletById(any()));
      });

      test('a failed unlock gives its slot back, so the next flow locks on release', () async {
        final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);
        when(() => repo.getUnlockedWalletById(7)).thenThrow(StateError('decrypt failed'));

        await expectLater(service.ensureCurrentWalletUnlocked(), throwsStateError);
        expect(stored.last, isA<SoftwareViewWallet>());

        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        final hold = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());

        await service.lockCurrentWallet(hold);
        expect(
          stored.last,
          isA<SoftwareViewWallet>(),
          reason: 'the only holder released, so the mnemonic is dropped at once',
        );
      });
    });

    group('lockCurrentWallet', () {
      // Tests in this group assume a loaded wallet — the "no wallet loaded
      // yet" path is explicitly tested below by overriding to false.
      setUp(() {
        when(() => appStore.isWalletLoaded).thenReturn(true);
      });

      test('replaces an unlocked SoftwareWallet with its SoftwareViewWallet counterpart', () async {
        final unlocked = SoftwareWallet(9, 'Main', _testMnemonic);
        AWallet? written;
        when(() => appStore.wallet).thenReturn(unlocked);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          written = newWallet;
          return newWallet;
        });
        final hold = await service.ensureCurrentWalletUnlocked();

        await service.lockCurrentWallet(hold);

        expect(written, isA<SoftwareViewWallet>());
        expect(written!.id, 9);
        expect(written!.name, 'Main');
      });

      test('a hold the service did not hand out releases nothing', () async {
        when(() => appStore.wallet).thenReturn(SoftwareWallet(9, 'Main', _testMnemonic));

        await service.lockCurrentWallet(WalletUnlockHold.forTest());

        verifyNever(() => appStore.wallet = any(that: isA<AWallet>()));
      });

      test('a hold released twice releases only once', () async {
        final stored = <AWallet>[SoftwareWallet(9, 'Main', _testMnemonic)];
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        final first = await service.ensureCurrentWalletUnlocked();
        final second = await service.ensureCurrentWalletUnlocked();

        await service.lockCurrentWallet(first);
        await service.lockCurrentWallet(first);

        expect(stored.last, isA<SoftwareWallet>(), reason: 'the second holder still signs');
        await service.lockCurrentWallet(second);
        expect(stored.last, isA<SoftwareViewWallet>());
      });

      // Pre-load guard: the last hold's release only locks a wallet that is
      // loaded into AppStore.wallet. With no wallet loaded the early return on
      // !isWalletLoaded keeps the sign flow's finally free of a try/catch
      // around an "expected" Exception('No Wallet set') from appStore.wallet.
      // (The background lock goes through forceLockCurrentWallet, which has
      // its own guard.)
      test('is a no-op when no wallet has been loaded yet', () async {
        when(() => appStore.wallet).thenReturn(SoftwareWallet(9, 'Main', _testMnemonic));
        final hold = await service.ensureCurrentWalletUnlocked();
        clearInteractions(appStore);
        when(() => appStore.isWalletLoaded).thenReturn(false);

        await service.lockCurrentWallet(hold);

        // Never even reaches the wallet getter — no MissingStubError, no
        // write, no exception leaking to the unawaited caller.
        verifyNever(() => appStore.wallet);
        verifyNever(() => appStore.wallet = any(that: isA<AWallet>()));
      });
    });

    group('ensure/lock reentrancy', () {
      // Tests in this group exercise lockCurrentWallet end-to-end, so the
      // pre-load guard expects a positive isWalletLoaded.
      setUp(() {
        when(() => appStore.isWalletLoaded).thenReturn(true);
      });

      // App-lifecycle hidden force-locks while a sign flow holds the wallet.
      // Sequence:
      //   flow X ensure → hold X active, wallet unlocked
      //   _onHidden force lock → no active hold, wallet flipped to view
      //   flow X finally lock(X) → X was dropped, so nothing is released and
      //     nothing is written.
      // This test pins that contract.
      test('a release after the background lock is a no-op and the next ensure works', () async {
        final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);
        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );

        // Sign flow opens the contract.
        final hold = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>(), reason: 'sign flow unlocked the wallet');

        // App-lifecycle hidden fires concurrently — drops to view wallet.
        service.forceLockCurrentWallet();
        expect(
          stored.last,
          isA<SoftwareViewWallet>(),
          reason: 'lifecycle lock flipped the wallet to its view form',
        );
        final writes = stored.length;

        // Sign flow finally — its hold was dropped, so nothing happens.
        await service.lockCurrentWallet(hold);
        expect(stored, hasLength(writes), reason: 'a dropped hold releases nothing');

        // A subsequent ensure must still produce a usable unlocked wallet.
        await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>(), reason: 'next ensure starts cleanly');
      });

      // Race: flow A and flow B both call ensureCurrentWalletUnlocked while
      // the wallet is locked. A finishes its sign + lock first; B is still
      // mid-sign and must see an unlocked wallet. Without the holds A's lock
      // would tear the mnemonic out from under B and the next
      // sign call would hit _LockedCredentials → UnsupportedError.
      test('two parallel ensures + one lock leave the wallet unlocked', () async {
        final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);
        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );

        // Flow A: ensure + lock (e.g. confirmPayment finishing first).
        final holdA = await service.ensureCurrentWalletUnlocked();
        // Flow B enters its ensure while A is still holding the contract.
        final holdB = await service.ensureCurrentWalletUnlocked();
        // Flow A releases — B still holds, so the wallet must stay unlocked.
        await service.lockCurrentWallet(holdA);

        expect(
          stored.last,
          isA<SoftwareWallet>(),
          reason: 'second holder must keep the wallet unlocked',
        );

        // Flow B releases — now the wallet locks back to the view form.
        await service.lockCurrentWallet(holdB);
        expect(
          stored.last,
          isA<SoftwareViewWallet>(),
          reason: 'last holder release flips back to view wallet',
        );
      });

      // A release while another ensure is still in flight: the in-flight
      // ensure already holds the contract, so the release must not flip the
      // wallet back to a view wallet under it.
      test('a release while another ensure is in flight keeps the wallet unlocked', () async {
        final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);
        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );

        final holdA = await service.ensureCurrentWalletUnlocked();
        // Flow B starts without being awaited yet.
        final ensureB = service.ensureCurrentWalletUnlocked();

        await service.lockCurrentWallet(holdA);
        final holdB = await ensureB;

        expect(
          stored.last,
          isA<SoftwareWallet>(),
          reason: 'a release must not shadow an ensure that is still in flight',
        );

        await service.lockCurrentWallet(holdB);
        expect(
          stored.last,
          isA<SoftwareViewWallet>(),
          reason: 'final holder release flips back to view wallet',
        );
      });

      // The `_onHidden` race: a single sign-flow ensure is still mid-unlock
      // when `forceLockCurrentWallet` fires from the app-lifecycle hidden hook.
      // Without invalidating the in-flight unlock, its resolution would
      // write the unlocked [SoftwareWallet] back to [AppStore.wallet]
      // AFTER the lock — resurfacing the mnemonic in memory until either
      // the 60s safety net or the sign-flow `finally lock` clears it
      // again. The 60s window is best-effort under iOS isolate suspension
      // (the gap #485 set out to close in the first place), so the fix
      // closes it at the source: the lock invalidates `_unlockInFlight`
      // and the ensure skips its write.
      test('lock during a single in-flight unlock does not resurface the mnemonic', () async {
        final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);

        // Pin the unlock mid-flight so we can fire the lock exactly between
        // the ensure starting and its DB read resolving.
        final gate = Completer<WalletInfo>();
        when(() => repo.getUnlockedWalletById(7)).thenAnswer((_) => gate.future);

        // Sign-flow ensure starts, its hold is active, blocks on gated read.
        final ensure = service.ensureCurrentWalletUnlocked();

        // App-lifecycle hidden fires — the hold is dropped; the wallet is
        // still a SoftwareViewWallet, so without the invalidation the pending
        // unlock would leak through.
        service.forceLockCurrentWallet();
        expect(
          stored.last,
          isA<SoftwareViewWallet>(),
          reason: 'lock observed the still-view wallet — nothing to flip',
        );

        // Release the gated DB read so the in-flight ensure resolves.
        gate.complete(
          _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        await ensure;

        // The fix: the post-resolve write is gated on the in-flight token
        // still matching, which the lock invalidated. So the mnemonic
        // never lands in [AppStore.wallet] after the user covered the app.
        expect(
          stored.last,
          isA<SoftwareViewWallet>(),
          reason:
              'in-flight unlock invalidated by intervening lock must not '
              'resurface the mnemonic',
        );
        // Pin the mechanism, not just the outcome: the `_unlockInFlight`
        // gate must suppress the post-resolve write — never let a future
        // refactor pass this test by tolerating the write and clearing it
        // again from somewhere else (which would still expose the mnemonic
        // to any code path observing `AppStore.wallet` between the writes).
        verifyNever(() => appStore.wallet = any(that: isA<SoftwareWallet>()));
      });

      // The 60s safety net is the hard cap on the in-memory mnemonic
      // lifetime — it drops every active hold so a stuck holder
      // can't keep the key resident past the safety window. fake_async
      // drives the wall-clock so we don't actually wait 60s; no
      // Future.delayed in the test.
      test('post-unlock timer force-locks after 60s even with a holder still open', () {
        fakeAsync((async) {
          final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
          when(() => appStore.wallet).thenAnswer((_) => stored.last);
          when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
            final newWallet = inv.positionalArguments.single as AWallet;
            stored.add(newWallet);
            return newWallet;
          });
          when(() => settings.currentWalletId).thenReturn(7);
          when(() => repo.getUnlockedWalletById(7)).thenAnswer(
            (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
          );

          // Open a holder — no matching lockCurrentWallet, so its hold stays
          // active. Only the 60s timer can flip back to view-wallet.
          service.ensureCurrentWalletUnlocked();
          async.flushMicrotasks();
          expect(
            stored.last,
            isA<SoftwareWallet>(),
            reason: 'sign-flow ensure must land an unlocked wallet first',
          );

          // Just shy of the timeout — still unlocked.
          async.elapse(const Duration(seconds: 59));
          expect(
            stored.last,
            isA<SoftwareWallet>(),
            reason: 'safety net must not fire before its window elapses',
          );

          // Cross the timeout — forceLockCurrentWallet drops every hold and
          // flips the wallet back to view form regardless of the open holder.
          async.elapse(const Duration(seconds: 2));
          expect(
            stored.last,
            isA<SoftwareViewWallet>(),
            reason: 'forceLockCurrentWallet must drop the holds and the mnemonic',
          );

          // After the force-lock, the next ensure must still work.
          service.ensureCurrentWalletUnlocked();
          async.flushMicrotasks();
          expect(
            stored.last,
            isA<SoftwareWallet>(),
            reason: 'the next unlock cycle starts cleanly after a force lock',
          );

          // Drain the safety-net timer that the second ensure armed —
          // otherwise the fakeAsync `pendingTimers` assertion below would
          // flag a leak.
          async.elapse(const Duration(seconds: 61));
        });
      });

      // Each ensure re-arms the safety-net timer; the timeout window
      // extends to "60s after the latest ensure" rather than "60s after
      // the first ensure". Without re-arming, a long-running sign that
      // briefly re-checks the wallet would be cut off mid-flight.
      test('a second ensure re-arms the post-unlock timer', () {
        fakeAsync((async) {
          final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
          when(() => appStore.wallet).thenAnswer((_) => stored.last);
          when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
            final newWallet = inv.positionalArguments.single as AWallet;
            stored.add(newWallet);
            return newWallet;
          });
          when(() => settings.currentWalletId).thenReturn(7);
          when(() => repo.getUnlockedWalletById(7)).thenAnswer(
            (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
          );

          // First ensure arms the timer at t=0.
          service.ensureCurrentWalletUnlocked();
          async.flushMicrotasks();
          expect(stored.last, isA<SoftwareWallet>());

          // At t=40s, a second ensure must re-arm the timer to fire at t=100s.
          async.elapse(const Duration(seconds: 40));
          service.ensureCurrentWalletUnlocked();
          async.flushMicrotasks();

          // At t=80s the original timer would have fired (40s+60s=100s for
          // the rearmed one; original would have fired at t=60s). Verify the
          // wallet is still unlocked, i.e. the original timer was cancelled.
          async.elapse(const Duration(seconds: 40));
          expect(
            stored.last,
            isA<SoftwareWallet>(),
            reason:
                'second ensure must cancel the original timer and re-arm '
                'for another 60s — otherwise long-running signs would be cut off',
          );

          // At t=110s the re-armed timer (set at t=40s) has fired.
          async.elapse(const Duration(seconds: 30));
          expect(
            stored.last,
            isA<SoftwareViewWallet>(),
            reason:
                'the re-armed timer eventually fires at +60s from the '
                'most-recent ensure',
          );
        });
      });

      // Two overlapping ensures must coalesce onto a single DB read +
      // AES-GCM decrypt, not trigger the repository twice. Functionally
      // both versions would land on the same SoftwareWallet, but the
      // extra decrypt is wasteful.
      test('two parallel ensures dedupe the repository decrypt', () async {
        final stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);

        final gate = Completer<WalletInfo>();
        when(() => repo.getUnlockedWalletById(7)).thenAnswer((_) => gate.future);

        final ensureA = service.ensureCurrentWalletUnlocked();
        final ensureB = service.ensureCurrentWalletUnlocked();

        gate.complete(
          _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        await Future.wait([ensureA, ensureB]);

        verify(() => repo.getUnlockedWalletById(7)).called(1);
        expect(stored.last, isA<SoftwareWallet>());
      });
    });

    group('forceLockCurrentWallet', () {
      late List<AWallet> stored;

      setUp(() {
        stored = <AWallet>[SoftwareViewWallet(7, 'Main', _debugAddress)];
        when(() => appStore.isWalletLoaded).thenReturn(true);
        when(() => appStore.wallet).thenAnswer((_) => stored.last);
        when(() => appStore.wallet = any(that: isA<AWallet>())).thenAnswer((inv) {
          final newWallet = inv.positionalArguments.single as AWallet;
          stored.add(newWallet);
          return newWallet;
        });
        when(() => settings.currentWalletId).thenReturn(7);
        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
      });

      test('drops the mnemonic while several holders are still open', () async {
        final first = await service.ensureCurrentWalletUnlocked();
        final second = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());

        service.forceLockCurrentWallet();

        expect(stored.last, isA<SoftwareViewWallet>());
        expect(stored.last.id, 7);

        // The holders' own releases afterwards are no-ops, and the next unlock
        // cycle starts with no active hold.
        await service.lockCurrentWallet(first);
        await service.lockCurrentWallet(second);
        expect(stored.last, isA<SoftwareViewWallet>());
        final next = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());
        await service.lockCurrentWallet(next);
        expect(stored.last, isA<SoftwareViewWallet>());
      });

      test('unlock throws, then force lock, then one ensure/lock pair ends locked', () async {
        when(() => repo.getUnlockedWalletById(7)).thenThrow(StateError('decrypt failed'));
        await expectLater(service.ensureCurrentWalletUnlocked(), throwsStateError);

        service.forceLockCurrentWallet();

        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        final hold = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());
        await service.lockCurrentWallet(hold);
        expect(stored.last, isA<SoftwareViewWallet>(), reason: 'nothing may stay owed');
      });

      test('an unlock that fails after a force lock dropped its slot owes nothing', () async {
        final gate = Completer<WalletInfo>();
        when(() => repo.getUnlockedWalletById(7)).thenAnswer((_) => gate.future);

        final failing = service.ensureCurrentWalletUnlocked();
        service.forceLockCurrentWallet();
        gate.completeError(StateError('decrypt failed'));
        await expectLater(failing, throwsStateError);

        when(() => repo.getUnlockedWalletById(7)).thenAnswer(
          (_) async => _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        final hold = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());
        await service.lockCurrentWallet(hold);
        expect(stored.last, isA<SoftwareViewWallet>(), reason: 'the failed caller left no release');
      });

      test('a dropped holder releasing late does not lock a newer holder out', () async {
        final old = await service.ensureCurrentWalletUnlocked();
        service.forceLockCurrentWallet();
        expect(stored.last, isA<SoftwareViewWallet>());

        final newer = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());

        await service.lockCurrentWallet(old); // the dropped holder's late release
        expect(stored.last, isA<SoftwareWallet>(), reason: 'the new holder still signs');

        await service.lockCurrentWallet(newer);
        expect(stored.last, isA<SoftwareViewWallet>());
      });

      test('a dropped holder that never releases does not delay the next lock', () async {
        await service.ensureCurrentWalletUnlocked(); // never released
        service.forceLockCurrentWallet();

        for (var flow = 0; flow < 3; flow++) {
          final hold = await service.ensureCurrentWalletUnlocked();
          expect(stored.last, isA<SoftwareWallet>());
          await service.lockCurrentWallet(hold);
          expect(
            stored.last,
            isA<SoftwareViewWallet>(),
            reason: 'flow $flow: its own release drops the mnemonic at once',
          );
        }
      });

      test('a newer holder releasing before the dropped one locks at once', () async {
        final old = await service.ensureCurrentWalletUnlocked();
        service.forceLockCurrentWallet();
        final newer = await service.ensureCurrentWalletUnlocked();

        await service.lockCurrentWallet(newer);
        expect(stored.last, isA<SoftwareViewWallet>());
        final writes = stored.length;

        await service.lockCurrentWallet(old);
        expect(stored, hasLength(writes), reason: 'the late release changes nothing');
        final again = await service.ensureCurrentWalletUnlocked();
        expect(stored.last, isA<SoftwareWallet>());
        await service.lockCurrentWallet(again);
        expect(stored.last, isA<SoftwareViewWallet>());
      });

      test('discards unlocks that are still in flight', () async {
        final gate = Completer<WalletInfo>();
        when(() => repo.getUnlockedWalletById(7)).thenAnswer((_) => gate.future);

        final ensureA = service.ensureCurrentWalletUnlocked();
        final ensureB = service.ensureCurrentWalletUnlocked();

        service.forceLockCurrentWallet();
        gate.complete(
          _info(id: 7, name: 'Main', seed: _testMnemonic, type: WalletType.software),
        );
        await Future.wait([ensureA, ensureB]);

        expect(stored.last, isA<SoftwareViewWallet>());
        verifyNever(() => appStore.wallet = any(that: isA<SoftwareWallet>()));
      });

      test('cancels the post-unlock timer', () {
        fakeAsync((async) {
          service.ensureCurrentWalletUnlocked();
          async.flushMicrotasks();
          expect(stored.last, isA<SoftwareWallet>());

          service.forceLockCurrentWallet();

          expect(async.pendingTimers, isEmpty);
          expect(stored.last, isA<SoftwareViewWallet>());
        });
      });

      test('is a no-op when no wallet has been loaded yet', () {
        when(() => appStore.isWalletLoaded).thenReturn(false);

        service.forceLockCurrentWallet();

        verifyNever(() => appStore.wallet);
        verifyNever(() => appStore.wallet = any(that: isA<AWallet>()));
      });
    });

    group('persistence failure resilience', () {
      test('commitGeneratedWallet propagates repository exception', () async {
        when(() => repo.createWallet(any(), any(), any(), any())).thenThrow(Exception('disk full'));

        final draft = await service.generateUncommittedSeedWallet('Main');

        expect(
          () => service.commitGeneratedWallet(draft),
          throwsA(isA<Exception>()),
        );
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });

      test('restoreWallet propagates repository exception without setting current', () async {
        when(() => repo.createWallet(any(), any(), any(), any())).thenThrow(Exception('disk full'));

        expect(
          () => service.restoreWallet('Restored', _testMnemonic),
          throwsA(isA<Exception>()),
        );
        verifyNever(() => settings.saveCurrentWalletId(any()));
      });
    });
  });
}
