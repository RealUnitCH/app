#!/usr/bin/env bash
# Makes the pinning probe (tool/pinning_probe) resolve the `http` package at the
# exact version of the app's pubspec.lock, so the on-device pinning test runs
# against the HTTP client the app ships. Run from any directory; it changes the
# probe's pubspec.yaml and resolves its dependencies.
#
# Usage: bash tool/pinning_probe/use-app-http.sh
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
probe="$root/tool/pinning_probe"

version="$(awk '
  /^  http:$/ { in_http = 1; next }
  in_http && /^  [^ ]/ { exit }
  in_http && /^    version:/ { gsub(/"/, "", $2); print $2; exit }
' "$root/pubspec.lock")"

if [ -z "$version" ]; then
  echo "::error file=pubspec.lock::no version of http found" >&2
  exit 1
fi

echo "Probe uses http $version from the app's pubspec.lock"
cd "$probe"
flutter pub add "http:$version"
