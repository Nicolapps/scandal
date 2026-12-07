#!/bin/bash
# Takes the App Store screenshots of the iOS app in the simulator, using the Debug build's
# made-up scanner and pages (see Scandal/App/ReviewDemo.swift).
# Usage: scripts/screenshots-ios.sh <simulator UDID> <output folder> [screen ...]
# On iPhone Duo, set its posture first (closed or open) and pass DISPLAY=1 (outer) or 3 (inner);
# `xcrun simctl io <UDID> enumerate` lists the displays.
set -euo pipefail
udid="$1"; out="$2"; shift 2
screens=("${@:-found ready scanning pages settings}")
app="build/Build/Products/Debug-iphonesimulator/Scandal.app"
bundle="dev.ettlin.nicolas.scandal"
mkdir -p "$out"

# US English, so the clock reads 9:41 rather than 09:41. Takes a reboot to apply.
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
if [ "$(xcrun simctl spawn "$udid" defaults read -g AppleLocale 2>/dev/null)" != "en_US" ] ||
   [ "$(xcrun simctl spawn "$udid" defaults read -g AppleICUForce24HourTime 2>/dev/null)" = "1" ]; then
    xcrun simctl spawn "$udid" defaults write -g AppleLocale en_US
    xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array en
    xcrun simctl spawn "$udid" defaults write -g AppleICUForce24HourTime -bool false
    xcrun simctl shutdown "$udid"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" -b >/dev/null
fi
xcrun simctl ui "$udid" appearance light
xcrun simctl install "$udid" "$app"
# Apple's traditions: Tuesday, January 9 at 9:41, full signal, full battery
# (BATTERY=charged adds the bolt). The time needs fractional seconds, in this Mac's time zone.
when=$(date -j -f "%Y-%m-%d %H:%M:%S" "2024-01-09 09:41:00" +%Y-%m-%dT%H:%M:%S.000%z | sed -E 's/([0-9]{2})$/:\1/')
xcrun simctl status_bar "$udid" override --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --operatorName "" --batteryState "${BATTERY:-discharging}" --batteryLevel 100
# On its own: set with the others, apps show another weekday.
xcrun simctl status_bar "$udid" override --time "$when"

i=1
for screen in ${screens[@]}; do
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    xcrun simctl launch "$udid" "$bundle" -ReviewDemo "$screen" -ReviewDemoStep list >/dev/null
    sleep "${WAIT:-5}"
    xcrun simctl io "$udid" screenshot ${DISPLAY:+--display=$DISPLAY} --type=png "$out/$(printf %02d $i)-$screen.png" >/dev/null 2>&1
    i=$((i+1))
done
