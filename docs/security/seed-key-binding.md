# Seed key binding

The seed (recovery phrase) is stored AES-GCM encrypted in the SQLCipher database. This page
describes how the key that decrypts it (the *seed key*) is protected.

## Stored forms

| Entry | Where | Content |
|---|---|---|
| `wallet.mnemonic.key.bound.v1` | `flutter_secure_storage` | `v1:<salt>:<iterations>:<data>`: the seed key, AES-GCM encrypted under a key derived from the PIN (PBKDF2-HMAC-SHA256, own salt, 250 000 iterations), then wrapped by the device key |
| `wallet.mnemonic.key.bound.v1.staged` | `flutter_secure_storage` | the same for a new PIN while a PIN change runs |
| Device key | Android Keystore (AES-256-GCM, StrongBox when available) / iOS Secure Enclave (P-256, ECIES; a non-extractable keychain key where there is no Secure Enclave) | never leaves the secure hardware; no user authentication; `WhenUnlockedThisDeviceOnly` on iOS |
| Biometric copy | Android: RSA key pair in the Keystore, private key usable only after a strong biometric check (`BiometricPrompt` with `CryptoObject`), invalidated by an enrollment change; iOS: keychain item with `biometryCurrentSet`, `WhenPasscodeSetThisDeviceOnly` | only while biometric unlock is on |
| `wallet.mnemonic.encryption.key` | `flutter_secure_storage` | the unbound seed key; exists only before the first PIN (onboarding) and on installations that have not entered their PIN since the update |

Code: `lib/packages/security/seed_key_service.dart`, `SeedKeyStore.kt` / `SeedKeyChannel.kt`
(Android), `SeedKeyStore.swift` / `SeedKeyChannel.swift` (iOS).

## Life cycle

- **Session.** A correct PIN or a successful biometric check releases the seed key into memory.
  It is dropped when the PIN gate locks again, on "Forgot PIN" and on wallet delete. Without a
  released key no seed can be decrypted (`SeedKeyLockedException`).
- **First PIN.** The binding to the new PIN is written (staged, then final, around the PIN
  credential), then the unbound key is deleted once the stored binding has been read back and
  yields exactly the same key.
- **PIN change.** The released key is bound to the new PIN: staged binding → credential →
  final binding. An interruption at any point leaves a binding that opens with the PIN that is
  stored. A PIN change while the key is not released is refused before the PIN is written.
- **Migration.** Existing installations keep their unbound key until the first correct PIN
  after the update; then the same steps as for the first PIN run. If the device key cannot be
  used at that moment, the unbound key stays and the next unlock tries again. Biometric unlock
  needs the PIN once after the update, which also writes the biometric copy.
- **Delete / wipe.** Every copy (unbound, bound, staged, biometric) and both hardware keys are
  removed.
- **Left-over state without its wallet (iOS reinstall, restored device backup).** The keychain
  (binding, PIN credential, biometric flag) outlives an uninstall, and a device backup restored
  on another phone brings the keychain and the stored wallet id but not the wallet database,
  which is excluded from backups. At every start, before the PIN state and the wallet are read
  (`WalletWipeService.finishPending`), a stored binding is removed together with every other
  copy and both hardware keys when no stored wallet holds a seed
  (`WalletRepository.hasOrphanedSeedKeys`). The decision is taken first: if no existing wallet
  is current, the wipe sets its pending flag before anything is deleted, then removes every copy
  of the seed key and both hardware keys whenever no stored wallet holds a seed
  (`WalletRepository.clearSeedKeysWithoutSeedWallet`, also when the binding is already gone, so
  a clean-up cut off after the keychain copies finishes on the next start), and the rest of the
  left-over state (wallet id, PIN credential, biometric flag, lockout, accepted terms), so the
  app starts at onboarding and the wallet is restored with its recovery phrase. If a wallet
  without a seed (BitBox) is current, only the orphaned binding is removed
  (`WalletRepository.discardOrphanedSeedKeys`) and the wallet keeps its id and PIN. Nothing is
  touched while a wallet row with a seed exists.
- **Binding that does not open on this device.** If a wallet row with a seed exists but its
  binding does not open with the correct PIN (`SeedKeyUnavailableException`: the device key is
  missing or does not open the stored data), the lock screen shows the existing "PIN cannot be
  verified" state: the number pad is blocked and the text points to "Forgot PIN?" and the
  restore with the recovery phrase. The wallet is not opened. A device key that is only
  unusable for a moment does not lead there: the wallet opens and the next unlock tries again.

## Failure codes of the native key store

The native side reports `key_unavailable` only when the device key does not exist (Android:
no key under the alias; iOS: `errSecItemNotFound`), and `crypto` only when the stored data
fails its authentication check (Android: `AEADBadTagException`; iOS: the AES-GCM open of the
ECIES data fails, reported as `errSecParam`). Every other failure, and any code the Dart side
does not know, is `unavailable`: the next unlock tries again. On iOS a new device key is
created only when none exists.

## What the binding does

The app data holds the seed key only wrapped by the device key, which cannot be exported, so
opening it needs this device, the PIN and the app's PIN lockout. The biometric copy opens only
after a biometric check of the enrolled person.

## Native tests

`android/app/src/androidTest/.../SeedKeyStoreTest.kt` (instrumented) and
`ios/RunnerTests/RunnerTests.swift` (XCTest) need an emulator or a simulator. They run in the
manual workflow `native-security-tests.yaml` (`workflow_dispatch`): a cold emulator or macOS
runner takes longer than the 10 minutes a pull request run may take (`docs/testing.md`, CI).
Run it after a change to the native key store, the channel or their wiring (`SeedKeyStore.*`,
`SeedKeyChannel.*`, `MainActivity.kt`, `AppDelegate.swift`, `ios/Runner.xcodeproj/project.pbxproj`,
`android/app/build.gradle`, `lib/packages/security/seed_key_channel_adapter.dart`). The
biometric tests report *skipped* where the emulator or simulator has no enrolled biometrics.

## Manual check of the upgrade migration (device)

Run on one Android device and one iPhone, each with a screen lock and an enrolled biometric.

1. Install the last store build (before this change). Create a wallet, note the 12 words, set
   the PIN, enable biometric unlock. Note the balance and the address.
2. Install this build over it (no uninstall).
3. Start the app. Expected: the biometric prompt does not appear (or reports that the PIN is
   needed); the PIN pad is shown.
4. Enter the PIN. Expected: the dashboard opens with the same address.
5. Open Settings → recovery phrase. Expected: the same 12 words after the PIN step-up.
6. Close the app completely, start it again, unlock with biometrics. Expected: unlock works.
7. Settings → change the PIN. Close the app, start it, unlock with the new PIN. Expected: works;
   the old PIN is refused.
8. Re-enroll biometrics in the system settings (add a finger / reset Face ID), start the app.
   Expected: biometric unlock reports that it is unavailable; the PIN works; after the PIN the
   biometric unlock works again.
9. Background the app for more than 5 minutes, resume, unlock with the PIN, send or sell a
   small amount. Expected: signing works.
10. Settings → delete wallet. Expected: onboarding; restoring the 12 words gives the same
    address.
11. iPhone: restore a device backup of the phone onto a second phone and start the app.
    Expected: onboarding (no PIN screen of the old wallet); restoring the 12 words gives the
    same address, then a new PIN is set; after a restart the PIN unlocks the wallet.
12. iPhone only: with a wallet and a PIN set, uninstall the app and install this build again.
    Start it. Expected: onboarding (no PIN screen of the old wallet); creating a new wallet
    works (repeat with a restore of the 12 words: the same address); a new PIN is set and the
    dashboard opens; after a restart the PIN unlocks the wallet and the recovery phrase can be
    shown.
