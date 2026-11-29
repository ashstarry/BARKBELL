#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/../../.."
out="$PWD/ios/build/watch/ReleaseCheck"
mkdir -p "$out"
xcodegen generate --spec ios/Watch/project.yml
xcodebuild -project ios/Watch/WatchLab.xcodeproj -scheme BarkbellWatch -configuration Release -destination 'generic/platform=watchOS Simulator' -derivedDataPath "$out" -disableAutomaticPackageResolution -skipPackageUpdates -jobs 2 build > "$out/build.log" 2>&1 || { tail -50 "$out/build.log";exit 1; }
if grep -i ' warning:' "$out/build.log" | sort -u; [ "$(grep -ci ' warning:' "$out/build.log")" != 0 ]; then echo "RELEASE HAS WARNINGS"; exit 1; fi
tail -3 "$out/build.log"
python3 - "$out/Build/Products/Release-watchsimulator/BarkbellWatch.app" <<'PY'
import pathlib,sys
app=pathlib.Path(sys.argv[1])
for binary in [app/"BarkbellWatch",app/"PlugIns"/"BarkbellWatchWidgets.appex"/"BarkbellWatchWidgets"]:
    data=binary.read_bytes()
    bad=[s for s in ["--live-scenario","--case","--echo","--audit","--exercise-health","--resume-fixture","verdict","FakeTrainingPort","ProbeFixture","DeviceScenario","ScenarioArguments","LinkTrace","SimulatedTransport"] if s.encode() in data]
    if bad:sys.exit(f"{binary.name}: embedded lab markers {bad}")
    print(binary.name, "CLEAN")
PY
echo "RELEASE CLEAN"
