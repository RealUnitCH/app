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
  admit only `staging`.
- A job that holds credentials restores no Actions cache and runs no code
  that is not pinned: actions, `actions/*` included, by full commit SHA with
  the version as a comment; tools by exact version with a verified checksum
  or lockfile.
- Code from another repository (for example the handbook mail-preview
  generator) runs only at a pinned commit and in a job without deploy
  credentials; only its output is handed to the deploy job.

## Changing a pin

Move a pinned SHA or version in its own reviewed pull request and name the
release it points to in the version comment.
