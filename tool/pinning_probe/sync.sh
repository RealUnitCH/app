#!/usr/bin/env bash
# Keeps the pinning probe (tool/pinning_probe) in step with the app.
#
# The probe holds copies of the certificate pinning library and of the
# on-device pinning test, with the app's package imports rewritten to the
# probe package. Without arguments the copies are rewritten from the app;
# with --check nothing is written and the script fails when a copy differs
# from its source or any file of the probe still imports the app package.
#
# Usage: bash tool/pinning_probe/sync.sh [--check]
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
probe="$root/tool/pinning_probe"
app_package='package:realunit_wallet/'
from='package:realunit_wallet/packages/service/dfx/pinning/'
to='package:pinning_probe/'

# source in the app -> copy in the probe
files=(
  "lib/packages/service/dfx/pinning/api_certificate_pins.dart:lib/api_certificate_pins.dart"
  "lib/packages/service/dfx/pinning/pinned_api_client.dart:lib/pinned_api_client.dart"
  "integration_test/pinned_api_client_platform_test.dart:integration_test/pinned_api_client_platform_test.dart"
)

check=false
case "${1:-}" in
  --check) check=true ;;
  '') ;;
  *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac

status=0
for entry in "${files[@]}"; do
  source="$root/${entry%%:*}"
  copy="$probe/${entry#*:}"
  expected="$(sed "s#${from}#${to}#g" "$source")"
  if $check; then
    if [ ! -f "$copy" ] || [ "$expected" != "$(cat "$copy")" ]; then
      echo "::error file=tool/pinning_probe/${entry#*:}::differs from ${entry%%:*}; run bash tool/pinning_probe/sync.sh" >&2
      status=1
    fi
  else
    mkdir -p "$(dirname "$copy")"
    printf '%s\n' "$expected" > "$copy"
  fi
done

if leftovers="$(grep -rn --include='*.dart' --include='*.yaml' -F "$app_package" "$probe" \
  --exclude-dir=.dart_tool --exclude-dir=build --exclude-dir=ios --exclude-dir=android)"; then
  echo "$leftovers" >&2
  echo "::error::tool/pinning_probe imports the app package ($app_package); copy the code instead" >&2
  status=1
fi

exit "$status"
