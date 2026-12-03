#!/usr/bin/env bash
# Prints the test files of one CI shard, one path per line.
#
#   scripts/ci-test-shard.sh unit   <index> <total>
#   scripts/ci-test-shard.sh golden <index> <total>
#
# `unit` is every `*_test.dart` under `test/` except the golden files
# (`test/goldens/**/*_golden_test.dart`, which need the pinned macOS image);
# `golden` is every `*_test.dart` under `test/goldens/`. Files are sorted and
# dealt out round-robin, so each file lands in exactly one shard of its set
# and the union of all shards is the whole set. `index` counts from 1.
#
# `--check` instead of an index verifies that partition for the given total
# and prints the file count of the set (used by the CI collector job).
set -euo pipefail

kind="${1:?kind: unit or golden}"
index="${2:?index (1-based) or --check}"
total="${3:?total shards}"

cd "$(dirname "$0")/.."

all_files() {
  case "$kind" in
    # find's -path `*` also matches `/`, so this excludes nested golden files.
    unit) find test -name '*_test.dart' -not -path 'test/goldens/*_golden_test.dart' | LC_ALL=C sort ;;
    golden) find test/goldens -name '*_test.dart' | LC_ALL=C sort ;;
    *) echo "unknown kind: $kind" >&2; exit 2 ;;
  esac
}

shard_files() {
  all_files | awk -v i="$1" -v n="$total" '(NR - 1) % n == i - 1'
}

if [ "$index" = "--check" ]; then
  expected="$(all_files)"
  combined="$(for i in $(seq 1 "$total"); do shard_files "$i"; done | LC_ALL=C sort)"
  if [ "$expected" != "$combined" ]; then
    echo "shards of $kind do not cover every test file exactly once" >&2
    exit 1
  fi
  printf '%s\n' "$expected" | grep -c .
  exit 0
fi

shard_files "$index"
