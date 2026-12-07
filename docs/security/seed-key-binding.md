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
- **Device backup restored on another device.** The device key does not move with a backup, so
  the restored binding does not open there (`SeedKeyUnavailableException`). After the correct
  PIN the lock screen shows the existing "PIN cannot be verified" state: the number pad is
  blocked and the text points to "Forgot PIN?" and the restore with the recovery phrase. The
  wallet is not opened. A device key that is only unusable for a moment (any other failure)
  does not lead there: the wallet opens and the next unlock tries again. Before the update the
  restored unbound key opened the seed directly.

## What this protects against, and the remaining limit

A copy of the app data (a backup, a file-system extraction) contains the seed key only wrapped
by the device key, which cannot be exported. Trying PINs therefore has to happen on the device
itself, where the app's PIN lockout applies. The biometric copy opens only after a biometric
check of the enrolled person.

Remaining limit: on a fully compromised (rooted or jailbroken) device, malicious code running
as the app can call the Keystore / Secure Enclave directly and try PINs against the device key
without the app's lockout. The PIN space then bounds the effort. This is a property of every
design that does not require the device passcode or biometrics for the seed key, which the
owner decided against.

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
