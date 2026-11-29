#!/bin/bash
set -euo pipefail
app="$RUNNER_TEMP/KUTANACloudQADerivedData/Build/Products/CloudQA-iphonesimulator/KUTANA.app"
test -d "$app"
device="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["devices"]
for runtime, devices in sorted(runtimes.items(), reverse=True):
    choices = [d for d in devices if d["name"].startswith("iPhone")]
    if choices:
        print(next((d for d in choices if d["name"].endswith("Pro") and "Max" not in d["name"]), choices[0])["udid"])
        break
')"
test -n "$device"
printf "KUTANA_QA_SIMULATOR=%s\n" "$device" >> "$GITHUB_ENV"
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState unplugged --batteryLevel 100 || true
xcrun simctl install "$device" "$app"
output="$RUNNER_TEMP/kutana-visual-qa"
mkdir -p "$output"
bundle="fr.yaroconsulting.kutana.cloudqa"
capture() {
    local name="$1" style="$2"; shift 2
    xcrun simctl terminate "$device" "$bundle" >/dev/null 2>&1 || true
    xcrun simctl ui "$device" appearance "$style"
    xcrun simctl launch "$device" "$bundle" -kutanaVisualQA "$@"
    sleep 3
    xcrun simctl io "$device" screenshot "$output/$name.png"
}
capture 01-emploi-clair light
capture 02-annonces-clair light -kutanaMarket
capture 03-emploi-sombre dark
capture 04-fiche-emploi light -kutanaDetail
capture 05-fiche-annonce dark -kutanaMarket -kutanaDetail
capture 06-compte-connexion-apple light -kutanaAccount
