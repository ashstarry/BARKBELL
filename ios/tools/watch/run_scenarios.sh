#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/../../.."
phone=E37C9E88-859F-4196-871C-D6980E4E739D
watch=656C053C-74DB-47CB-A003-92E56AEC993A
out="$PWD/ios/build/watch"
derived="$out/Derived"
mkdir -p "$out/device-log-on-watch"
xcrun simctl bootstatus "$phone" -b
xcrun simctl bootstatus "$watch" -b
xcodegen generate --spec ios/Watch/project.yml
xcodebuild -project ios/Watch/WatchLab.xcodeproj -scheme WatchProbe -destination "id=$phone" -derivedDataPath "$derived" -jobs 2 -disableAutomaticPackageResolution -skipPackageUpdates build > "$out/build.log"
products="$derived/Build/Products"
xcrun simctl install "$phone" "$products/Debug-iphonesimulator/WatchProbe.app"
xcrun simctl install "$watch" "$products/Debug-watchsimulator/BarkbellWatch.app"
swift run --package-path ios/Packages/WatchLink --disable-sandbox -c release --jobs 2 WatchScenarios "$out"
python3 ios/tools/watch/paired_cases.py "$phone" "$watch" "$out" "$@"
