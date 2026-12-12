#!/usr/bin/env bash
# Lists the test files of the CI test shards, one path per line.
#
#   scripts/ci-test-shard.sh unit   <index> <total>   files of one shard
#   scripts/ci-test-shard.sh golden <index> <total>
#   scripts/ci-test-shard.sh unit   --all             every file of the set
#   scripts/ci-test-shard.sh golden --all
#
# `unit` is every `*_test.dart` under `test/` except the golden files
# (`test/goldens/**/*_golden_test.dart`, which need the pinned macOS image);
# `golden` is every `*_test.dart` under `test/goldens/`. Files are sorted and
# dealt out round-robin, so each file lands in exactly one shard of its set.
# `index` counts from 1. Runs under bash 3.2 (macOS runners).
#
# The CI shards upload the list they ran; the collector jobs compare the
# union of those lists with `--all`, so a shard that is missing or runs the
# wrong files fails the required check.
set -euo pipefail

kind="${1:?kind: unit or golden}"
index="${2:?index (1-based) or --all}"

cd "$(dirname "$0")/.."

all_files() {
  case "$kind" in
    # find's -path `*` also matches `/`, so this excludes nested golden files.
    unit) find test -name '*_test.dart' -not -path 'test/goldens/*_golden_test.dart' | LC_ALL=C sort ;;
    golden) find test/goldens -name '*_test.dart' | LC_ALL=C sort ;;
    *) echo "unknown kind: $kind" >&2; exit 2 ;;
  esac
}

if [ "$index" = "--all" ]; then
  all_files
  exit 0
fi

total="${3:?total shards}"
all_files | awk -v i="$index" -v n="$total" '(NR - 1) % n == i - 1'
