# Visual Regression Tests

Pixel-checked baseline tests for every page in the app (exact match, except
`home_page_loaded`, which keeps a scoped 0.5 % tolerance for its price chart). 88 `lib/screens/**/*_page.dart`
files mapped to one Golden PNG per handbook row under `test/goldens/` (`screens/` and `widgets/`) (page renderings
plus state variants: Buy/Sell error banners, KYC loading/failure, Dashboard
with-balance, RestoreWallet valid/invalid, Legal-Disclaimer steps, etc.),
validated on each PR by the `Visual Regression` job (required status check
on `staging`, `develop` and `main`).

## Stack

| Component | Choice |
|---|---|
| Framework | [alchemist](https://pub.dev/packages/alchemist) 0.14.0 (Betterment) |
| Font | Open Sans, eingecheckt unter `assets/fonts/` (SIL OFL 1.1) |
| Render host | GitHub-hosted runner image `macos-15` (pinned), time zone `TZ=Europe/Zurich` |
| Theme | `realUnitTheme` (light) aus `lib/styles/themes.dart` |
| CI job | `golden-tests` in `.github/workflows/pull-request.yaml` |

Baselines werden ausschliesslich auf dem gepinnten Image `macos-15` generiert und validiert. Lokales
`flutter test test/goldens/` schlägt erwartet mit Pixel-Drift fehl
(unterschiedliche Mac-Hardware/macOS-Versionen rendern Sub-Pixel-AA leicht
anders).

## Layout

One test file per `lib/screens/<feature>/<feature>_page.dart` under
`test/goldens/screens/<feature>/<feature>_golden_test.dart`. Some pages
have multiple state variants (e.g. Welcome has iOS + Android theme,
Buy has initial + payment-info-loaded, Settings has default +
confirm-logout-sheet) — those produce more than one PNG each. All
baselines live under `test/goldens/screens/<feature>/goldens/macos/*.png` or `test/goldens/widgets/<widget>/goldens/macos/*.png`.

### In-app browser chrome

`web_view_page.dart` is not skipped. `InAppWebView` still has no headless page render, so the golden pumps `WebViewScaffold` with an empty body. Slots 394 and 395 are that chrome, with and without the external-browser button. The page body is the website and is not part of the baseline. No golden under `test/goldens/` is marked skipped.

## Regenerating baselines

Permanent on-demand workflow `.github/workflows/golden-regenerate.yaml`
runs `flutter test test/goldens --update-goldens` on `macos-15` and commits
the regenerated PNGs back to the dispatched branch as
`github-actions[bot]`. One command:

```bash
gh workflow run golden-regenerate.yaml --ref <feature-branch>
```

When the run finishes green, the new baselines are already on the
branch — pull and continue. No download / rsync / manual commit step.

The workflow `.github/workflows/golden-regenerate.yaml` is `workflow_dispatch`-only, runs on the same
pinned `macos-15` image and `TZ=Europe/Zurich` as `golden-tests`, and uses
concurrency `golden-regenerate-<ref>` so two back-to-back dispatches on the
same branch don't race each other.

**Gotcha — bot push does not trigger PR-CI.** GitHub Actions
deliberately suppresses workflow runs for pushes made by the default
`GITHUB_TOKEN` (the credential the bot uses), to avoid recursion loops.
Consequence: after the bot lands the regenerated baselines, the latest
SHA on the PR has **zero status checks** and `mergeStateStatus` flips
to `CLEAN` because no required checks remain to wait for — even though
`Analyze & Test` / `Visual Regression` / `Coverage Floor Gate` never
ran against the new baselines. To re-arm the CI, push an empty commit
signed by your own user:

```bash
git commit --allow-empty -m "ci: trigger workflows on bot regen"
git push
```

The required checks now run against the bot's baselines for real.
Without this step the merge button is misleading.

On a protected ref (`develop`, `main`) the push fails by design — no
force-push, no bypass. The same artifact-fallback also kicks in if a
parallel human push raced the bot (non-fast-forward); the workflow
does not retry-rebase. In either case the regenerated PNGs are uploaded
as the `golden-baselines` artifact; download and rsync them onto a
feature branch:

```bash
RUN_ID=$(gh run list --workflow=golden-regenerate.yaml --limit 1 --json databaseId --jq '.[0].databaseId')
gh run download "$RUN_ID" -n golden-baselines -D /tmp/baselines
rsync -a /tmp/baselines/ test/goldens/
git add test/goldens/
git commit -m "test(goldens): regenerate baselines on macos-15"
git push
```

### Fork pull requests

`gh workflow run` requires write access to `RealUnitCH/app` and only
accepts a branch in this repository. There is no comment command and no
regeneration path for code that only exists in a fork.

A dispatch runs `golden-regenerate.yaml` from the dispatched branch, with
`contents: write` and every repository and organization secret available
to this repository. A branch that carries fork code would therefore run
that code, including its own copy of the workflow file, with those rights. Never push an unreviewed fork head to
this repository and dispatch on it.

When a fork pull request needs new baselines, the fork author asks a
maintainer. The maintainer takes the change over as their own: they review
the whole diff, including `.github/`, `pubspec.yaml`, `pubspec.lock`,
`tool/` and the build configuration, put it on a branch in this
repository, and dispatch the workflow there as for any other branch.

## Day-to-day workflow

### Adding a new golden test

1. Add a `*_golden_test.dart` under `test/goldens/screens/<feature>/`
   or `test/goldens/widgets/<widget>/`.
   Reuse the mock pattern from the existing golden tests.
2. Open a Draft PR. The `golden-tests` job will be red because the new
   test has no committed baseline.
3. Run `gh workflow run golden-regenerate.yaml --ref <branch>`. The
   workflow regenerates on `macos-15` and pushes the PNGs back to the
   branch as `github-actions[bot]`. Pull and verify `golden-tests`
   goes green. Fork authors without write access ask a maintainer, see
   "Fork pull requests" above.

### Reacting to a CI drift

CI shows the `Run visual regression tests` step red and an artifact
`golden-diffs` is uploaded. Open the artifact and inspect the diff PNG:

* **Intentional change** (you redesigned the UI): regenerate baselines via
  `gh workflow run golden-regenerate.yaml --ref <branch>` (see
  "Regenerating baselines" above) and let the bot commit the new PNGs
  onto the branch.
* **Regression** (UI shouldn't have moved): fix the code; CI returns to
  green when pixels match again.

Never silently re-record baselines to make CI green — review the diff
visually first.

### Flutter SDK bumps

A Flutter bump (`flutter-version` in `.github/workflows/*.yaml`) changes
Skia's text shaper or layout subtly. Goldens become stale. On the bump
branch, dispatch the regenerate workflow:

```bash
gh workflow run golden-regenerate.yaml --ref <bump-branch>
```

The bot pushes `test(goldens): regenerate baselines on macos-15` onto the
branch; rename or amend the commit message locally if a more specific
"regenerate after Flutter X.Y.Z bump" note is useful.

### Runner image changes

`golden-tests` and `golden-regenerate.yaml` both run on the pinned
`macos-15` image. When GitHub updates or retires that image and the
baselines drift:

1. Change `runs-on:` in `pull-request.yaml` for the `golden-tests` job
   and in `golden-regenerate.yaml` together, in one PR. Update the
   "Render host" row in the Stack table above in the same PR.
2. Dispatch the regenerate workflow on that branch to refresh all
   baselines.
3. Review the mass PNG change like any other golden diff, then merge.

`scripts/check-golden-runner-parity.sh` enforces step 1. It is the first
step of the required `Visual Regression` job and of the regenerate
workflow, and runs with its self-test in the `Analyze` job. It fails when
the two jobs differ in `runs-on`, the job-level `env:` block (which must set
`TZ`), `timeout-minutes`, the pinned `subosito/flutter-action` and its
`flutter-version` / `channel` / `cache` inputs, or any step from the Flutter
setup through the golden test step (step names are ignored; `regenerate`
only adds `--update-goldens`). It also fails when `runs-on` is not a pinned image
label, when its OS family is not the only `HostPlatform` in
`test/flutter_test_config.dart` (alchemist skips platform goldens on any
other host, so the job would pass without comparing a baseline), when a
`goldens/<os>/` directory exists for another OS family or none for this one,
or when the "Render host" row names another image or time zone. Run it
locally with `bash scripts/check-golden-runner-parity.sh`; `--self-test`
checks the check against broken copies.

These steps cover a new image of the same OS family (for example
`macos-15` to `macos-26`). A move to another family (for example macOS to
Linux) does not fit them: the check fails until baselines for the new
family exist, and the regenerate workflow runs the check before it renders
anything. Such a move needs its own pull request that also changes the
check and this procedure.

A runner change also changes the job's run time. Set `timeout-minutes`
from the whole job duration measured on the new runner, post steps
included, with headroom, and write the measured range in the comment above
`timeout-minutes`. This applies to every job whose runner changes, not only
the golden jobs.

## Architecture notes

### Why pin Open Sans as an asset?

`lib/styles/text_styles.dart:4` declares `fontFamily: 'Open Sans'` but
the font was never an asset — Flutter fell back to the system font at
runtime. That fallback is not deterministic across macOS hosts. Goldens
require pixel-stable text rendering; the only honest fix is to ship the
font with the app. The 5 TTF variants (Regular, Italic, SemiBold, Bold,
BoldItalic) live under `assets/fonts/` with the SIL OFL 1.1 license file.

### Why GitHub-hosted `macos-15`?

Pull request code, including code from forks, must never run on a
long-lived machine that keeps state or credentials between jobs. Every
GitHub-hosted job starts on a fresh machine. Pinning the image label
(instead of `macos-latest`) and the time zone keeps the render stable for
that toolchain; GitHub still updates the image, see "Runner image changes".
The `home_page_loaded` golden keeps its scoped 0.5 % tolerance for the price chart's sub-pixel jitter
(`test/goldens/screens/home/home_golden_test.dart`).
`RealUnitCH/app` is public, so GitHub Actions minutes, including macOS
minutes, are free.

## Handbook screenshots are sourced from Goldens

The PNGs the handbook serves at `handbook.realunit.app/screenshots/`
are assembled from the Golden baselines at docker-build time. One
Golden → one handbook page, via the explicit mapping in
`scripts/assemble-handbook-screenshots.sh`. The handbook does **not**
have its own screenshot set anymore.

### Why

- **Single source of truth.** A UI regression that flips a Golden also
  breaks the handbook image before either ships. The pixel-checked
  baseline IS the documentation.
- **Determinism.** The pinned image's headless Skia/Open Sans render is stable
  across CI runs for that toolchain; only `home_page_loaded` keeps a scoped
  0.5 % tolerance for sub-pixel jitter. The previous Maestro-driven iOS-Simulator capture
  drifted on Apple Silicon + iOS 26 driver hangs
  (mobile-dev-inc/maestro#3137).
- **Cycle time.** The handbook image rebuilds when Goldens change in
  seconds. No 30-minute Maestro suite to refresh a page.

### Where each handbook page comes from

Authoritative mapping table lives in
`scripts/assemble-handbook-screenshots.sh` — one row per handbook slot
(only slots 01–26 have a companion `.maestro/handbook/*.yaml` smoke flow;
slots 27+ are golden-only). The script copies the
Golden into the output directory with the handbook's expected
`NN-name.png` filename; the Dockerfile multi-stage build then layers
that directory into `/usr/share/nginx/html/screenshots/`.

### When you add a new handbook page

1. Optionally add a `.maestro/handbook/<NN>-<name>.yaml` flow (only as
   navigation smoke, not as screenshot source — see Maestro section
   below for current PR-gate vs nightly status).
2. Add a Golden test under `test/goldens/screens/<screen>/` or `test/goldens/widgets/<widget>/` (whichever tree the UI lives in) that
   renders the same UI state as the handbook flow's terminal screen.
3. Add a row to the `MAPPING` array in
   `scripts/assemble-handbook-screenshots.sh` pointing at the new
   Golden file.
4. Open the PR. The `Handbook Build Check` workflow runs
   `docker build` and a container smoke (`/healthz` + auth gate +
   spot-checks selected mapped screenshots via `docker exec test -f`; the full set is gated by the assemble script, which fails unless the PNG count equals the number of mapping rows). A missing Golden surfaces here
   as a missing-source error from the assembly script before docker
   even spins up.

### When you change an existing handbook page

Touch the Golden test (or the underlying widget/copy), let CI regenerate
the baseline on `macos-15`, and commit the new PNG. The handbook picks up
the change automatically on the next docker build — no separate
handbook-screenshot recapture step needed.

### Reviewing a handbook visual change

Pull the artifact or diff the PNG in `test/goldens/screens/**/` or
`test/goldens/widgets/**/` like any other Golden review. There is no second set of handbook PNGs to
also check.
