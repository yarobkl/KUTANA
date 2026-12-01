#!/bin/bash
set -euo pipefail
push_recipe=false
if [[ "${1:-}" == "--push-recipe" ]]; then
  push_recipe=true
  shift
fi
[[ "$#" == 1 ]] || { echo "Usage: kutana-device-preflight.sh [--push-recipe] <CloudQA.app>" >&2; exit 1; }
app="$1"
test -d "$app"
test -f "$app/Info.plist"
test -f "$app/embedded.mobileprovision"
test "$(uname -s)" = Darwin || { echo "A signed device build must be checked on macOS." >&2; exit 1; }
umask 077
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
codesign --verify --strict "$app" > "$tmp/signature.log" 2>&1 || { echo "CloudQA preflight: signature verification failed." >&2; exit 1; }
codesign --display --entitlements - --xml "$app" > "$tmp/entitlements.plist" 2> "$tmp/signature.log" || { echo "CloudQA preflight: cannot extract signed entitlements." >&2; exit 1; }
security cms -D -i "$app/embedded.mobileprovision" -o "$tmp/profile.plist" 2> "$tmp/profile.log" || { echo "CloudQA preflight: cannot decode the embedded profile." >&2; exit 1; }
set -- "$app/Info.plist" "$tmp/entitlements.plist" "$tmp/profile.plist"
if $push_recipe; then
  set -- --push-recipe "$@"
fi
python3 "$(dirname "$0")/kutana-device-preflight.py" "$@"
