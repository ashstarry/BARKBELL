#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Screenshot fixture screens of the watch app on a simulator.
#   ios/tools/watch/shot.sh [-d <simulator udid>] [-b] [-c coach] [-l lang] <out-dir> W05 W07 …
#   -b  build and install first (otherwise uses what is installed)
# One simulator is shared: a lock directory serialises concurrent callers.
set -euo pipefail
cd "$(dirname "$0")/../../.."
device=A42419B6-DB87-4EFC-95FD-A004DAC7A9DC
build=0; coach=mack; lang=en
while getopts "d:bc:l:" flag; do
  case $flag in d) device=$OPTARG;; b) build=1;; c) coach=$OPTARG;; l) lang=$OPTARG;; *) exit 2;; esac
done
shift $((OPTIND - 1))
out=$1; shift
mkdir -p "$out"
derived="$PWD/ios/build/watch-ui/Derived"
app="$derived/Build/Products/Debug-watchsimulator/BarkbellWatch.app"
if [ $build = 1 ]; then
  xcodegen generate --spec ios/Watch/project.yml > /dev/null
  if ! xcodebuild -project ios/Watch/WatchLab.xcodeproj -scheme BarkbellWatch -destination "id=$device" \
      -derivedDataPath "$derived" -jobs 6 build > "$out/build.log" 2>&1; then
    grep -E "error" "$out/build.log" | sort -u | head -40
    echo "BUILD FAILED"; exit 1
  fi
fi
lock=/tmp/barkbell-watch-shot.lock
until mkdir "$lock" 2> /dev/null; do sleep 1; done
trap 'rmdir "$lock"' EXIT
xcrun simctl bootstatus "$device" -b > /dev/null
xcrun simctl install "$device" "$app"
for screen in "$@"; do
  xcrun simctl launch --terminate-running-process "$device" "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")" \
    --screen "$screen" --coach "$coach" --lang "$lang" > /dev/null
  sleep 4
  name="$screen"; [ "$coach" != mack ] && name="$name-$coach"; [ "$lang" != en ] && name="$name-$lang"
  xcrun simctl io "$device" screenshot "$out/$name.png" > /dev/null 2>&1
  echo "$out/$name.png"
done
