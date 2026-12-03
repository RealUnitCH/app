#!/usr/bin/env bash
#
# The visual baselines are rendered by the `regenerate` job in
# `.github/workflows/golden-regenerate.yaml` and validated by the
# `golden-tests` job in `.github/workflows/pull-request.yaml`. Both must
# render under the same toolchain, otherwise a regeneration commits
# baselines that the pull request check cannot reproduce. This check fails
# when the two jobs differ in any of:
#
#   * `runs-on`: one pinned image label, never `-latest` or an expression
#   * the `TZ` environment variable
#   * `timeout-minutes`
#   * the pinned `subosito/flutter-action` reference and its
#     `flutter-version`, `channel` and `cache` inputs
#   * the single-line `- run:` setup steps, in order
#   * the golden test command (`regenerate` adds only `--update-goldens`)
#
# It also fails when the runner's OS family does not match the render
# platform the tests use: the only `HostPlatform` enabled in
# `test/flutter_test_config.dart`, and the `goldens/<os>/` directory every
# committed baseline lives in. alchemist skips platform goldens on any other
# host, so a mismatch would let `golden-tests` pass without comparing a
# single baseline. Finally the "Render host" row of
# `docs/visual-regression-tests.md` must name the same image and time zone.
#
# The workflows are read as text, with the indentation the repository uses
# (two spaces per level). A changed layout fails closed with "not found".
#
# Usage:
#   scripts/check-golden-runner-parity.sh [<repo-root>]
#   scripts/check-golden-runner-parity.sh --self-test

set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

# Prints the lines of job <job> (two-space indented key under `jobs:`).
job_block() {
  awk -v job="$2" '
    /^jobs:[[:space:]]*(#.*)?$/ { injobs = 1; next }
    injobs && /^[^[:space:]#]/ { injobs = 0; inside = 0 }
    injobs && $0 ~ "^  " job ":[[:space:]]*(#.*)?$" { inside = 1; next }
    inside && /^  [^[:space:]#]/ { inside = 0 }
    inside { print }
  ' "$1"
}

# Value of a "key: value" line: drops the key, a trailing comment and quotes.
value_of() {
  sed -E 's/^[^:]*:[[:space:]]*//; s/[[:space:]]+#.*$//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/; s/[[:space:]]+$//'
}

# One job-level key (four spaces of indentation).
job_key() {
  { grep -E "^    $1:" || true; } | value_of
}

job_tz() {
  awk '
    /^    env:[[:space:]]*(#.*)?$/ { inenv = 1; next }
    inenv && /^    [^[:space:]]/ { inenv = 0 }
    inenv && /^      TZ:/ { print }
  ' | value_of
}

flutter_uses() {
  { grep -E '^      - uses:[[:space:]]*subosito/flutter-action@' || true; } | value_of
}

# One `with:` input of the flutter-action step.
flutter_input() {
  awk -v key="$1" '
    /^      - / { influtter = ($0 ~ /^      - uses:[[:space:]]*subosito\/flutter-action@/); next }
    influtter && $0 ~ "^          " key ":" { print }
  ' | value_of
}

setup_runs() {
  { grep -E '^      - run:' || true; } | value_of
}

test_command() {
  { grep -E '^        run:[[:space:]]*flutter test test/goldens' || true; } | value_of
}

check() {
  local root="${1%/}"
  local pr_wf="$root/.github/workflows/pull-request.yaml"
  local regen_wf="$root/.github/workflows/golden-regenerate.yaml"
  local config="$root/test/flutter_test_config.dart"
  local doc="$root/docs/visual-regression-tests.md"
  local f
  for f in "$pr_wf" "$regen_wf" "$config" "$doc"; do
    if [ ! -f "$f" ]; then
      echo "::error::${f} not found."
      return 1
    fi
  done
  if [ ! -d "$root/test/goldens" ]; then
    echo "::error::${root}/test/goldens not found."
    return 1
  fi

  local a b
  a="$(job_block "$pr_wf" golden-tests)"
  b="$(job_block "$regen_wf" regenerate)"
  if [ -z "$a" ]; then
    echo "::error::job golden-tests not found in ${pr_wf}."
    return 1
  fi
  if [ -z "$b" ]; then
    echo "::error::job regenerate not found in ${regen_wf}."
    return 1
  fi

  local fail=0
  # compare <what> <value in golden-tests> <value in regenerate>
  compare() {
    if [ -z "$2" ] || [ -z "$3" ]; then
      echo "::error::${1} not found in golden-tests or regenerate (golden-tests: '${2}', regenerate: '${3}')."
      fail=1
    elif [ "$2" != "$3" ]; then
      echo "::error::${1} differs: golden-tests '${2}', regenerate '${3}'. Change both jobs in the same pull request and regenerate the baselines."
      fail=1
    fi
  }

  local runs_on
  runs_on="$(printf '%s\n' "$a" | job_key runs-on)"
  compare "runs-on" "$runs_on" "$(printf '%s\n' "$b" | job_key runs-on)"
  compare "env TZ" "$(printf '%s\n' "$a" | job_tz)" "$(printf '%s\n' "$b" | job_tz)"
  compare "timeout-minutes" "$(printf '%s\n' "$a" | job_key timeout-minutes)" "$(printf '%s\n' "$b" | job_key timeout-minutes)"
  compare "subosito/flutter-action reference" "$(printf '%s\n' "$a" | flutter_uses)" "$(printf '%s\n' "$b" | flutter_uses)"
  local input
  for input in flutter-version channel cache; do
    compare "flutter-action input ${input}" "$(printf '%s\n' "$a" | flutter_input "$input")" "$(printf '%s\n' "$b" | flutter_input "$input")"
  done
  compare "setup run steps" "$(printf '%s\n' "$a" | setup_runs)" "$(printf '%s\n' "$b" | setup_runs)"

  local cmd_a cmd_b
  cmd_a="$(printf '%s\n' "$a" | test_command)"
  cmd_b="$(printf '%s\n' "$b" | test_command)"
  if [ -z "$cmd_a" ] || [ "$cmd_b" != "${cmd_a} --update-goldens" ]; then
    echo "::error::golden test command: golden-tests runs '${cmd_a}', regenerate must run exactly that plus --update-goldens, found '${cmd_b}'."
    fail=1
  fi

  # A pinned image label: <family>-<version>[-<variant>], no list, no
  # expression, no moving `-latest` alias.
  if ! printf '%s' "$runs_on" | grep -Eq '^(macos|ubuntu|windows)-[0-9][0-9.]*(-[a-z0-9]+)*$' \
    || printf '%s' "$runs_on" | grep -q 'latest'; then
    echo "::error::runs-on '${runs_on}' is not a pinned image label such as macos-15. An image change drifts every baseline at once."
    fail=1
  fi

  local family platform family_dir
  family="${runs_on%%-*}"
  case "$family" in
    macos) platform=macOS; family_dir=macos ;;
    ubuntu) platform=linux; family_dir=linux ;;
    windows) platform=windows; family_dir=windows ;;
    *) platform=''; family_dir='' ;;
  esac

  local platforms
  platforms="$({ grep -oE 'HostPlatform\.[A-Za-z]+' "$config" || true; } | sort -u | tr '\n' ' ' | sed 's/ $//')"
  if [ "$platforms" != "HostPlatform.${platform}" ]; then
    echo "::error::${config} enables '${platforms}', the runner ${runs_on} needs exactly HostPlatform.${platform}. alchemist skips platform goldens on other hosts, so golden-tests would pass without comparing them."
    fail=1
  fi

  # Every `<feature>/goldens/<os>/` directory below test/goldens/.
  local others pngs
  others="$(cd "$root/test/goldens"
    find . -mindepth 3 -type d \
      | awk -F/ '$(NF-1) == "goldens" { print }' \
      | { grep -v "/goldens/${family_dir:-none}\$" || true; })"
  if [ -n "$others" ]; then
    echo "::error::baseline directories under test/goldens/ that do not match the runner OS family (${family_dir:-unknown}):"
    printf '%s\n' "$others"
    fail=1
  fi
  pngs="$(find "$root/test/goldens" -type f -path "*/goldens/${family_dir:-none}/*.png" | wc -l | tr -d ' ')"
  if [ "$pngs" -eq 0 ]; then
    echo "::error::no committed baseline under test/goldens/**/goldens/${family_dir:-none}/."
    fail=1
  fi

  local tz row
  tz="$(printf '%s\n' "$a" | job_tz)"
  row="$(grep -E '^\| Render host \|' "$doc" || true)"
  if [ -z "$row" ] \
    || ! printf '%s' "$row" | grep -Fq "\`${runs_on}\`" \
    || ! printf '%s' "$row" | grep -Fq "TZ=${tz}"; then
    echo "::error::the 'Render host' row of ${doc} must name \`${runs_on}\` and TZ=${tz}."
    fail=1
  fi

  if [ "$fail" -ne 0 ]; then
    echo "::error::golden-tests and golden-regenerate.yaml are out of sync. See docs/visual-regression-tests.md, \"Runner image changes\"."
    return 1
  fi
  echo "golden-tests and regenerate share ${runs_on}, TZ=${tz}, the Flutter setup and ${pngs} ${family_dir} baselines."
}

# The sed scripts in the self-test are literal on purpose (`${{ }}`, backticks).
# shellcheck disable=SC2016
self_test() {
  local root="$1"
  local failures=0 got
  # Global, so the EXIT trap still sees it.
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  local dir="$tmp/case"

  # A copy of the files the check reads, plus one baseline.
  copy() {
    rm -rf "$dir"
    mkdir -p "$dir/.github/workflows" "$dir/test/goldens/screens/x/goldens/macos" "$dir/docs"
    cp "$root/.github/workflows/pull-request.yaml" "$root/.github/workflows/golden-regenerate.yaml" "$dir/.github/workflows/"
    cp "$root/test/flutter_test_config.dart" "$dir/test/"
    cp "$root/docs/visual-regression-tests.md" "$dir/docs/"
    : > "$dir/test/goldens/screens/x/goldens/macos/x.png"
  }

  # Runs the check on the copy and compares the outcome with <pass|fail>.
  outcome() {
    if bash "$SCRIPT" "$dir" > "$tmp/out" 2>&1; then got=pass; else got=fail; fi
    if [ "$got" != "$1" ]; then
      echo "self-test: '${2}' expected ${1}, got ${got}:"
      cat "$tmp/out"
      failures=$((failures + 1))
    fi
  }

  # expect fail <name> <sed script> <file below the copy>...
  # Each listed file must change, so a stale pattern cannot pass silently.
  expect() {
    local want="$1" name="$2" script="$3" f
    shift 3
    copy
    for f in "$@"; do
      sed -i.bak -E "$script" "$dir/$f"
      rm -f "$dir/$f.bak"
      if cmp -s "$dir/$f" "$root/$f"; then
        echo "self-test: '${name}' did not change ${f}"
        failures=$((failures + 1))
        return 0
      fi
    done
    outcome "$want" "$name"
  }

  local pr=.github/workflows/pull-request.yaml
  local regen=.github/workflows/golden-regenerate.yaml
  local doc=docs/visual-regression-tests.md
  local config=test/flutter_test_config.dart

  copy
  outcome pass "unchanged copy"

  expect fail "runs-on differs" 's/^(    runs-on:) macos-15$/\1 macos-14/' "$regen"
  expect fail "runs-on moves to macos-latest everywhere" 's/macos-15/macos-latest/g' "$pr" "$regen" "$doc"
  expect fail "runs-on is an expression" 's/^(    runs-on:) macos-15$/\1 ${{ matrix.os }}/' "$pr" "$regen"
  expect fail "both jobs move to ubuntu-24.04 with macOS baselines" 's/macos-15/ubuntu-24.04/g' "$pr" "$regen" "$doc"
  expect fail "TZ differs" 's/^(      TZ:) Europe\/Zurich$/\1 UTC/' "$regen"
  expect fail "TZ removed" '/^      TZ:/d' "$pr"
  expect fail "timeout differs" 's/^(    timeout-minutes:) 30$/\1 45/' "$regen"
  expect fail "flutter-version differs" 's/^(          flutter-version:) .*/\1 "3.41.7"/' "$regen"
  expect fail "flutter cache differs" 's/^(          cache:) false$/\1 true/' "$pr"
  expect fail "flutter-action reference differs" 's/^(      - uses: subosito\/flutter-action@)[0-9a-f]+/\1v2/' "$regen"
  expect fail "setup step removed" '/^      - run: dart run tool\/generate_release_info.dart$/d' "$regen"
  expect fail "test command differs" 's/^(        run: flutter test test\/goldens) --update-goldens$/\1\/screens --update-goldens/' "$regen"
  expect fail "golden-tests renamed" 's/^  golden-tests:/  visual:/' "$pr"
  expect fail "render platform differs" 's/HostPlatform\.macOS/HostPlatform.linux/' "$config"
  expect fail "doc names another image" 's/^(\| Render host \|.*)`macos-15`/\1`macos-14`/' "$doc"

  copy
  mkdir -p "$dir/test/goldens/screens/x/goldens/linux"
  outcome fail "baseline directory for another OS"

  copy
  rm "$dir/test/goldens/screens/x/goldens/macos/x.png"
  outcome fail "no baseline"

  if [ "$failures" -ne 0 ]; then
    echo "::error::check-golden-runner-parity.sh self-test: ${failures} case(s) failed."
    return 1
  fi
  echo "check-golden-runner-parity.sh self-test passed."
}

if [ "${1:-}" = '--self-test' ]; then
  self_test "$(cd "$(dirname "$SCRIPT")/.." && pwd)"
  exit $?
fi
check "${1:-.}"
