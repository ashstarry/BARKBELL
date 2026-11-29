#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build/TASK-009
run=$(mktemp -d "$PWD/build/TASK-009/gallery-run.XXXXXX")
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys;print(next(d["udid"] for devices in json.load(sys.stdin)["devices"].values() for d in devices if d["name"]=="iPhone 17"))')
xcrun simctl boot "$device" 2>/dev/null || true
xcrun simctl bootstatus "$device" -b
original=$(xcrun simctl ui "$device" content_size)
trap 'xcrun simctl ui "$device" content_size "$original" >/dev/null 2>&1 || true' EXIT
xcodegen generate
build=(xcodebuild -project BARKBELL.xcodeproj -scheme BARKBELL -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO -derivedDataPath build/DerivedData -disableAutomaticPackageResolution -skipPackageUpdates)
"${build[@]}" build-for-testing
start=$SECONDS
for size in Default Large; do
    category=large
    [[ $size == Default ]] || category=extra-large
    xcrun simctl ui "$device" content_size "$category"
    bundle="$run/$size.xcresult"
    tests=(-only-testing:ShellUITests/FixtureGalleryTests/testEnglish"$size" -only-testing:ShellUITests/FixtureGalleryTests/testSpanish"$size")
    [[ $size != Default ]] || tests+=(-only-testing:AppTests/FixtureListTests)
    "${build[@]}" -test-timeouts-enabled NO -resultBundlePath "$bundle" "${tests[@]}" test-without-building
done
python3 tools/gallery/export.py "$run/exports" build/gallery tools/gallery/fixtures.txt
echo "Gallery wall time: $((SECONDS-start)) seconds after build; results: $run"
