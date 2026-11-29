#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# WATCH-002: the watch team's paired scenarios (ios/tools/watch/paired_cases.py, unchanged) against the REAL phone
# app instead of the probe. Builds BARKBELL (with its embedded watch app) in Debug with the phone-side lab seeding
# (BARKBELL_WATCH_LAB=WATCH_LAB, ios/App/Services/Watch/WatchWireLab.swift), installs it on the paired set, runs the
# named cases (default: every case that needs no fault injection on the phone). Take the shared UI lock first.
set -euo pipefail
cd "$(dirname "$0")/../../.."
phone=E37C9E88-859F-4196-871C-D6980E4E739D
watch=656C053C-74DB-47CB-A003-92E56AEC993A
out="$PWD/ios/build/watchwire"
derived="$out/Derived"
mkdir -p "$out"
xcrun simctl bootstatus "$phone" -b
xcrun simctl bootstatus "$watch" -b
# The founder works on this Mac: simulators stay silent (lead's standing rule).
"$(cd "$(dirname "$0")/.." && pwd)/mute_sims.sh"
(cd ios && xcodegen generate > /dev/null)
xcodebuild -project ios/BARKBELL.xcodeproj -scheme BARKBELL -configuration Debug -destination "id=$phone" \
  -derivedDataPath "$derived" -jobs 2 -disableAutomaticPackageResolution -skipPackageUpdates \
  BARKBELL_WATCH_LAB=WATCH_LAB build > "$out/build.log"
products="$derived/Build/Products"
xcrun simctl install "$phone" "$products/Debug-iphonesimulator/BARKBELL.app"
xcrun simctl install "$watch" "$products/Debug-iphonesimulator/BARKBELL.app/Watch/BarkbellWatch.app"
cases=("$@")
if [ ${#cases[@]} -eq 0 ]; then
  cases=(log-on-watch adjust-then-log-on-watch timed-bodyweight watch-app-killed-mid-workout
    phone-app-killed-mid-workout start-from-phone start-from-watch rest-over-and-overtime on-time-go unmarked-go
    link-drop-mid-rest nag-offline crown-wrist-down crown-teaching finish-on-watch unwell-exit-on-watch
    finish-preview finish-all-logged last-set-no-rest undo-accepted log-feels-instant offline-rest
    add-set-on-wrist offline-log-replay)
fi
python3 ios/tools/watch/paired_cases.py "$phone" "$watch" "$out" "${cases[@]}"
