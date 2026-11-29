#!/bin/bash
set -euo pipefail
app="${1:?Pass the development-signed CloudQA .app from Xcode}"
test -d "$app"
test -f "$app/Info.plist"
test -f "$app/embedded.mobileprovision"
test "$(uname -s)" = Darwin || { echo "A signed device build must be checked on macOS." >&2; exit 1; }
umask 077
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
codesign --verify --strict "$app"
codesign --display --entitlements - --xml "$app" > "$tmp/entitlements.plist"
security cms -D -i "$app/embedded.mobileprovision" -o "$tmp/profile.plist"
python3 "$(dirname "$0")/kutana-device-preflight.py" "$app/Info.plist" "$tmp/entitlements.plist" "$tmp/profile.plist"
