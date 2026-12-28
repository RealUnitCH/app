# CI security rules

This repository is public. Anyone can open a pull request, and a pull request
from a fork brings its own workflow files. These rules keep that code away
from credentials and from machines we operate.

## Runners

- Every workflow runs on GitHub-hosted runners (`ubuntu-*`, `macos-*`).
- No self-hosted runner may be registered for this repository, and no
  organization runner group may be shared with it. A fork pull request can
  change `runs-on`, so any runner reachable from this repository would run
  code that nobody reviewed.

## Events

- No workflow that runs on `pull_request_target`, `issue_comment` or
  `workflow_run` checks out or executes pull request code. Such events run
  with this repository's token and cache scope.
- Pull request code runs only on `pull_request`, with a read-only token and
  without secrets.

## Secrets

- Store, signing and deploy credentials live only in deployment
  environments, never as repository or organization secrets.
- `store` (release, store metadata, signing renewal): the jobs run only for a
  `v*` tag on a commit reachable from `main` or `develop` (`release.yaml`
  guard) or on `main` (`store-metadata.yaml`, `match-renew.yaml`).
- `tagging` (`auto-tag.yaml`): runs only on `develop`.
- `handbook-source` (read-only checkout key of the mail-preview source) and
  `handbook` (registry and server credentials) for `handbook.yaml`: both
  admit only `main`.
- A job that holds credentials or a write token restores no Actions cache
  and runs actions, `actions/*` included, only by full commit SHA with the
  version as a comment. Its tools and dependencies are pinned as listed under
  [Pinned tools](#pinned-tools); the exceptions are named there.
- Code from another repository (for example the handbook mail-preview
  generator) runs only at a pinned commit and in a job without registry or
  server credentials (its only secret is a read-only checkout key); only its
  output is handed to the deploy job.

## Pinned tools

What the jobs with credentials or a write token install (`release.yaml`,
`store-metadata.yaml`, `match-renew.yaml`, `auto-tag.yaml`, `handbook.yaml`,
`golden-regenerate.yaml`):

| Tool | Pin | Verified by |
| --- | --- | --- |
| Actions | full commit SHA | the SHA |
| Flutter | exact version (`3.41.6`) | version only |
| Dart packages | `pubspec.lock`, `flutter pub get --enforce-lockfile` | lockfile hashes |
| Go | exact version (`1.25.5`) | version only |
| gomobile, gobind | exact `golang.org/x/mobile` version | Go checksum database; the build checks the version |
| Ruby | exact version (`3.4.13`) | version only |
| Bundler | `gem install bundler -v 2.7.2`, the `BUNDLED WITH` of both `Gemfile.lock` | version only |
| Gems | `Gemfile.lock` with `BUNDLE_FROZEN` | versions only; the lockfiles carry no checksums |
| Java | Temurin `21.0.13` | exact patch; Adoptium rebuilds of that patch are accepted |
| Node.js (mail previews) | exact version (`20.20.2`) | version only |
| npm packages (mail previews) | `package-lock.json`, `npm ci --ignore-scripts` | lockfile integrity hashes |
| cloudflared | exact version | SHA-256 |
| macOS runners | `macos-26` (release, store metadata, signing renewal) | image label |
| Golden render image | `ubuntu-24.04` | image label |

These stay floating on purpose:

- The Linux runner images (`ubuntu-latest`, `ubuntu-24.04` for the golden
  jobs, and `ubuntu-24.04-arm` for the handbook jobs) and the base tools the jobs take from them: git, OpenSSH,
  curl, the Android SDK and the docker CLI.
- The tools the jobs take from the macOS runner images (`macos-26`):
  Xcode and CocoaPods. The image label in the table above
  fixes the image line; GitHub maintains and patches these images.
  Everything else listed above is installed by version.
- Android `platform-tools` (`release.yaml`): `sdkmanager` offers only the
  newest version, so it cannot be pinned there.
- `pod install --repo-update` (`release.yaml`): it refreshes the CocoaPods
  spec index, which the install needs to find the pods. The pod versions
  come from `ios/Podfile.lock`; `pod install` does not move them.

## What the workflow guards do not cover

The ref guards in `release.yaml`, `store-metadata.yaml` and `match-renew.yaml`
are part of the commit they run for. Whoever may push a `v*` tag or a branch
can also change those guards in that commit, so the guards are no boundary
against people with tag or branch push rights. They catch a release of the
wrong commit; they do not replace the repository settings.

These settings are required and are kept by the repository admins:

- A tag ruleset for `refs/tags/v*` that restricts creation, update and
  deletion, with a bypass list limited to the auto-tag deploy key and the
  named release maintainers. Release tags are not pushed by hand
  (CONTRIBUTING.md, *Release Versioning*); the maintainers' bypass is for
  repairs only.
- The `store` environment admits only branch `main` and tags `v*`; the
  `tagging` environment only `develop`; `handbook-source` and `handbook` only
  `main`.
- The handbook secrets live in the `handbook-source` and `handbook`
  environments, the store and signing secrets in `store`, the tag key in
  `tagging`; none as a repository or organization secret.
- `main` and `develop` stay protected (pull request with review), since the
  release guard trusts their history.

## Changing a pin

Move a pinned SHA or version in its own reviewed pull request and name the
release it points to in the version comment.
