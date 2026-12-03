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
#   * the job-level `env:` block, which must set `TZ`
#   * `timeout-minutes`
#   * the pinned `subosito/flutter-action` reference and its
#     `flutter-version`, `channel` and `cache` inputs
#   * every step from the `subosito/flutter-action` step through the golden
#     test step, in order (comments, blank lines and step names ignored;
#     `regenerate` adds only `--update-goldens` to the test command)
#
# Steps before the Flutter setup (checkout, this check) may differ: they do
# not take part in rendering.
#
# It also fails when the runner's OS family does not match the render
# platform the tests use: the only `HostPlatform` enabled in
# `test/flutter_test_config.dart`, and the `goldens/<os>/` directories of
# the committed baselines. alchemist skips platform goldens on any other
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

# The job-level `env:` block (lines below `    env:`), without comments.
job_env() {
  awk '
    /^    env:[[:space:]]*(#.*)?$/ { inenv = 1; next }
    inenv && /^    [^[:space:]]/ { inenv = 0 }
    inenv && /^      [^[:space:]#]/ { sub(/[[:space:]]+#.*$/, ""); print }
  '
}

job_tz() {
  job_env | { grep -E '^      TZ:' || true; } | value_of
}

flutter_uses() {
  { grep -E '^(      - |        )uses:[[:space:]]*subosito/flutter-action@' || true; } | value_of
}

# One `with:` input of the flutter-action step.
flutter_input() {
  awk -v key="$1" '
    /^      - / { influtter = 0 }
    /^(      - |        )uses:[[:space:]]*subosito\/flutter-action@/ { influtter = 1; next }
    influtter && $0 ~ "^          " key ":" { print }
  ' | value_of
}

# The steps from the flutter-action step through the golden test step, one
# step at a time. Comments, blank lines and step names are dropped, and
# `- run: x` is written as `-` plus `run: x`, so a named and an unnamed copy
# of the same step compare equal. `--update-goldens` is dropped from the
# test command.
golden_steps() {
  awk '
    function flush() {
      if (buf == "") return
      if (buf ~ /\n        uses:[[:space:]]*subosito\/flutter-action@/) on = 1
      if (on) printf "%s", buf
      if (on && buf ~ /\n        run:[[:space:]]*flutter test test\/goldens/) done = 1
      buf = ""
    }
    function add(line) {
      if (line ~ /^        run:[[:space:]]*flutter test test\/goldens/) sub(/[[:space:]]+--update-goldens$/, "", line)
      buf = buf line "\n"
    }
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    { sub(/[[:space:]]+#.*$/, "") }
    /^    [^[:space:]-]/ { flush(); if (done) exit; insteps = 0; next }
    /^      - / {
      flush(); if (done) exit
      insteps = 1
      buf = "      -\n"
      if ($0 !~ /^      - name:/) add("        " substr($0, 9))
      next
    }
    /^        name:/ { next }
    insteps { add($0) }
    END { if (!done) flush() }
  '
}

test_command() {
  { grep -E '^(        |      - )run:[[:space:]]*flutter test test/goldens' || true; } | value_of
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
  compare "job env" "$(printf '%s\n' "$a" | job_env)" "$(printf '%s\n' "$b" | job_env)"
  compare "timeout-minutes" "$(printf '%s\n' "$a" | job_key timeout-minutes)" "$(printf '%s\n' "$b" | job_key timeout-minutes)"
  compare "subosito/flutter-action reference" "$(printf '%s\n' "$a" | flutter_uses)" "$(printf '%s\n' "$b" | flutter_uses)"
  local input
  for input in flutter-version channel cache; do
    compare "flutter-action input ${input}" "$(printf '%s\n' "$a" | flutter_input "$input")" "$(printf '%s\n' "$b" | flutter_input "$input")"
  done

  local steps_a steps_b
  steps_a="$(printf '%s\n' "$a" | golden_steps)"
  steps_b="$(printf '%s\n' "$b" | golden_steps)"
  if [ -z "$steps_a" ] || [ -z "$steps_b" ]; then
    echo "::error::steps from the Flutter setup to the golden test not found in golden-tests or regenerate."
    fail=1
  elif [ "$steps_a" != "$steps_b" ]; then
    echo "::error::steps from the Flutter setup to the golden test differ (< golden-tests, > regenerate):"
    diff <(printf '%s\n' "$steps_a") <(printf '%s\n' "$steps_b") || true
    fail=1
  fi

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

# Breaks a copy of the tree once per rule and expects the check to fail with
# that rule's message. The mutations read the current values instead of
# naming them, so a correct runner, time zone or timeout change keeps the
# self-test green. The sed scripts are literal on purpose (`${{ }}`).
# shellcheck disable=SC2016
self_test() {
  local root="$1"
  local failures=0 got
  # Global, so the EXIT trap still sees it.
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  local dir="$tmp/case"
  local pr=.github/workflows/pull-request.yaml
  local regen=.github/workflows/golden-regenerate.yaml
  local doc=docs/visual-regression-tests.md
  local config=test/flutter_test_config.dart
  local label other os_dir other_dir
  label="$(job_block "$root/$pr" golden-tests | job_key runs-on)"
  case "$label" in
    ubuntu-*) other=macos-15; os_dir=linux; other_dir=macos ;;
    windows-*) other=ubuntu-24.04; os_dir=windows; other_dir=linux ;;
    *) other=ubuntu-24.04; os_dir=macos; other_dir=linux ;;
  esac

  # A copy of the files the check reads, plus one baseline.
  copy() {
    rm -rf "$dir"
    mkdir -p "$dir/.github/workflows" "$dir/test/goldens/screens/x/goldens/$os_dir" "$dir/docs"
    cp "$root/$pr" "$root/$regen" "$dir/.github/workflows/"
    cp "$root/$config" "$dir/test/"
    cp "$root/$doc" "$dir/docs/"
    : > "$dir/test/goldens/screens/x/goldens/$os_dir/x.png"
  }

  # outcome <pass|fail> <name> [<expected error text>]
  outcome() {
    if bash "$SCRIPT" "$dir" > "$tmp/out" 2>&1; then got=pass; else got=fail; fi
    if [ "$got" != "$1" ]; then
      echo "self-test: '${2}' expected ${1}, got ${got}:"
      cat "$tmp/out"
      failures=$((failures + 1))
    elif [ -n "${3:-}" ] && ! grep -Fq -- "$3" "$tmp/out"; then
      echo "self-test: '${2}' failed without '${3}':"
      cat "$tmp/out"
      failures=$((failures + 1))
    fi
  }

  # changed <name> <file>...: each listed file must differ from the tree,
  # so a stale mutation cannot pass silently.
  changed() {
    local name="$1" f
    shift
    for f in "$@"; do
      if cmp -s "$dir/$f" "$root/$f"; then
        echo "self-test: '${name}' did not change ${f}"
        failures=$((failures + 1))
        return 1
      fi
    done
  }

  # expect <name> <expected error text> <sed script> <file>...
  expect() {
    local name="$1" err="$2" script="$3" f
    shift 3
    copy
    for f in "$@"; do
      sed -i.bak -E "$script" "$dir/$f"
      rm -f "$dir/$f.bak"
    done
    changed "$name" "$@" || return 0
    outcome fail "$name" "$err"
  }

  # expect_awk <pass|fail> <name> <expected error text> <awk program> <file>
  expect_awk() {
    copy
    awk "$4" "$dir/$5" > "$tmp/awk.out"
    cp "$tmp/awk.out" "$dir/$5"
    changed "$2" "$5" || return 0
    outcome "$1" "$2" "$3"
  }

  copy
  outcome pass "unchanged copy"

  expect "runs-on differs" "runs-on differs" \
    's/^(    runs-on:[[:space:]]*)([^[:space:]#]+)/\1\2-drift/' "$regen"
  expect "runs-on moves to macos-latest everywhere" "is not a pinned image label" \
    "s/${label}/macos-latest/g" "$pr" "$regen" "$doc"
  expect "runs-on is an expression" "is not a pinned image label" \
    's/^(    runs-on:[[:space:]]*)[^[:space:]#]+/\1${{ matrix.os }}/' "$pr" "$regen"
  expect "both jobs move to another OS family" "needs exactly HostPlatform." \
    "s/${label}/${other}/g" "$pr" "$regen" "$doc"
  expect "TZ differs" "env TZ differs" \
    's/^(      TZ:[[:space:]]*)[^[:space:]#]+/\1Drift\/Zone/' "$regen"
  expect "TZ removed" "env TZ not found" '/^      TZ:/d' "$pr"
  expect "timeout differs" "timeout-minutes differs" \
    's/^(    timeout-minutes:[[:space:]]*[0-9]+)/\19/' "$regen"
  expect "flutter-version differs" "flutter-action input flutter-version differs" \
    's/^(          flutter-version:[[:space:]]*).*/\1"0.0.0-drift"/' "$regen"
  expect "flutter cache differs" "flutter-action input cache differs" \
    's/^(          cache:[[:space:]]*)[a-z]+/\1drift/' "$pr"
  expect "flutter-action reference differs" "subosito/flutter-action reference differs" \
    's/^((      - |        )uses:[[:space:]]*subosito\/flutter-action@)[^[:space:]]+/\1drift/' "$regen"
  expect "test command differs" "golden test command" \
    's/^((        |      - )run:[[:space:]]*flutter test test\/goldens)/\1\/screens/' "$regen"
  expect "golden-tests renamed" "job golden-tests not found" 's/^  golden-tests:/  visual:/' "$pr"
  expect "render platform differs" "needs exactly HostPlatform." \
    's/HostPlatform\.[A-Za-z]+/HostPlatform.drift/' "$config"
  expect "doc names another image" "Render host" \
    "s/^(\\| Render host \\|.*)\`${label}\`/\\1\`${label}-drift\`/" "$doc"

  # The awk mutations below work on the first step after the Flutter setup,
  # whether the steps are written with or without a name.
  local flutter='/^(      - |        )uses:[[:space:]]*subosito\/flutter-action@/ { f = 1 }'
  expect_awk fail "setup step differs" "steps from the Flutter setup to the golden test differ" "
    $flutter"'
    f && !d && /^(      - |        )run:/ && !/flutter test test\/goldens/ { $0 = $0 " --drift"; d = 1 }
    { print }' "$regen"
  expect_awk fail "named multi-line step added to one job" "steps from the Flutter setup to the golden test differ" '
    f && !d && /^      - / {
      print "      - name: Install fonts"
      print "        run: |"
      print "          echo drift"
      d = 1
    }
    '"$flutter"'
    { print }' "$regen"
  expect_awk fail "step env on the golden test in one job" "steps from the Flutter setup to the golden test differ" '
    { print }
    /^(        |      - )run:[[:space:]]*flutter test test\/goldens/ {
      print "        env:"
      print "          LANG: C"
    }' "$regen"
  expect_awk fail "job env added to one job" "job env differs" '
    { print }
    /^    env:/ { print "      LANG: C" }' "$regen"
  # Adds a name to that step, or removes it when the step has one.
  expect_awk pass "a step named in one job only" "" '
    f && !d && /^      - / {
      d = 1
      if ($0 ~ /^      - name:/) { unname = 1; next }
      print "      - name: Named setup step"
      sub(/^      - /, "        ")
    }
    unname { sub(/^        /, "      - "); unname = 0 }
    '"$flutter"'
    { print }' "$regen"

  copy
  mkdir -p "$dir/test/goldens/screens/x/goldens/$other_dir"
  outcome fail "baseline directory for another OS" "baseline directories"

  copy
  rm "$dir/test/goldens/screens/x/goldens/$os_dir/x.png"
  outcome fail "no baseline" "no committed baseline"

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
