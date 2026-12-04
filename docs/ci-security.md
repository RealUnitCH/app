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

## What the workflow guards do not cover

The ref guards in `release.yaml`, `store-metadata.yaml` and `match-renew.yaml`
are part of the commit they run for. Whoever may push a `v*` tag or a branch
can also change those guards in that commit, so the guards are no boundary
against people with tag or branch push rights. They catch a release of the
wrong commit; they do not replace the repository settings.

These settings are required and are kept by the repository admins:

- A tag ruleset for `refs/tags/v*` that restricts creation, update and
  deletion, with a bypass list limited to the auto-tag deploy key and the
  named release maintainers.
- The `store` environment admits only branch `main` and tags `v*`; the
  `tagging` environment only `develop`; `handbook-source` and `handbook` only
  `staging`.
- The handbook secrets live in the `handbook-source` and `handbook`
  environments, the store and signing secrets in `store`, the tag key in
  `tagging`; none as a repository or organization secret.
- `main` and `develop` stay protected (pull request with review), since the
  release guard trusts their history.

## Changing a pin

Move a pinned SHA or version in its own reviewed pull request and name the
release it points to in the version comment.
