#!/usr/bin/env bash
# The test inventory of the CI test shards.
#
#   scripts/ci-test-shard.sh unit   <index> <total>   files of one shard
#   scripts/ci-test-shard.sh golden <index> <total>
#   scripts/ci-test-shard.sh unit   --all             every file of the set
#   scripts/ci-test-shard.sh golden --all
#   scripts/ci-test-shard.sh verify <kind> <total> <list>...
#   scripts/ci-test-shard.sh self-test
#
# Every `*_test.dart` under `test/` belongs to exactly one set:
# `golden` is every `*_golden_test.dart` under `test/goldens/` (the pixel
# goldens, which need the pinned macOS image); `unit` is every other
# `*_test.dart` under `test/`, including the plain tests that live next to the
# goldens. Files are sorted and dealt out round-robin, so each file lands in
# exactly one shard of its set. `index` counts from 1.
#
# The CI shards upload the list of files they ran. `verify` takes those lists
# and fails unless there is exactly one list per shard and their union is the
# whole set, each file exactly once. The collector jobs run it, so a shard that
# is missing or runs the wrong files fails the required check.
#
# `self-test` exercises every refusal of this script. On the repository it
# checks that the `unit` and `golden` filters do not overlap and together
# match the plain `find test -name '*_test.dart'`, which catches an edit of one
# filter that loses or duplicates files; it is a consistency check of the
# three filters, not an independent proof. It also refuses a golden test in a
# file of the `unit` set, where the tag filter would skip it. It then deals
# the repository out for every shard count from 1 to 8 and verifies the
# result, and runs every refusal (bad counts, unknown kind or command, lost, repeated or extra files,
# missing or empty lists, an empty set, an overlapping or incomplete
# partition) and requires each to fail with its own message.
#
# Runs under bash 3.2 (macOS runners): no `mapfile`, no associative arrays.
# `CI_TEST_SHARD_ROOT` overrides the repository root (used by `self-test`).
set -euo pipefail

root="${CI_TEST_SHARD_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

die() {
  echo "::error::$*" >&2
  exit 1
}

all_files() {
  (
    cd "$root"
    case "$1" in
      unit) find test -name '*_test.dart' -not \( -path 'test/goldens/*' -name '*_golden_test.dart' \) ;;
      golden) find test/goldens -name '*_golden_test.dart' ;;
      every) find test -name '*_test.dart' ;;
      *) echo "unknown kind: $1" >&2; exit 2 ;;
    esac
  ) | LC_ALL=C sort
}

is_count() {
  case "$1" in
    '' | *[!0-9]* | 0*) return 1 ;;
    *) return 0 ;;
  esac
}

shard_files() {
  local kind="$1" index="$2" total="$3"
  is_count "$total" || die "total must be a positive number, got '$total'"
  is_count "$index" || die "index must be a positive number, got '$index'"
  [ "$index" -le "$total" ] || die "index $index is above total $total"
  all_files "$kind" | awk -v i="$index" -v n="$total" '(NR - 1) % n == i - 1'
}

# verify <kind> <total> <list>...: one list per shard, together every file of
# the set exactly once.
verify() {
  local kind="$1" total="$2"
  shift 2
  is_count "$total" || die "total must be a positive number, got '$total'"
  [ "$#" -eq "$total" ] || die "expected $total $kind shard lists, found $#"
  local tmp
  tmp="$(mktemp -d)"
  all_files "$kind" > "$tmp/all"
  [ -s "$tmp/all" ] || { rm -rf "$tmp"; die "no $kind test files found"; }
  local list
  for list in "$@"; do
    [ -s "$list" ] || { rm -rf "$tmp"; die "empty or missing shard list: $list"; }
  done
  cat "$@" | LC_ALL=C sort > "$tmp/ran"
  if [ -n "$(uniq -d "$tmp/ran")" ]; then
    echo "::error::$kind test files ran in more than one shard:" >&2
    uniq -d "$tmp/ran" >&2
    rm -rf "$tmp"
    exit 1
  fi
  if ! diff -u "$tmp/all" "$tmp/ran" >&2; then
    rm -rf "$tmp"
    die "the shards did not run exactly the $kind test files of the repository"
  fi
  echo "$(wc -l < "$tmp/ran" | tr -d ' ') $kind test files in $total shards, each exactly once"
  rm -rf "$tmp"
}

# check_partition <unit> <golden> <every>: three sorted lists; the first two
# do not overlap and together are exactly the third.
check_partition() {
  if [ -n "$(LC_ALL=C comm -12 "$1" "$2")" ]; then
    echo "::error::test files in both the unit and the golden set:" >&2
    LC_ALL=C comm -12 "$1" "$2" >&2
    exit 1
  fi
  if ! cat "$1" "$2" | LC_ALL=C sort | diff -u "$3" - >&2; then
    die "the unit and the golden set do not hold every test file"
  fi
  echo "$(wc -l < "$3" | tr -d ' ') test files: $(wc -l < "$1" | tr -d ' ') unit, $(wc -l < "$2" | tr -d ' ') golden"
}

# partition: the filters of the repository split every *_test.dart.
partition() {
  local tmp
  tmp="$(mktemp -d)"
  all_files unit > "$tmp/unit"
  all_files golden > "$tmp/golden"
  all_files every > "$tmp/every"
  (check_partition "$tmp/unit" "$tmp/golden" "$tmp/every") || { rm -rf "$tmp"; exit 1; }
  rm -rf "$tmp"
}

# check_golden_names: no file of the unit set holds a golden test. The unit
# shards exclude the `golden` tag, so such a test would run in no shard. It
# finds direct calls only, not a golden test behind a helper function.
check_golden_names() {
  local file found=""
  while IFS= read -r file; do
    if grep -Eq '(goldenTest|matchesGoldenFile)[[:space:]]*\(' "$root/$file"; then
      found="$found $file"
    fi
  done < <(all_files unit)
  [ -z "$found" ] || die "golden tests outside test/goldens/**/*_golden_test.dart run in no shard:$found"
}

# expect_fail <what> <message> <command>...: the command (or function, run in
# a subshell) must fail and print <message>.
expect_fail() {
  local what="$1" message="$2" out
  shift 2
  if out="$( ("$@") 2>&1)"; then
    die "self-test: accepted $what"
  fi
  case "$out" in
    *"$message"*) echo "ok: refuses $what" ;;
    *) die "self-test: $what failed without '$message': $out" ;;
  esac
}

self_test() {
  # 1. The real repository: disjoint sets that hold every test file, and
  #    every shard count from 1 to 8 deals each file out exactly once.
  partition
  check_golden_names
  echo "ok: no golden test outside the golden set"
  local kind total i tmp
  tmp="$(mktemp -d)"
  for kind in unit golden; do
    for total in 1 2 3 4 5 6 7 8; do
      set --
      i=1
      while [ "$i" -le "$total" ]; do
        shard_files "$kind" "$i" "$total" > "$tmp/$kind-$total-$i"
        set -- "$@" "$tmp/$kind-$total-$i"
        i=$((i + 1))
      done
      verify "$kind" "$total" "$@" > /dev/null
    done
    echo "ok: $kind shards 1-8 each run every file exactly once"
  done

  # 2. A small tree with the cases the set rules must keep apart.
  local fake="$tmp/fake"
  mkdir -p "$fake/test/a" "$fake/test/goldens/screens/x" "$fake/test/goldens/y"
  touch "$fake/test/a/one_test.dart" "$fake/test/a/two_test.dart" \
    "$fake/test/a/helper.dart" \
    "$fake/test/goldens/screens/x/page_golden_test.dart" \
    "$fake/test/goldens/y/plain_test.dart" \
    "$fake/test/goldens/screens/x/fixtures.dart"
  [ "$(CI_TEST_SHARD_ROOT="$fake" bash "$self" golden --all)" = "test/goldens/screens/x/page_golden_test.dart" ] \
    || die "self-test: golden set of the sample tree is wrong"
  [ "$(CI_TEST_SHARD_ROOT="$fake" bash "$self" unit --all | tr '\n' ' ')" = "test/a/one_test.dart test/a/two_test.dart test/goldens/y/plain_test.dart " ] \
    || die "self-test: unit set of the sample tree is wrong"
  echo "ok: sample tree sets"

  # 3. Negative cases: verify must refuse every list set that is not exact.
  CI_TEST_SHARD_ROOT="$fake" bash "$self" unit 1 2 > "$tmp/s1"
  CI_TEST_SHARD_ROOT="$fake" bash "$self" unit 2 2 > "$tmp/s2"
  CI_TEST_SHARD_ROOT="$fake" bash "$self" verify unit 2 "$tmp/s1" "$tmp/s2" > /dev/null \
    || die "self-test: verify refused the exact lists"
  echo "ok: verify accepts the exact lists"
  sed 1d "$tmp/s1" > "$tmp/lost"
  cat "$tmp/s1" "$tmp/s2" > "$tmp/twice"
  { cat "$tmp/s2"; echo "test/a/extra_test.dart"; } > "$tmp/extra"
  : > "$tmp/empty"
  local run="env CI_TEST_SHARD_ROOT=$fake bash $self"
  # $run is split on purpose: the temporary paths hold no spaces.
  # shellcheck disable=SC2086
  {
    expect_fail "a lost file" "did not run exactly" $run verify unit 2 "$tmp/lost" "$tmp/s2"
    expect_fail "a file in two shards" "ran in more than one shard" $run verify unit 2 "$tmp/twice" "$tmp/s2"
    expect_fail "a file outside the set" "did not run exactly" $run verify unit 2 "$tmp/s1" "$tmp/extra"
    expect_fail "a missing shard list" "expected 2 unit shard lists, found 1" $run verify unit 2 "$tmp/s1"
    expect_fail "an empty shard list" "empty or missing shard list" $run verify unit 2 "$tmp/s1" "$tmp/empty"
    expect_fail "a golden file in the unit lists" "did not run exactly" $run verify golden 1 "$tmp/s1"
    expect_fail "an index above the total" "index 3 is above total 2" $run unit 3 2
    expect_fail "index 0" "index must be a positive number, got '0'" $run unit 0 2
    expect_fail "a non-numeric total" "total must be a positive number, got 'x'" $run unit 1 x
    expect_fail "a total with a leading 0" "total must be a positive number, got '02'" $run unit 1 02
    expect_fail "an empty index" "index (1-based) or --all" $run unit "" 2
    expect_fail "verify with an empty total" "total must be a positive number, got ''" $run verify unit "" "$tmp/s1"
    expect_fail "verify with total 0" "total must be a positive number, got '0'" $run verify unit 0 "$tmp/s1"
    expect_fail "verify with total x" "total must be a positive number, got 'x'" $run verify unit x "$tmp/s1"
    expect_fail "verify with fewer than 3 arguments" "usage: verify" $run verify unit
    expect_fail "an unknown kind" "unknown kind: nope" $run verify nope 1 "$tmp/s1"
    expect_fail "no command" "usage: unit|golden" $run
    expect_fail "a missing total" "total shards" $run unit 1
    expect_fail "an unknown command" "unknown command: nope" $run nope 1 2
  }
  # An unknown kind exits with 2, apart from the 1 of every other refusal.
  local code=0
  env CI_TEST_SHARD_ROOT="$fake" bash "$self" verify nope 1 "$tmp/s1" > /dev/null 2>&1 || code=$?
  [ "$code" -eq 2 ] || die "self-test: an unknown kind exited with $code, not 2"
  echo "ok: an unknown kind exits with 2"
  # An empty set: a tree whose test/goldens holds no golden test.
  local bare="$tmp/bare"
  mkdir -p "$bare/test/goldens"
  touch "$bare/test/a_test.dart"
  # shellcheck disable=SC2086
  expect_fail "an empty golden set" "no golden test files found" \
    env CI_TEST_SHARD_ROOT="$bare" bash "$self" verify golden 1 "$tmp/s1"

  # 4. The partition check itself, on lists that overlap or leave a file out.
  printf '%s\n' test/a_test.dart test/b_test.dart > "$tmp/p-every"
  printf '%s\n' test/a_test.dart > "$tmp/p-unit"
  printf '%s\n' test/b_test.dart > "$tmp/p-golden"
  (check_partition "$tmp/p-unit" "$tmp/p-golden" "$tmp/p-every") > /dev/null \
    || die "self-test: check_partition refused an exact split"
  echo "ok: accepts an exact partition"
  expect_fail "a file in both sets" "in both the unit and the golden set" \
    check_partition "$tmp/p-every" "$tmp/p-golden" "$tmp/p-every"
  expect_fail "a file in neither set" "do not hold every test file" \
    check_partition "$tmp/p-unit" "$tmp/empty" "$tmp/p-every"

  # 5. A golden test in a file whose name puts it in the unit set.
  echo "  goldenTest('x', fileName: 'x');" > "$fake/test/a/two_test.dart"
  local repo_root="$root"
  root="$fake"
  expect_fail "a golden test in the unit set" "run in no shard: test/a/two_test.dart" check_golden_names
  root="$repo_root"
  rm -rf "$tmp"
  echo "self-test passed"
}

cmd="${1:?usage: unit|golden <index> <total> | unit|golden --all | verify <kind> <total> <list>... | self-test}"
case "$cmd" in
  self-test) self_test ;;
  verify)
    [ "$#" -ge 3 ] || die "usage: verify <kind> <total> <list>..."
    shift
    verify "$@"
    ;;
  unit | golden)
    index="${2:?index (1-based) or --all}"
    if [ "$index" = "--all" ]; then
      all_files "$cmd"
    else
      shard_files "$cmd" "$index" "${3:?total shards}"
    fi
    ;;
  *) die "unknown command: $cmd" ;;
esac
