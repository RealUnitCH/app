# RealUnit App — Contributing Guidelines

## Build & Test Commands

```bash
flutter pub get
dart run tool/generate_localization.dart   # generate i18n from ARB files
dart run tool/generate_release_info.dart   # generate release_info.dart (writes the `dev` sentinel locally)
flutter pub run build_runner build          # generate code (drift, etc.)
flutter test                                # run all tests
flutter analyze                             # lint check
```

After changing ARB files, always regenerate: `dart run tool/generate_localization.dart`

## Responsive UI & sticky CTAs — CRITICAL

The app must stay fully usable on every **standard phone** we support (smallest iPhone SE / compact Android → largest Pro Max / large Android) and at every **system text scale** from smaller than default through extreme accessibility (`textScale` 0.85–3.0).

**Layout rule**

- Flows with long content + bottom actions (bottom sheets, onboarding, confirmations) use [`ScrollableActionsLayout`](lib/widgets/scrollable_actions_layout.dart): scrollable body, **CTAs fixed outside** the scroll view.
- Never rely on `Spacer()` + fixed sheet height alone — that is how the BitBox pairing `Bestätigen` button became untappable on iOS.
- `Spacer()` inside the body is illegal (unbounded main axis in the scroll view → RenderFlex crash). Use `centerBody: true` to vertically center content that still fits.
- Host must provide **bounded height** (bottom sheet, `Expanded`, or fixed `SizedBox`); unbounded height throws `FlutterError` in every build mode.

**Test rule (gate for this bug class)**

- Matrix: [`test/helper/responsive_matrix.dart`](test/helper/responsive_matrix.dart) × [`layout_assertions.dart`](test/helper/layout_assertions.dart) (`expectNoLayoutOverflow`, `expectFullyTappable`).
- Catalog: sticky-CTA surfaces listed in [`responsive_surface_catalog.dart`](test/helper/responsive_surface_catalog.dart) have a matrix test path and a production path; the catalog self-test fails if either file is missing or the production file no longer references `ScrollableActionsLayout`. Listing every sticky-CTA surface is a review responsibility.
- Prefer real `tester.tap` / `expectFullyTappable` over `onPressed?.call()`.
- Details and PR checklist: [`docs/testing.md`](docs/testing.md) § *Responsive layout / sticky CTAs*.

New sticky-CTA UI without `ScrollableActionsLayout` + matrix entry is a **blocking** review finding.

## Scanner navigation — CRITICAL

[`QrScannerView`](lib/widgets/scanner/qr_scanner_view.dart) / `MobileScanner` forwards **every camera frame** while a barcode is in view — it is not a one-shot capture.

**Navigation rule**

- Navigating from a scan result in the same turn as `cubit.reset()` is **forbidden**: it drops the cubit's "already decoded" / Valid guard, so the next frame pushes a second copy of the next route. The user ends up on two stacked amount (or quote) screens and cannot leave cleanly.
- Production contract: every `QrScannerView` consumer uses [`pushThenRearm`](lib/widgets/scanner/push_then_rearm.dart) to push the next route. Rearm / `reset` runs after `Route.completed` (the outgoing animation is gone) or immediately if the push throws — **never** in the same listener turn. In this app a scanner that does not push a route is not a valid consumer — add it to the catalog with `pushThenRearm` or do not construct `QrScannerView`.
- Cubit `onCodeDetected` must ignore further detections while the decoded/valid state is held. That guard is **necessary and not sufficient** — without `pushThenRearm`, an early `reset()` makes it a no-op.

**Test rule (gate for this bug class)**

- Catalog: [`test/helper/scanner_navigation_catalog.dart`](test/helper/scanner_navigation_catalog.dart).
- Self-test: [`scanner_navigation_catalog_test.dart`](test/helper/scanner_navigation_catalog_test.dart) — every catalogued production + regression path exists; production files contain `QrScannerView(` **and** `pushThenRearm(`; regression files fire `BarcodeCapture` and assert the destination `findsOne`; **discovery** walks `lib/` and fails if any `QrScannerView(` consumer is missing from the catalog (skipping the widget definition file itself).
- Each surface has a real-cubit widget test that fires **two** `BarcodeCapture`s and expects the destination `findsOne`, then pop, then a third capture is accepted again. Mocking the cubit / `whenListen` of a single Valid/Decoded state cannot catch this bug class.
- Details and PR checklist: [`docs/testing.md`](docs/testing.md) § *Scanner navigation*.

New `QrScannerView` consumer without catalog entry + `pushThenRearm` + double-capture test is a **blocking** review finding.

## Branch Flow

The DFX branch flow is feature branch → `develop` → `staging` → `main`. `develop` deploys DEV only, `staging` deploys STG only, and `main` is production. Deployments run automatically after the merge, without a manual step and without a manual approval between merge and rollout; only the decision about production belongs to a person. Where this repository deviates from that today, *Environments: target state and today* below says so.

Three branches participate in the release lane:

- `develop` — integration branch; deploys DEV. **All feature pull requests target `develop`.** Every push to `develop` runs `RealUnit Build` and [`auto-tag.yaml`](.github/workflows/auto-tag.yaml), whose patch tag ships the build to TestFlight + Play open testing (`beta`), which serve as DEV today (see *Release Versioning* below). An AI agent merges its own pull request into `develop` without a human review once every condition of *Merge authority* below is met on its final head.
- `staging` — release candidate; deploys STG (today it deploys nothing, see below). Receives changes only through the release PR `develop → staging`, which [`auto-staging-pr.yaml`](.github/workflows/auto-staging-pr.yaml) opens on every push to `develop`. An AI agent may merge it once every condition of *Merge authority* below is met; a person may merge it as well.
- `main` — production. Receives changes only through the release PR `staging → main`, which [`auto-release-pr.yaml`](.github/workflows/auto-release-pr.yaml) opens on every push to `staging`. A person merges it.

```
feature/* ──(PR)──> develop ──(release PR)──> staging ──(release PR)──> main
```

Any other pull request whose base is `staging` or `main` fails the `Release base guard` check ([`pr-base.yaml`](.github/workflows/pr-base.yaml)), including while it is a draft. Only a same-repo `develop` may target `staging`, and only a same-repo `staging` may target `main`; a fork branch with one of those names is not a release.

The release PRs `develop → staging` and `staging → main` come only from the release automation ([`auto-staging-pr.yaml`](.github/workflows/auto-staging-pr.yaml) and [`auto-release-pr.yaml`](.github/workflows/auto-release-pr.yaml)). Neither a person nor an agent opens one: not in the GitHub interface, not with the GitHub CLI or API, and not by starting one of these workflows by hand. If no release PR is open although one should be, report it to the owner. `Release base guard` checks the branches of a release PR, not who opened it.

The auto-opened release PRs are idempotent — only one is open per branch pair at any time. They do not start `RealUnit Build`: their head is the tip of `develop` or `staging`, which the `push` run of `RealUnit Build` already covered, so they wait for that run's required checks. An agent may then merge the release PR into `staging` under *Merge authority* below; only a person merges the release PR into `main`. They are not A38 pull requests. A38 applies to pull requests into `develop`. The guard does not comment on a release into `staging` or `main`. Tagged releases (`v*`) trigger after the relevant branch receives the commit; see the Release Versioning workflow table in the README for details.

## Development and release workflow

The DFX team rule set makes its development and release workflow rule binding for this repository. Its core:

- Development, deployment and the activation of a feature are separate steps.
- Every new feature is defined explicitly in the versioned feature configuration below: enabled in Develop, disabled in Staging and Production. A missing value is not allowed. Staging and Production have the same configuration in every switch, without exception (*Staging equals Production* below).
- A feature must be safe to merge and deploy while it is disabled, in the frontend, the backend, the API and background processes. Existing behaviour must not change unintentionally.
- An agent develops and tests locally, creates the feature pull request, merges it into Develop and tests the feature there, promotes to Staging by merging the release PR that the release automation opened (it never opens one) and tests there that the feature is really off and has no side effects, runs regression tests, and then reports to a person that the change is ready for Production. The steps up to Staging run on its own within its existing permissions. After a failed test it does not promote and does not report a release as ready.
- Activating or deactivating an existing feature is a pull request of its own that changes only the feature configuration: no code, no fixes, no refactorings, no unrelated configuration. Configuration changes go through GitHub and need a merge. An agent prepares such a pull request only after an explicit order from a person and never decides an activation or a deactivation itself. Tests that pin the value of a switch and documents that state it are part of the feature configuration for this purpose: they change in the same configuration-only pull request.
- Activating a feature: after a person ordered the activation of that feature explicitly, the agent creates the configuration-only pull request, which changes the Staging and the Production file together, merges it into Develop (a new functional test there is not needed, because the feature was already on and tested there), merges the release PR `develop → staging` that the release automation opened, tests on Staging that the feature now works, runs regression tests, and reports to a person that the activation is ready for Production. After a failed test it does not recommend a release. The feature is on in Production only once a person merged into Production.
- Only a person merges into Production.
- Emergency exception: switching a feature off at runtime without a pull request, through an operational kill switch that can only switch off, and switching it back to the value of the configuration file, is allowed in an emergency. Whoever does it must follow up with a configuration pull request. Switching a feature on beyond the configuration file is never allowed without a pull request.
- Still open: the test procedure for deactivations, and the technical enforcement of the rule through GitHub permissions and CI checks, which is not part of the rule and has not been examined yet.

**Staging equals Production.** Owner decision of 2026-12-14, verbatim: „die Feature Schalter müssen zwischen PRD und STG immer identsich sein, wenn es nicht identisch ist, ist es ein bug! bitte sicherstellen dass das als Regel definiert und korrekt umgesetzt ist“ (the feature switches of PRD and STG must always be identical; a difference is a bug).

- There is no exception: no allowlist, no test exception, no second file, and no override, environment variable or dart-define that switches a feature on outside the versioned files. The *Emergency exception* above stays as written: it only switches a feature off at runtime, and its follow-up configuration pull request changes the Staging and the Production file together.
- Interpretation by the orchestrating agent session, for the owner to confirm or correct:
  - The rule binds the versioned configuration files at every commit of every branch: [`stg_features.dart`](lib/packages/config/features/stg_features.dart) equals [`prd_features.dart`](lib/packages/config/features/prd_features.dart) in every switch, and an activation or a deactivation pull request changes both files together, in the same commit.
  - The only difference left is one in time: for the versioned files between the merge of the release PR into `staging` (which deploys nothing today) and a person's merge into `main`; for the Production app in the stores until a person promotes a build in the store backends (*Environments: target state and today* below; as long as no build passes `FEATURE_ENV`, the files gate nothing in any build); and for a switch-off under the *Emergency exception* until its follow-up configuration pull request (the off-only kill switch it needs is still follow-up work, listed below).
  - A difference between the Staging and the Production file themselves is a bug and is fixed in a pull request of its own. Because Production is live, the fix normally sets the Staging value to the Production value; where that would switch a feature on or off that no person ordered, or where the Production value is the mistaken one, a person decides which value is right.
- Enforcement: the test `Staging equals Production in every feature switch` in [`feature_config_test.dart`](test/packages/config/features/feature_config_test.dart) calls `stgFeature` and `prdFeature` for every value of `AppFeature`, so it covers a new feature without being edited, and fails with every differing feature and both of its values. It has no allowlist and no skip. `RealUnit Build` ([`pull-request.yaml`](.github/workflows/pull-request.yaml)) runs it in two jobs, on every pull request into `develop` and on every push to `develop` and `staging`: in the light job `Analyze` as a step of its own (`flutter test test/packages/config/features/feature_config_test.dart`, also part of the A38 author report in [`.github/a38.json`](.github/a38.json)), and in `Analyze & Test` with the whole suite (`flutter test --coverage --exclude-tags golden`).

**Merge authority.** An agent merges without a person when every condition below is met on the final head; if one is not met, it does not merge and reports what is missing. Where a GitHub branch rule requires a person's approval or another condition that is outside the agent's reach, the agent does not work around it and reports exactly what GitHub requires.

- A pull request into `develop` (its own feature pull request, or an activation or deactivation pull request a person ordered): every required check is green (red, error, cancelled or absent is not green); the first and the second review comment (see *A38*) both name exactly that head and report zero defects (`defects` 0, and the second review also `blocks_merge` false), also where one review is enough for Ready; the author's A38 report is present where *A38* requires one; the guard has set the pull request Ready; there is no merge conflict; and a pull request with a new feature (a change that adds user-visible behaviour or a call of a backend endpoint) has no effect in a build without `FEATURE_ENV` as long as not every build passes it (see *Deviations of today's code from the model* below).
- The release PR `develop → staging`: every required check of the release PR is green (the checks of the `push` run on its head and `Release base guard`), there is no merge conflict, and every change the release PR carries has passed its tests on Develop with the build of the release PR's current head (its tag). For a change without a feature of its own (a fix, a refactoring, documentation, CI) and for a configuration-only activation pull request, which needs no new functional test on Develop, the green required checks of the `push` run on the release PR's head count as its tests on Develop. For a new feature, the agent that merged it records the result of its tests on Develop, with the tag of the build it tested, in a comment on the feature pull request. Until every build passes `FEATURE_ENV`, that test checks on the build of that tag that the feature has no effect (no UI, no backend call) and that the regression tests pass; the functional test on Develop follows once the wiring exists. The tests of a deactivation are still to be defined (see above); until they are, a release PR that carries a deactivation counts as carrying an untested change. After a failed test it does not merge; if the head moved after the tests or a carried change is untested, it does not merge and reports what is missing.
- An agent never merges into `main`, which is production, and never promotes a build to production in the store backends. A person does both.

**Feature configuration.** This repository follows the DFX feature configuration model of the DFX team rule set:

1. One versioned file per environment holds only non-secret boolean switches: [`dev_features.dart`](lib/packages/config/features/dev_features.dart) (Develop), [`stg_features.dart`](lib/packages/config/features/stg_features.dart) (Staging) and [`prd_features.dart`](lib/packages/config/features/prd_features.dart) (Production). Secrets and connection settings stay outside. There is no local or test file: a test names the environment it reads.
2. The key set is the enum `AppFeature` in [`feature_config.dart`](lib/packages/config/features/feature_config.dart). Each file sets every feature in an exhaustive `switch` that names each feature in a case of its own, so a missing feature does not compile. [`feature_config_test.dart`](test/packages/config/features/feature_config_test.dart) fails when a case is anything other than `AppFeature.<name> => true,` or `AppFeature.<name> => false,` (a wildcard or a pattern that catches several features), when an Insider toggle or a feature getter of `SettingsRepository` (`bool get walletFeature…` other than `…Central`, and `networkOptionsEnabled`) is missing from `AppFeature`, and when an unknown environment name is accepted. A new switch follows that naming.
3. A build selects its environment once, at build time, with `--dart-define=FEATURE_ENV=dev`, `stg` or `prd`. A missing or unknown value throws when the configuration is read; there is no default. Only `feature_config.dart` reads the define: the test fails when another file under `lib/` names `FEATURE_ENV` or `featureEnvironmentDefine`.
4. Code reads a switch only through `isFeatureEnabled(AppFeature)`. The test fails when a file under `lib/` other than `feature_config.dart` names an environment file or names `featureEnabledIn`.
5. A switched-off feature is off everywhere: its UI is hidden and nothing calls its backend endpoint. Its tests cover both positions.
6. Runtime values (a value fetched from the DFX API, a capability flag, a local toggle) may only switch a feature further off, never on: a feature is on only when both the file value and the runtime value are on.
7. A new feature is `true` in `dev` and `false` in `stg` and `prd`. `stg` equals `prd`. The test checks both.

`true` means the configuration does not hold the feature back in that environment; `false` means the feature is off there. The switches that existed before the configuration (pay, send, promo code, referral, network options) are `true` in every environment, so the configuration does not restrict them. The test pins these values, and it requires every other feature to be `true` in `dev` and `false` in `stg` and `prd` unless it is in the test's set of activated features: an activation pull request adds the feature to that set, a deactivation pull request removes it. The five pre-existing switches are still decided exactly as before: pay, send, promo code and referral are on for the selected network (mainnet or testnet) when the value the app fetches from the DFX API is on (once on, it stays on) or the local Insider toggle is on, and network options only by the Insider toggle.

**Deviations of today's code from the model.** They are listed here and not changed by the pull request that added this section:

- No build passes `FEATURE_ENV` yet, so no production code calls `isFeatureEnabled`, and a value in the files gates nothing. Until every build does, the configuration cannot keep a new feature off in the build a person promotes to Production, and every `develop` build can become that build. An agent therefore does not merge a pull request with a new feature into `develop` unless the feature has no effect in a build without `FEATURE_ENV`; it reports that the feature needs the wiring first. Until every build passes `FEATURE_ENV`, no code under `lib/` outside `feature_config.dart` uses `isFeatureEnabled` or `buildFeatureEnvironment`: both throw in every build without `FEATURE_ENV`, which today is every build. The test fails when such a file names either of them; the pull request that wires the configuration removes that check. Recommendation: pass `FEATURE_ENV` in every build and gate each feature by its file value and its runtime value.
- The value fetched from the DFX API switches pay, send, promo code and referral on, and once on it stays on. That contradicts point 6, and the value cannot serve as an off-only kill switch. Recommendation: once the configuration is wired, let the server value only switch off, so that it becomes the kill switch of the emergency exception.
- The local Insider toggle, after the hidden unlock in the settings, switches any of the five features on in any build, including the one promoted to Production. That contradicts point 6. Recommendation: let it switch on only in `dev` builds.
- *API as Decision Authority* below makes the DFX API decide what the user may do, through capability flags. Recommendation for the owner: the configuration decides whether a feature is released in an environment, and the API's capability flags decide per user within that, only further off.

**Environments: target state and today.** The target state: `develop` deploys DEV only, with `FEATURE_ENV=dev`; `staging` deploys STG only, with `FEATURE_ENV=stg`, which equals Production's feature configuration (the test checks it); `main` is production (PRD), which only a person merges, with `FEATURE_ENV=prd`. Every deployment runs automatically after the merge, without a manual step and without a manual approval between merge and rollout. Today the branches deploy as follows:

| Environment | Branch | What deploys it today |
| --- | --- | --- |
| Develop | `develop` | Every push creates the next tag ([`auto-tag.yaml`](.github/workflows/auto-tag.yaml)): a patch tag, or `vX.Y.0` when `pubspec.yaml` is ahead. [`release.yaml`](.github/workflows/release.yaml) ships that build to TestFlight and the Play Store test track and pushes the store listings with it: the Play listing, which every track shares, and the App Store listing, staged and not submitted. |
| Staging | `staging` | Nothing. A push to `staging` runs analysis and tests and opens the release PR to `main`; there is no Staging build and no Staging deployment. |
| Production | `main` | Nothing deploys on a merge. There is no app build; the listing sync on a push to `main` ([`store-metadata.yaml`](.github/workflows/store-metadata.yaml)) is disabled in Actions, so the listings reach the stores only with the `develop` tag builds above; the handbook deploy from `main` ([`handbook-deploy.yaml`](.github/workflows/handbook-deploy.yaml)) is paused. The production app is a build from the test tracks that a person promotes by hand in the store backends; `release.yaml` builds every plain `vX.Y.Z` tag, including `vX.Y.0` (from the pubspec jump of `auto-tag.yaml` or a manual tag push), for the test tracks only. |

A build carries no environment of its own: apart from the crash-reporting environment name, which `release.yaml` derives from the tag, the build a person promotes to Production is the one the test tracks received, and what it shows differs only at runtime, by the DFX API values above, the Insider toggles and the network switch (mainnet or testnet).

Today's deviations from the target state:

- DEV: today DEV is TestFlight and the Play Store open testing track (`beta`), a public, link-shareable track, which every `develop` tag reaches automatically. These builds are not DEV only: they reach a public test audience, the Production app is promoted from them, and each of them pushes the Play listing, which every track shares, so every merge into `develop` changes the listing production users see without a person deciding. `develop` therefore deploys more than DEV.
- STG: the `staging` branch deploys nothing, so there is no STG build and no STG test track, and what testing on STG means for a store app is not decided yet.
- PRD: no build is built from `main`, and nothing rolls out automatically after a merge into `main`. The Production app is a test-track build that a person promotes by hand in the store backends; on iOS a person also submits the staged App Store version. That manual store promotion is the person's decision about production, not an automatic deployment.
- Manual starts: a tag pushed by hand and a manual start of [`release.yaml`](.github/workflows/release.yaml) on a `vX.Y.Z` tag ship a build without a merge (a manual start on a branch ships nothing). They are not part of the workflow; MINOR and MAJOR start from a `pubspec.yaml` bump on `develop` (see *Release Versioning* below).

Until an STG build exists, an agent that merged the release PR into `staging` cannot run the tests on Staging: it reports that they could not run and does not report the change as ready for Production.

Follow-up work, outside the pull request that added this section (it changes no workflow step and no branch flow):

- Set up the build and track layout: `develop` into a DEV channel only, and `staging` with `FEATURE_ENV=stg` (equal to Production's feature configuration) into an STG channel of its own (for example a separate TestFlight group and Play test track), after the owner has decided what STG means for a store app; each automatic after the merge.
- Pass `FEATURE_ENV` in every build (`release.yaml`, the Fastfiles) and gate each feature through `isFeatureEnabled`.
- Decide which build is Production, for example only builds of `main`.
- Push the store listings only from production (for example the listing sync on `main`), not with every `develop` build.
- Remove the manual start (`workflow_dispatch`) of `auto-staging-pr.yaml` and `auto-release-pr.yaml` if the owner wants the rule above enforced, and let `Release base guard` accept only release PRs the release automation opened.
- An off-only kill switch for the emergency exception, and the changes to the server value and the Insider toggle listed above.

**External providers: mocks on Develop and Staging.** Owner decision of 2026-12-14, verbatim, in two statements: „[...] Externe Anbieter wie Banken und Mails müssen mittels Mocks abgedeckt werden, so dass man alles vollständig simulieren kann.“ and „[...] Das sollte klar als Regel definiert sein, dass es auf Staging und Develop mit Mocks abgedeckt wird. Alles, was wir mit Tests abdecken können, wird mit Tests abgedeckt. Externe Anbieter wie Banken, die werden mit Mocks abgedeckt.“ (first statement: external providers such as banks and mail must be covered by mocks, so that everything can be simulated completely; second statement: it should be defined clearly as a rule that it is covered with mocks on Staging and Develop; whatever can be covered by tests is covered by tests; external providers such as banks are covered with mocks). The test-suite part of this rule stands in the public app repository [DFXswiss/app](https://github.com/DFXswiss/app/blob/develop/CONTRIBUTING.md) ("What 100 % means").

- On Staging and Develop, external providers are covered by mocks, so that everything can be simulated completely.
- Whatever can be covered by tests is covered by tests.
- Interpretation by the session that wrote this rule, for the owner to confirm or correct:
  - The rule covers the test suites and the deployed environments Develop and Staging alike. For this app, Develop is the build of a `develop` tag on TestFlight and the Play Store test track, and Staging is the STG build of `staging`, which does not exist yet (*Environments: target state and today* above). Both must be non-production builds in the sense of this rule, like every local and test build; today the Develop build is also the build a person promotes to Production (deviations below).
  - The DFX API of the same environment is an internal service, not an external provider (*API Access* below): the app talks to it, not to a mock of it. The providers behind the API (banks, KYC, screening, exchanges, mail, chains) are covered by the API under the same rule.
  - The external providers of this app are the services outside the DFX API that an SDK or a scoped exception of *API Access* below lets the app reach: the KYC SDK (Sumsub), the WalletConnect relay and verify service, the OpenCryptoPay place list, the hardware wallet (BitBox) and its plugin, and every such service added later; whether the OpenFreeMap map style host, which *API Access* allows with the place list and which only serves static assets, counts as one is open (below). The crash-reporting service is first-party infrastructure by *API Access* and stays as written there.
  - In the test suites, too, every external provider is replaced by a mock: a fake or a vendor simulator where this file or [`docs/testing.md`](docs/testing.md) names one (for example the fake `FakeBitboxCredentials`, or the BitBox firmware simulator); a simulator counts as a mock. "The provider is switched off in the test environment" is not a mock; a disabled provider leaves the function untested. The rule is about external providers: it does not ask to mock the app's own services, and *Testing* below stays as written (no mock of the service itself in service-lifecycle tests; `integration_test/` with the real plugin or vendor simulator).
  - On Develop and Staging no feature or flow may be off because an external provider is absent.
  - A non-production build must never reach a real provider with real effect, and never a mainnet; a Production build must never reach a mock or a simulator.
  - Whether a public test network (such as Sepolia) or a provider's sandbox counts as a simulator or as a real provider is not decided here; the owner decides that.
  - A feature switch never differs between [`stg_features.dart`](lib/packages/config/features/stg_features.dart) and [`prd_features.dart`](lib/packages/config/features/prd_features.dart), also not for want of a provider (*Staging equals Production* above): a provider that is absent on Develop or Staging is covered by its mock or simulator, never by a switch that differs; Staging must reach the mock where Production reaches the real provider.

Today's deviations from this rule, whatever the owner decides about test networks and sandboxes:

- One build for Develop and Production, network chosen at runtime: the build of a `develop` tag goes to the test tracks and is the build a person promotes to Production (*Environments: target state and today* above). Which API and chain it reaches is decided at runtime by the network switch, not by the build: testnet uses the DEV API with Sepolia, mainnet uses `api.dfx.swiss` with Ethereum mainnet ([`api_config.dart`](lib/packages/config/api_config.dart)). So a Develop build in mainnet mode reaches the Production API, and through it Ethereum mainnet, with real effect (the app talks to no chain directly, *API Access* below).
- No Staging build: `staging` deploys nothing, so nothing can be simulated or tested on Staging yet.
- WalletConnect: once a user starts a pairing, every build talks to the real relay and verify service; there is no mock or simulator of them for Develop.
- Place list: `api.opencryptopay.io` is fixed, so the Develop build, like every build, reaches the real service when the pay-locations screen opens. Widget tests inject an `http.Client`, but no Develop build uses a mock.

Open, not decided here, because it depends on the owner's decision whether a public test network or a provider's sandbox counts as a simulator (interpretation above): in testnet mode a Develop build reaches the DEV API with Sepolia, and so does the Production app; and when a KYC step opens the Sumsub SDK, it runs with the session of the API the network switch selects, a sandbox or not as that API sets it. Open as well, and not decided anywhere yet: whether a host that only serves static assets counts as an external provider; such a host is the map style host `tiles.openfreemap.org`, which the Develop build, like every build, loads when the pay-locations screen opens (widget tests draw a fixed map snapshot instead). If a decision goes against them, these are deviations of this rule as well.

For the test suites, not deviations of Develop or Staging: the KYC ident cubit is tested against a fake `SumsubIdentPort`, and the SDK adapter `SumsubIdentSdkAdapter` itself carries `@no-integration-test`, so the Sumsub SDK has no mock or simulator in the test suites ([`docs/testing.md`](docs/testing.md), "Surface that needs infra work before it can be unit-tested"); *A38* below says the heavy suite on GitHub runs the BitBox simulator, while the tier table of `docs/testing.md` lists the firmware simulator over TCP (Tier 2) as deferred; whether every external provider is mocked in every test has not been checked.

Follow-up work for this rule, each in a pull request of its own:

- What must hold, with the build and track layout and the owner's decisions of *Follow-up work* above: a Develop or Staging build reaches only the API of its own environment and no mainnet, and a Production build no mock; how the builds achieve that is left to those decisions.
- Mocks or simulators for Develop and Staging of WalletConnect and of the place list, and of the KYC SDK and the map style host as far as the open decisions above ask for it.
- Reconcile the BitBox simulator statements of *A38* and `docs/testing.md`.

## A38

This repository requires A38 according to the canonical A38 standard in
[DFXswiss/agent](https://github.com/DFXswiss/agent/blob/3528240c62d72e8f50f8ec5ddda0c4d213f0f04a/docs/a38.md)
at commit `3528240c62d72e8f50f8ec5ddda0c4d213f0f04a`. Repo job selection:
`.github/a38.json`. Target-branch applicability and fork workflow approval:
`.github/pr-guard.json`. `dfx pr guard` is
[wired in](https://github.com/DFXswiss/agent/blob/3528240c62d72e8f50f8ec5ddda0c4d213f0f04a/docs/a38-guard.md#how-fork-github-actions-are-meant-to-work).

No workflow of this repository uses `pull_request_target`. GitHub restricts
that trigger on public repositories. Pull request events reach the guard
through `.github/workflows/a38-pr-event.yml` (`a38 pr event`, job `event`). That
workflow runs on `pull_request` with `permissions: {}`, checks nothing out, and only
finishes. Its completion starts `.github/workflows/a38-guard.yml` through
`workflow_run` in the context of the base repository. The guard finds the
pull request from the run's head branch and head SHA and never runs pull
request code. A new workflow that needs a secret or a write token for a pull
request follows the same split: an unprivileged `pull_request` part and a
privileged `workflow_run` part that never checks out or runs pull request code.

Two gaps remain, as described in
[DFXswiss/agent](https://github.com/DFXswiss/agent/blob/123929c2a72120ca01288924ab982d92da5211a4/docs/a38-guard.md#statuses-and-events):

- GitHub starts no `pull_request` workflow while a pull request has a merge
  conflict, so `a38 pr event` does not run and sends no signal.
- The signal run of a pull request from a fork waits for the repository's
  approval of external contributors, like every other fork run.

In both cases the guard still reaches the pull request through its scheduled
sweep of all open pull requests (`a38-guard.yml`, cron `17,47 * * * *`: twice
an hour, at minute 17 and 47, and GitHub may start it late) and through every
comment on the pull request.

The guard's `workflow_run`, `issue_comment` and `schedule` triggers in
`.github/workflows/a38-guard.yml` and the trusted `.github/pr-guard.json` take
effect from the default branch, `develop`. Pull requests merge into `develop`
first, so a change to those files applies as soon as it is merged there, before
the release PRs carry it to `staging` and `main`.

This is a **public** repository. GitHub-hosted runners execute
the heavy suite (unit and widget tests, the coverage floor, visual regression,
the handbook image, and the BitBox simulator). A38 does not replace those
GitHub checks. The author report only covers the light local job in
`.github/a38.json` (`flutter analyze` on Flutter 3.41.6, after `flutter pub get`,
localization generation, release-info generation, and `build_runner`, followed by
the single test file `test/packages/config/features/feature_config_test.dart`).
Apart from that file, do not run `flutter test` or the visual-regression suite
locally for A38.

Draft pull requests run the GitHub CI jobs. GitHub holds fork runs from
external contributors as `action_required`, including the `a38 pr event`
signal, so the guard first sees such a pull request through a comment or its
scheduled sweep (see above). Ready does not start CI. After a
fresh A38 enforce pass on the current head, `dfx pr guard` approves those
waiting initial runs, then sets Ready when the review rule below is met, the
required GitHub jobs are green, and the PR is mergeable.
A draft that a person sets stays draft until a person marks the pull request
Ready or a first-run review comment posted after that draft names the current head.

Two reviews are required before Ready. One review is enough only when the
pull request opener is listed in one_review_authors in the trusted
.github/pr-guard.json on the default branch. A missing file, a missing key,
or an empty list keeps two reviews required. An entry that exists only on
the pull request head does not count.

The newest well-formed second review comment that
covers the current head returns a Ready pull request to draft when its
`blocks_merge` is true and it counts at least one defect; a newer well-formed
second review with `blocks_merge` false clears that. The merger does not click
Approve and run workflows.
Do not ask a maintainer to approve workflow runs. Post the light A38 report
on the current head. Every new head needs a new report. Authors with write
access to `RealUnitCH/app` do not need a report.

## CI security

Workflow changes follow [`docs/ci-security.md`](docs/ci-security.md): GitHub-hosted runners only, no pull request code in `pull_request_target` / `issue_comment` / `workflow_run` jobs, secrets only in deployment environments, and every action and tool in a job with credentials pinned to a full commit SHA, exact version or lockfile, with the exceptions named in `docs/ci-security.md`.

## API Access — CRITICAL

- The app is **only allowed to talk to the DFX API**: `api.dfx.swiss` (mainnet) and the DEV API (testnet/Sepolia). No other hosts. DFX host names follow `<env>-<service>.<zone>`, so the DEV API is `dev-api.dfx.swiss`; until that name resolves in DNS, the code still calls the earlier name `dev.api.dfx.swiss`. Do not add the earlier form anywhere else.
- **No third-party APIs**: no direct Ethereum JSON-RPC calls (Infura, Alchemy, public nodes, etc.), no block explorer APIs (Etherscan, …), no price feeds, no analytics endpoints, no third-party SDKs that call out over the network.
- If a feature needs on-chain data (e.g. native ETH balance, transaction status, token balance), add a new endpoint to [`DFXswiss/api`](https://github.com/DFXswiss/api) and let the app call that endpoint. The API is the single gateway.
- All network calls must go through `AppStore.httpClient` with `buildUri(_host, …)` — `_host` resolves to the DFX API host via `ApiConfig`. Do not instantiate `http.Client`/`Dio`/`Web3Client` against other hosts.
- **One scoped exception — crash reporting.** Builds that inject `--dart-define=SENTRY_DSN=...` deliver crash reports to the company-operated crash-reporting service ([`lib/setup/error_handling/crash_reporting.dart`](lib/setup/error_handling/crash_reporting.dart)). This is first-party infrastructure telemetry, not a third-party service: without an injected DSN (all local and test builds) the SDK never starts and produces no network traffic, and the delivered data is limited to error events — no PII, no screenshots, no performance tracing, no session telemetry (the exact pinned option surface lives in `crash_reporting.dart`). Widening what is sent (breadcrumbs with request URLs, user context, attachments) is a review-blocking change, not a config tweak.
- **One scoped exception — OpenCryptoPay place list.** The pay-locations screen may GET exactly `https://api.opencryptopay.io/map/places?blockchain=Ethereum&asset=ZCHF`. RealUnit pays only with ZCHF on Ethereum, so that pair is fixed and the screen shows no chain or asset choice. It must not request the place list without that pair. Production sends that GET through `AppStore.httpClient` as an absolute URI, not through `buildUri`, and it loads the map style `https://tiles.openfreemap.org/styles/liberty`. The same client may GET `https://api.opencryptopay.io/map/places/` plus an identifier that starts with `npub1`, and `https://api.opencryptopay.io/map/photos/` plus 64 lowercase hexadecimal digits and one of `.jpg`, `.png`, or `.webp`, with no userinfo, query, or fragment. Place photos are the response bytes from that client. The screen does not load any other image URL. A failure of that request is an error and does not request an unfiltered list. A returned place with no supports field is shown. A returned place whose supports list does not contain Ethereum and ZCHF is not shown. Overlapping shops are grouped, and the screen lists the shop names. Widget tests may pass an `http.Client` so they do not touch GetIt. Widget tests cannot host the street map, so they draw a fixed OpenFreeMap Liberty snapshot of that country camera and the same markers.
- **One scoped exception — WalletConnect.** Reown WalletKit may talk to the WalletConnect relay (`wss://relay.walletconnect.org`) and verify (`https://verify.walletconnect.org`) **only** after the user starts a pairing, and **only** for sessions whose **Verify-attested** origin is exactly `https://shares.realunit.ch` or `https://app.dfx.swiss`: no subdomain, no other scheme, port, path or user info. `metadata.url` is attacker-controlled and is never the allowlist input. Verify `VALID` is required; `UNKNOWN`, `INVALID`, and `isScam` are rejected and the pairing is disconnected. Any other origin is rejected in-app with a user-visible “not supported for this provider” message. The SDK is not initialized at boot (no relay traffic with zero sessions). A session lives only while the session page is open: leaving the page disconnects it, a request of a session that was not approved since the last reset is rejected and disconnected, and a request that arrives while no session page is open is rejected. Deleting the wallet or resetting the PIN opens WalletKit once more to disconnect stored sessions, and only on a device where it was started before. WalletKit's HTTP traffic goes through `WalletConnectHttpClient`, which sends GET requests to `https://verify.walletconnect.org` and answers every other request locally, so nothing reaches `pulse.walletconnect.org` or `echo.walletconnect.org`. This is not a general-purpose dApp connector: do not add Ethereum JSON-RPC, block-explorer APIs, Pulse/analytics hosts, or other WalletConnect-adjacent endpoints. `personal_sign` is the only signing method: `eth_sendTransaction`, `eth_signTransaction`, `eth_sign` and the typed data methods (`eth_signTypedData*`, for example a Permit) are not among the approved methods, so WalletKit refuses them; the app rejects them as well, without a signing dialog (no broadcast path, no signature over a raw hash or typed data). A session offers Ethereum (1) and Sepolia (11155111) only; a request whose chain is any other chain or cannot be read as a decimal `eip155` chain, and a chain switch to any other chain, is rejected. A signature is made only after the user confirmed it and only while its session is still live, checked again after the wallet unlock. `personal_sign` signs exactly the bytes the dApp sent and shows them as text only when they are valid UTF-8, otherwise as hex. The Verify gate needs `reown_core` 1.5.2 or later: earlier versions accept an attestation that belongs to another message, so a copied attestation of an allowlisted website made a foreign proposal VALID. `reown_sign` stays at 1.3.8 (from 1.3.9 it needs web3dart 3 and pointycastle 4) and `reown_walletkit` at 1.3.8 (from 1.4.0 it starts the WalletConnect Pay client). WalletKit keeps its sessions in the default FlutterSecureStorage store (plugin v10) and opens it on Android with `AndroidOptions(resetOnError: false)`; the plugin moves the entries of the earlier v9 encrypted store into its current cipher on first access. Production `SecureStorage` therefore uses exactly these Android options and the default store name, so the PIN, the mnemonic key and the database key stay readable and a read error never wipes them. Do not give `SecureStorage` its own Android store name, namespace or key prefix: the plugin keeps them for the whole process. The Cloud project id is a public client id; override via `--dart-define=WALLETCONNECT_PROJECT_ID=...` if needed. Implementation: [`lib/packages/walletconnect/`](lib/packages/walletconnect/). Widening the allowlist, skipping Verify, or initializing WalletKit at process start is a review-blocking change.

## API as Decision Authority — CRITICAL

Network access is one half of the gateway rule. **Business decisions are the other half.** The DFX API is the single source of truth for what the user is allowed to do, what state they are in, and what they should be asked to do next. The realunit-app is a **rendering layer** for what the API says.

### The rule

- **The app does not decide if a flow is allowed.** The API decides. If the API accepts a call, the app must not block it pre-emptively.
- **The app does not interpret status strings into business meaning.** It renders what the API returns as `currentStep` / `nextAction` / `state`.
- **The app does not duplicate backend sets/enums as gating logic.** DTO mirroring for type safety is fine; local `_requiredStepNames`, `actionableStatuses`, `_minLevelForActions`, `_minAmountChf` constants are not.
- **Prompts to the user fire only when the API requests them.** "Please verify yourself" appears only when the API signals a pending KYC step — never because the app inferred something from a level number or expired timestamp.
- **The app must not invent a hard update from a local major-version bump.** min, latest and severity come from `GET /v1/realunit/client-policy`.

### The test (Wer entscheidet?)

Before adding an `if` / `switch` / `.filter()` on API data, ask:

1. Does the API already return the answer I'm computing? → use it directly.
2. If I remove this local logic and render the API field 1:1, what breaks? → if "nothing", remove it; if "a missing field", extend the API.
3. When local and API disagree, who wins? → the API. Always.

### What is OK in the app

- UI input validation (format, required field, length) — UI concern
- Display formatting (date, currency, locale) — UI concern
- Local security gates (PIN, wallet lock, BitBox connection) — physical security boundary, cannot be API-driven
- Cryptographic operations (EIP-712 signing, key derivation) — must be local

### What is NOT OK in the app

- Deciding which KYC steps are required (`_requiredStepNames`, `_minLevelForActions`) — **the API decides via `requiredKycSteps()` on its side**
- Deciding which step status is "actionable" or "pending" (`actionableStatuses`, `pendingStatuses`) — **the API returns `currentStep` directly**
- Min/max transaction amounts, fees, supported currencies hardcoded — **must come from `/quote` / `/fiat` / `/asset` endpoints**
- Routing flows based on local conditions (`if isBitbox → sellBitbox`) — **API signals the required workflow**
- Feature visibility based on derived local state (Support link only if `emailSet`, Edit only if `!inReview`) — **API returns capability flags**
- Pre-flight validation duplicating API rules — **call the API, render its error**

### When the API doesn't yet expose what we need

Extend the API, then change the app. **Do not add app-side workarounds.** Open an issue / PR in [`DFXswiss/api`](https://github.com/DFXswiss/api) describing the missing field (e.g. `KycStepDto.isRequired`, `BuyQuoteDto.minAmount`, `SettingsCapabilityDto.canBackup`) and wait for it. Temporary local logic is technical debt that **stays** — every shortcut accumulates as another place the app diverges from the API.

### Audit

Current violations of this rule are tracked internally. New PRs must not add to that list; ideally they reduce it.

### Consuming API capabilities — eight rules

When the API exposes a capability (boolean flag or struct on `UserCapabilitiesDto` / similar), the app's consumer code follows the rules below. The mirror — the rules for how the API exposes capabilities — lives in [`DFXswiss/api:CONTRIBUTING.md`](https://github.com/DFXswiss/api/blob/develop/CONTRIBUTING.md) under "API Capability Design". Both sets were synthesised from the `#3733 → #3761 → #3767(closed) → #3772(merged 2026-05-26)` review sequence with @davidleomay.

1. **Read the capability shape, don't reconstruct it.** If the API ships `canEditName: bool`, the page binds `onPressed` to `canEditName`. If it ships `createSupportTicket: { available, missingPrerequisite? }`, the tap handler routes on the discriminator. Never `if (user.mail == null)` or `if (user.kyc.level >= 30)` as a stand-in.

2. **Tile/button visibility for discoverable actions is unconditional.** Tiles that gate prerequisites (Support, KYC, etc.) stay visible regardless of capability state — the user discovers the action even pre-signin. The capability struct's `available` field controls only the **tap outcome** (push the target page vs. push the prerequisite capture page), not the **visibility**.

3. **Map prerequisite types to UI components, not to business rules.** When the capability says `missingPrerequisite: 'Email'`, the app pushes the email capture page. It does NOT contain a comment like "this means mail is required because support needs it" — the rule is on the backend. The app's switch is a UI dispatch, not domain logic.

4. **Legacy backend tolerance — capability optional, sane fallback.** All new capability fields are nullable in the Dart DTO (`createSupportTicket?: CreateSupportTicketCapabilityDto`). On pre-rollout backends the field is null; the consumer falls back to the unprotected direct-push. The behaviour is identical to today's behaviour (pre-capability), so the user is no worse off — the capability just adds the smarter path when the backend supports it.

5. **No reactive 400-handling for what a capability could pre-tell.** If the backend exposes a pre-tap capability, the app must consume it. Attempting the action and reacting to a typed `BadRequestException` post-submit is a regression — the user loses form data, the error-body parsing is brittle, the navigation choreography is fragile. Reactive errors are only for things the capability can't predict (network failures, transient backend issues, race conditions).

6. **Pair-PR discipline.** App-side capability adoption happens in the same PR that deletes the local logic the capability replaces. PR title: `refactor(<scope>): consume <Capability>`. PR body references the violation it resolves and the API-side commit. The PR is opened **after** the API PR has merged on `develop` — running ahead of the API merge means the consumer sees null forever in DEV and the change effectively dead-codes itself.

7. **Tests pin the contract, not the implementation.** Cubit tests assert that `init()` with `capability == null` emits the legacy-fallback success state; with `available: true` emits the available state; with `available: false, missingPrerequisite: Email` emits the prerequisite-required state. Widget tests assert that taps in each state push the correct route. Don't test "if mail == null, the tile state is unavailable" — that ties the test to the backend rule, exactly what we're trying to decouple.

8. **Push back on capability shape that's over-engineered.** Capabilities should be the minimum dynamic info to fulfil a UX requirement. Endpoint paths, HTTP methods, and i18n strings belong in Swagger / the client respectively. If a proposed API field looks like it duplicates static information, comment on the API PR asking for the minimum surface. Reference template: <https://github.com/DFXswiss/api/pull/3772#issuecomment-4549147861>.

#### Concrete pattern — Support ticket flow

The first capability that follows this design lives end-to-end across these PRs:

- API: [DFXswiss/api#3772](https://github.com/DFXswiss/api/pull/3772) — adds `createSupportTicket: { available, missingPrerequisite? }`.
- App: companion PR on this repo consuming the field — `SettingsContactPage` keeps the tile unconditional, `SettingsContactCubit` hydrates the capability from `/v2/user`, the tap handler in the view routes on `capability.available` / `capability.missingPrerequisite`.

Future capabilities follow the same shape: bool for hide-able, `{ available, missingPrerequisite? }` for discoverable. The closed `MissingPrerequisite` enum grows additively as new prerequisite gates appear server-side.

## Project Architecture

```
lib/
  di.dart                          # GetIt service locator setup
  router.dart                      # GoRouter route definitions
  models/                          # Domain models (extend Equatable)
  packages/
    repository/                    # Data access layer
    service/dfx/
      models/{resource}/dto/       # DTOs with fromJson()
      {resource}_service.dart      # Business logic services
  screens/{screen}/
    bloc/ or cubits/               # State management per screen
    widgets/                       # Screen-specific widgets
  styles/                          # Colors, TextStyles, Themes
  widgets/                         # Shared reusable widgets
```

## Styling — CRITICAL

- **Colors**: Always use `RealUnitColors.*` or `RealUnitColors.basic.white` / `.black`. Avoid using colors from `material.dart` (`Colors.white`, `Colors.black`, `Colors.transparent`, etc.) if possible. NEVER use raw `Color(0x...)` values.
- **Transparent colors**: `RealUnitColors.basic.white.withValues(alpha: 0)` — NEVER `Color(0x00FFFFFF)`.
- **TextStyles**: Always use `Theme.of(context).textTheme.*` (headlineLarge/Medium/Small, bodyLarge/Medium/Small). NEVER hardcode `TextStyle(fontSize: 26, fontWeight: ...)`.
  - Mapping: `headlineLarge` = h1 (30/600), `headlineMedium` = h2 (26/bold), `headlineSmall` = h4 (20/bold), `bodyLarge` = base (16), `bodyMedium` = sm (14), `bodySmall` = xs (12)
  - Any changes to TextStyles should happen via `.copyWith(...)` (e.g., color, fontWeight).
- **Loading indicators**: `CupertinoActivityIndicator` — NEVER `CircularProgressIndicator`.
- **Linter**: Use `analysis_options.yaml` as the linter rule reference.

## Localization (i18n)

- Source files: `assets/languages/strings_de.arb` and `strings_en.arb`
- Generated file: `lib/generated/i18n.dart` (in .gitignore)
- Keys MUST be alphabetically sorted in both ARB files.
- Always update BOTH de and en ARB files.
- Punctuation belongs in the template (`'${s.label}: $value'`), NOT in the ARB value.
- Before adding a new key: search existing keys first — reuse where possible.
- Avoid using `S.current` (no context) in cubits/blocs. Prefer emitting typed states and resolving localization in the UI via `S.of(context)`. When localization is needed in functions, pass `BuildContext` rather than `S`.

### German forms of address

German product copy that names a person uses two forms. The rule applies to every German noun that names a person, not to one role. The examples show the pattern. They are not a list of the nouns it covers.

- A group: the feminine plural and the masculine plural, written out (`Aktionärinnen und Aktionäre`, `Anlegerinnen und Anleger`).
- One person whose gender is not known: the feminine singular or the masculine singular, in the grammatical case of the sentence (`eine Aktionärin oder ein Aktionär`, `einer Anlegerin oder einem Anleger`).
- One identified person: the form that matches that person.

Do not mark gender inside a word with an interior capital (`AktionärIn`, `AnlegerInnen`), a gender star, a colon, or an underscore (`Aktionär:innen`, `Aktionär*innen`, `Aktionär_innen`). Do not use the masculine alone as a stand-in for unknown people.

Leave these unchanged:

- Proper names, including company names such as Aktionariat.
- Compounds that name a thing rather than a person (`Aktionärsrechte`, `Aktionärsdaten`, `Aktionärsdokumente`, `Aktienbuch`).
- Wording that reproduces a legal source, such as a registration agreement, a prospectus, or a statute. Change that only when the source changes.

If a label is too short for the full form, rewrite the sentence so the full form fits and the grammar agrees. Do not shorten it.

In the Aktionariat flow, German copy addresses the user formally with `Sie` / `Ihr` (`Bitte lesen und bestätigen Sie die folgenden Dokumente der Aktionariat AG`), never with `du` / `dein`. In the app, this flow is the legal disclaimer step with the Aktionariat AG documents and the Aktionariat page under the legal documents in the settings. The rule also covers any copy added to this flow later. In the same flow, English copy addresses the user as `you` / `your`.

English uses the ordinary English word (`shareholder`, `shareholders`). Do not build a German-style pair in English.

This applies to `assets/languages/strings_de.arb`, `docs/handbook/de/`, and any other German product wording the app shows. A pull request that adds or changes such wording and breaks this rule is a blocking review finding. Wording the pull request does not touch stays as it is.

## Release Versioning

- Single source of truth for a published build: the git tag. Tags are plain SemVer `vX.Y.Z` — no pre-release suffix. The previous `vX.Y.Z-beta.N` schema has been retired and tags carrying any suffix are rejected by the generator.
- PATCH (`v1.0.X`, X >= 1) is bumped automatically by `.github/workflows/auto-tag.yaml` on every push to `develop`; the tag starts the internal release to the test tracks. MINOR / MAJOR start from a bump of `pubspec.yaml` on `develop` (see below), for which `auto-tag.yaml` creates the `vX.Y.0` tag — it marks an App-Store-update candidate. Do not push release tags by hand.
- Both release workflows ship to Test tracks only (TestFlight + Play open testing (`beta`)). Production promotion is done manually in the store backends, never by a tag push.
- `tool/generate_release_info.dart` derives the in-app `releaseTag`, the platform-identical `versionCode` and the `marketingVersion` from the tag. Schema: `MAJOR * 10_000_000 + MINOR * 100_000 + PATCH * 1_000 + 999`. The fixed `+999` suffix keeps new build codes strictly above the legacy beta train (highest published was `v1.0.0-beta.14` → `10_000_014`).
- Local builds carry `releaseTag = 'dev'` (versionCode `0`) so the settings footer reads `Version dev` instead of a stale pinned build number.
- `pubspec.yaml`'s `version:` field has two roles:
  - `+0` is a sentinel for local builds — CI always overrides `--build-name` / `--build-number` from the tag. Don't bump the `+N` part manually.
  - The `X.Y.Z` part is consumed by `auto-tag.yaml` as a **floor** for MAJOR / MINOR bumps. Patch increments come from the latest tag; pubspec is only consulted to trigger jumps. To start a new MINOR / MAJOR train (e.g. `1.1.0`), bump the `X.Y.Z` part in `pubspec.yaml` on `develop` and the next auto-tag will pick it up. Patch-level work needs no edit — just push to develop.
- Schema limits: `MAJOR`, `MINOR`, `PATCH` in `0..99`. The generator hard-fails outside these bounds. Before approaching `PATCH = 99` on a given train, bump `pubspec.yaml`'s MINOR (e.g. `1.0.99` → `1.1.0`) so auto-tag starts a new train. There is intentionally no safety net — surprising a CI cap is preferable to silently overflowing the version code.

See the README's "Release versioning" section for the full table and the typical patch flow.

## State Management

- **Bloc**: For complex event-driven flows. Events are `sealed class` extending `Equatable`. States use `final class` — use `copyWith` or distinct state classes (Initial, Loading, Success, Failure) depending on the use case.
- **Cubit**: For simpler state. States extend `Equatable` — use `copyWith` or distinct state classes depending on the use case.
- State files are separate from bloc/cubit files.

## Wallet Modes

The app supports three wallet modes (`software`, `bitbox`, `debug`) with different signing capabilities. Any feature that needs an EIP-712 signature must gate on `getIt<AppStore>().wallet.walletType` and surface a dedicated failure state for modes that cannot sign (today: `debug`). See [`docs/wallet-modes.md`](docs/wallet-modes.md) for the full table and the `KycSignatureUnsupportedFailure` precedent.

## DTOs & Models

- DTOs live in `lib/packages/service/dfx/models/{resource}/dto/`
- Naming: `{Resource}Dto` with `factory fromJson(Map<String, dynamic> json)`
- Type casting: `json['field'] as Type` — no dynamic access.
- NEVER parse JSON inline in services — always create a DTO class.
- Domain models are separate from DTOs and extend `Equatable`.

## Navigation

- Uses GoRouter. Routes defined in `lib/setup/routing/router_config.dart`.
- Route names are defined in typed classes: `AppRoutes`, `SettingsRoutes`, `PinRoutes`, `OnboardingRoutes`, `LegalRoutes`.
- Always use `pushNamed`/`goNamed` with route constants — NEVER hardcode route strings.
- Pages should read their own dependencies from Bloc/DI — avoid passing data via route `extra` when the page can obtain it from context.

## Dependency Injection

- GetIt service locator in `lib/di.dart`.
- Access via `getIt<ServiceType>()` — use inline, don't store in local variables unless used multiple times.

## Testing

- Uses `flutter_test`, `bloc_test`, and `mocktail` (NOT mockito).
- Test structure mirrors `lib/` structure.
- Test helper at `test/helper/` (provides `pumpApp`).
- For BitBox-related code, the layered test strategy (Tier 0–4) is documented in [`docs/testing.md`](docs/testing.md), with concrete patterns for cubit tests, widget tests, service + HTTP tests, and `FakeBitboxCredentials`-backed integration tests.
- [`docs/testing.md`](docs/testing.md) also lists the surface that needs an infra PR first (`getIt`-coupled pages, and widgets coupled to the asset bundle or a plugin such as the image picker); the Drift repositories, the `path_provider`-coupled cubits and the Sumsub SDK boundary have injection points now and are described there as well. Don't try to mock around the listed surface without changing the injection point.
- Service-lifecycle tests are mandatory for any service with a `Timer`, observer/subscription loop, or platform/MethodChannel dependency: instantiate the real class (no mock of the service itself), swap `BitboxUsbPlatform.instance` in `setUp` and restore in `tearDown`. Tests with periodic-timer or observer behaviour MUST drive time via `package:fake_async` (`fakeAsync` zone + `async.elapse(...)`). Wall-clock `Future.delayed` is not acceptable for time-bound assertions.
  - Why: mocking the service-under-test hides timer leaks, unsubscribed listeners, and double-init bugs; wall-clock delays make tests slow and flaky.
  - See: `test/packages/hardware_wallet/bitbox_service_test.dart`.
- Exception surface tests are mandatory: every typed exception in `lib/` (any class that `implements Exception` or `extends Exception`) MUST override `toString()` so the rendered string does not contain `Instance of` and is non-empty, AND MUST be enumerated in the shared surface test the moment it is introduced. When a new typed exception is added to `lib/`, it MUST be added to the enumeration in `exception_surface_test.dart` in the same PR. The test exists to catch precisely this kind of drift.
  - Why: exceptions surface in logs, Sentry, and user-facing error states — the Dart default `Instance of '...'` is useless for debugging and unfriendly for users.
  - See: `test/packages/service/dfx/exceptions/exception_surface_test.dart`.
- Platform-specific code paths (USB transports, BLE lifecycle, secure storage, biometric prompts, deep links) MUST either ship an `integration_test/` counterpart exercising the real plugin or vendor simulator, OR carry an inline `// @no-integration-test: <reason>` annotation as either a file-level dartdoc comment OR immediately above the function/method declaration.[^integration-test]
  - Why: unit tests with mocked platform channels cannot catch real-device regressions (permission prompts, OS-level lifecycle, transport quirks); the annotation makes the absence of an integration test a deliberate, reviewable decision.
  - See: grep the annotation with
    ```bash
    rg "^//\s*@no-integration-test:" lib/
    ```
- Every screen, every popup, and every error message needs its own baseline image, and that image is the handbook screenshot. The same rule covers every dialog, every bottom sheet, every banner, every snackbar, every empty state, and every loading state. Each distinct wording is its own picture. A different message, a different button, or a different error is a different surface. There is no exception for a rare path, a small copy change, a state that looks similar, or a screenshot that already exists nearby. Reusing one image for two surfaces is not coverage. An unmapped golden is not coverage.
  Adding or changing such a surface is incomplete unless the same change includes all three of the following:
  1. A golden test under `test/goldens/` whose PNG shows that exact surface. Do not generate the PNG on a laptop; `golden-regenerate.yaml` commits it. Fork authors without write access ask a maintainer, who takes the change over before regenerating it; see [`docs/visual-regression-tests.md`](docs/visual-regression-tests.md), "Fork pull requests".
  2. A row in `scripts/assemble-handbook-screenshots.sh`.
  3. A block in `docs/handbook/de/index.html` that shows that PNG and quotes the visible title or the visible error text.
  The in-app web view's page body is the external site. The app chrome around it still needs its own baseline, and the handbook text says the page body is not part of that picture. These baselines are the screenshots served at `handbook.realunit.app`, one per mapping row. The Handbook Build Check fails if a mapped PNG is missing. A pull request that leaves any of the three out is not ready for review.
  - Why: a screen, a popup, or an error message that the handbook does not show is invisible until a person happens to open it. One baseline per surface is what makes the gap fail in review instead of in production.
  - See: [`docs/visual-regression-tests.md`](docs/visual-regression-tests.md) section "Handbook screenshots are sourced from Goldens".

[^integration-test]: Activates once an `integration_test/` directory exists in the repo; until then, treat option 1 as N/A and the `// @no-integration-test:` annotation as the documenting form.

## Widget Guidelines

- Prefer `StatelessWidget` unless lifecycle management is truly needed.
- Extract widgets into own files if they can be graphically as well as semantically separated.
- Don't create wrapper widgets that only delegate to a child.
- Prefer `Align` instead of `Positioned`.

## Dependencies

- `pubspec.yaml` dependencies must be alphabetically sorted.
- Imports within files: alphabetically sorted. Order: `dart:` → `package:flutter` → `package:other` → `package:realunit_wallet/`.

## Common Mistakes to Avoid

- Don't leave unused imports after refactoring.
- Don't use default parameter values that contradict business rules (e.g., `amount = '300'` when minimum is 1000).
- Don't add explanatory comments for workarounds — fix the root cause instead.
- Don't add i18n keys without using them — remove unused keys when deleting features.
- Avoid using `SizedBox` for spacing in Column/Row — use the `spacing` property instead:

  ```dart
  // Bad
  Column(children: [Widget1(), SizedBox(height: 16), Widget2()])

  // Good
  Column(spacing: 16, children: [Widget1(), Widget2()])
  ```

- Don't use positional parameters for optional values in state classes — use named parameters:

  ```dart
  // Bad
  const MyState(this.optionalData, {this.otherField});

  // Good
  const MyState({this.optionalData, this.otherField});
  ```

- Follow existing patterns. For multi-step flows (e.g., KYC), each step should have its own Page + Cubit. Don't combine multiple steps into one, pass data through state, or use inline widgets with callbacks when a separate page is the established pattern.
- Follow the separation of concerns principle.
