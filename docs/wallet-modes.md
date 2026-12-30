# Wallet Modes

The realunit-app supports three wallet modes. Two are real user-facing options
(software and BitBox); the third (`debug`) is a developer-only address +
signature mode used to inspect a known wallet without holding its key
material. Each mode has a different signing capability, and any feature that
needs an EIP-712 signature must be gated on that capability before the user
is sent into the flow.

The enum lives at `lib/packages/wallet/wallet.dart`:

```dart
enum WalletType { software, bitbox, debug }
```

## Modes at a glance

| Mode | Holds key material? | EIP-712 signing | Typical user flow |
|---|---|---|---|
| `software` | yes (12-word seed, encrypted at rest) | signs in the background, near-zero user friction | full app — register, link wallet, trade |
| `bitbox` | yes (on the hardware device) | requires confirmation on the connected unlocked BitBox | full app — register, link wallet, trade |
| `debug` | no (address only, plus a stored signature attestation) | **cannot sign** — `DebugWalletAccount.signMessage` throws `UnsupportedError` | read-only browsing of a known address, plus any flow that the API accepts without a fresh signature (`AlreadyRegistered` only when no approved name still has to be signed) |

## A BitBox beside the software wallet

A software wallet may keep one BitBox beside it. The feature switch
`AppFeature.hardwareWallet` is declared in the environment files under
`lib/packages/config/features/`, but no code reads it yet: no build passes
`FEATURE_ENV`, so the switch does not gate the feature (CONTRIBUTING.md,
*Deviations of today's code from the model*).

**The entries are hidden until `FEATURE_ENV` is wired.** No build shows the
Settings rows *Hardware-Wallet* and *Guthaben verschieben* or the dashboard
wallet switcher: `SettingsPage` and `DashboardPage` mount them only with
`hardwareWalletEntries: true`, which the router never passes, and without it
they read no wallet list. No screen leads to the five routes of the feature
(`SettingsRoutes.hardwareWalletIntro`, `hardwareWalletBuy`,
`hardwareWalletSetup`, `hardwareWalletPaired`, `moveBalance`). The code and
its tests stay; a later change reads `AppFeature.hardwareWallet` through
`isFeatureEnabled` once every build passes `FEATURE_ENV`, and passes the result
as `hardwareWalletEntries`. Until then a user with one wallet sees the app as
before. The rules below describe the feature as it works once it is shown; the
behaviour for a single stored BitBox (detaching the device when its wallet is
deleted, the checksummed address, the address check before every signature)
applies today. The wrong-device screen
(`BitboxWrongDevice`, "Andere BitBox verbunden") appears only in the hidden
move-balance reconnect (`MoveBalanceCubit.reattachBitbox`), so it has no effect
without the hidden entries; the reconnect sheet of sell, buy, KYC and user data
keeps develop's pairing step.

The feature stores at most one software row
and one BitBox row; `WalletService.addBitboxWallet` is the only path that
stores the second row, and it refuses unless the current wallet is a software
wallet and, apart from BitBox rows, the only stored one. It also remembers the
address the connected device reported
(`SettingsRepository.pairedBitboxAddress`). Only the BitBox with that address
counts as the second wallet, and only the software wallet beside it. A BitBox
row an older app version left on the device is therefore not listed, receives no
shares and does not block a pairing, because nobody checked here that the user
still holds that device; pairing that same BitBox turns its row into the second
wallet. A second BitBox beside the paired one is refused. Pairing the
same BitBox again returns the stored row, so an interrupted pairing can be
repeated. A BitBox row without a usable address (stored by an older app
version) never counts; the pairing gives it its address. A debug
wallet never gets a second wallet. A software row whose seed key is gone (an
earlier delete removed the key and an older app version kept the row) is no
wallet beside a BitBox either: it is not listed, no shares move to it, and
deleting the BitBox leads to onboarding, not to that row. Deleting either
wallet of the pair forgets the paired address.

- **One current wallet.** `SettingsRepository.currentWalletId` names the
  wallet every flow uses. `walletType`, and with it every signing gate above,
  is always the type of the current wallet. The dashboard switcher and the
  move-balance flow change it only through `WalletService.switchCurrentWallet`,
  which locks the software wallet's mnemonic in memory and clears the session
  cache (auth token and stored sign-in signature), so the next API call signs
  in as the new address. A sign-in answer that arrives during or after a switch
  is dropped, never used for the other wallet, and an unlock that is still
  running cannot bring the left wallet back. Dashboard blocs are rebuilt per
  address, so balances and history never show the other wallet's data. A move
  between the two is one stored transaction; each wallet shows it with its own
  direction (`transactionTitleLabel`).
- **Only the wallet's own BitBox signs.** The device is asked for its address
  right before every signature (`BitboxCredentials`), on every path that signs
  and also with the entries hidden. Another BitBox signs nothing: it is
  detached from the wallet and the flow fails with the same
  `BitboxNotConnectedException` as after a lost connection. What the user then
  sees is up to the flow: most offer the reconnect, WalletConnect shows its
  general failure message.
- **Moving shares.** Software to BitBox uses the software wallet's transfer
  (the EIP-7702 delegation it signs in the background). BitBox to software
  signs the unsigned transaction the API builds on the BitBox. Before the
  device gets it, the app checks that the transaction is exactly a REALU
  `transfer` of the shown amount to the software wallet's address on the
  current chain and sends no ETH (`isExpectedHardwareTransferTx`, which reads
  the transaction with the decoders of the sell check,
  `Eip1559UnsignedTxDecoder` and `Erc20TransferCalldataDecoder`, and scales
  the shares by the token's decimals), and the confirmation shows the
  destination address to compare with the device. The gas is not capped: the
  API answer has no gas quote to compare the maximum fee with, so the fee the
  BitBox displays before the user confirms is the only protection against an
  excessive fee. Both directions switch the current wallet through
  `HomeBloc` (`SwitchWalletEvent`), which also resets WalletConnect.
- **Deleting.** Without the hidden entries (every build today) *Delete
  wallet*, *Forgot PIN* and the cancel of the BitBox address recovery work as
  before the feature, except that the BitBox of a deleted wallet is detached:
  the current row, every copy of the mnemonic key and,
  for *Delete wallet* and *Forgot PIN*, the PIN go, WalletConnect is reset as
  described in CONTRIBUTING.md, and the app returns to onboarding, whatever
  other rows an older app version left on the device. The same switch
  (`hardwareWalletEntries`) reaches `DeleteCurrentWalletEvent`,
  `DiscardUnrecoverableBitboxWalletEvent`, `WalletWipeService.wipe`,
  `WalletService.deleteCurrentWallet` and `WalletRepository.purgeWallet`.
  Only with it, and only while the one software row and the BitBox paired
  beside it are stored and one of them is current (`WalletService.hasOtherWallet`),
  does deleting the current wallet delete only that row and make the other
  one current; the mnemonic key then stays while the software row remains,
  and the PIN stays. The other wallet becomes the current one before the row
  goes. A delete that fails says so and opens the wallet that is current then.
  Switches and such deletes run one after the other in `HomeBloc`, a switch
  to the wallet that is open by then does nothing, and the
  delete names the wallet the user confirmed: when another one is the current
  wallet by then, nothing is deleted.
  Any other set of rows takes the delete above.
- **Pending referral code.** A code the user confirmed but that is not bound
  yet stays when another stored wallet opens, through a switch or a delete that
  keeps the other wallet. Its confirmation does not: it was given for the wallet
  the user left, and a binding cannot be undone, so the app asks again
  (`revokePendingReferralConfirmation`). A bind that is already under way is
  sent only while the wallet it began with is open (`authenticatedPost` with
  `forAddress`); otherwise the code goes back unconfirmed. The same holds for a
  bind that is under way while the last wallet is deleted.

## Features that require signing

The RealUnit registration flow signs an EIP-712 envelope so the backend can
prove the user owns the wallet. Three API-driven sub-flows reach the signer:

- `RealUnitRegistrationState.newRegistration` — full registration form,
  `KycRegistrationPage`
- `RealUnitRegistrationState.addWallet` — one-tap "Add this wallet" page,
  `KycLinkWalletPage`
- `RealUnitRegistrationState.alreadyRegistered` — when `nameUpdateRequired`
  is exactly `true` and `manualReview` is not set,
  `KycUpdateShareRegisterNamePage`

All three are gated in `KycCubit._runCheckKyc` directly after the
`RealUnitRegistrationService.getRegistrationInfo()` round-trip. When the
current wallet is `WalletType.debug` and the API has routed to any of the
above states, the cubit emits `KycSignatureUnsupportedFailure` instead of
`KycSuccess`, and `KycPageManager` renders `KycSignatureUnsupportedPage`.

`AlreadyRegistered` invokes the signer only when `nameUpdateRequired` is
exactly `true` and `manualReview` is not set. Otherwise debug-mode wallets
flow through unchanged. When the name update requires a signature, a
debug-mode wallet ends in `KycSignatureUnsupportedFailure`, as with a new
registration or an added wallet.

## Why this gate is local

Signing capability is a physical property of the wallet implementation —
nothing the server returns can change whether the user's device can produce
an EIP-712 signature. This is the same exception class as the PIN / wallet
lock / BitBox connection gates listed in CONTRIBUTING.md's
*"API as Decision Authority"* rule under "physical security boundary". The
gate is intentionally local; it does not duplicate any API decision.

## Future: feature gating

Any future feature that needs an EIP-712 signature (or any wallet-side
cryptographic operation the debug mode cannot service) should follow the
same pattern:

1. Read `getIt<AppStore>().wallet.walletType` at the routing decision point
   (a cubit, never a widget).
2. Emit a dedicated terminal failure state (parallel to
   `KycSignatureUnsupportedFailure`).
3. Render a tailored page in the feature's page-manager switch.

Do not let the sign call blow up deep inside the flow with a raw
`UnsupportedError` — the UX must be deterministic and explain to the user
which modes are supported.
