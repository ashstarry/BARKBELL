#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# TASK-019: prove the two flavours on the simulator, without Apple's servers.
#   ios/tools/release/check_flavors.sh [--no-build] [--no-install]
# 1. Builds Release (normal) and Admin for the iOS simulator, signed "to run locally" (no team, no profiles).
# 2. The normal products (app, widgets, watch app, watch widgets) contain no admin, fixture, lab or DEBUG-only code or
#    resources; the admin products do contain the panel.
# 3. Every bundle id, companion id, App Group and URL scheme differs between the flavours and matches Flavor.xcconfig.
# 4. Both apps install side by side on one simulator and both launch (BB_SIM_ID, default "UI Sim C").
set -euo pipefail
source "$(dirname "$0")/common.sh"
build=1; install=1
for arg in "$@"; do
  case "$arg" in --no-build) build=0 ;; --no-install) install=0 ;; *) stop "unknown argument $arg" ;; esac
done
sim="${BB_SIM_ID:-EB75CA06-8CD4-4207-834E-814C17D6216D}"
derived="$IOS/build/flavors"
mkdir -p "$derived"
fail=0
bad() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok:   $*"; }

if [ $build = 1 ]; then
  [ -f "$IOS/App/Admin/AdminIcon.xcassets/AppIconAdmin.appiconset/AppIconAdmin.png" ] || FLAVOR=admin ensure_admin_icons
  xcodegen generate --spec "$IOS/project.yml" --project "$IOS" --quiet
  for pair in "BARKBELL Release" "BARKBELL-Admin Admin"; do
    set -- $pair
    log="$derived/build-$2.log"
    echo "build $1 ($2) → $log"
    xcodebuild -project "$IOS/BARKBELL.xcodeproj" -scheme "$1" -configuration "$2" \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" \
      CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
      BARKBELL_GIT_COMMIT="$(git_commit)" -jobs 4 build > "$log" 2>&1 \
      || { grep -E 'error:' "$log" | sort -u | head -20; stop "build $2 failed"; }
  done
fi

products() { # <config> → the four bundles
  local app="$derived/Build/Products/$1-iphonesimulator/BARKBELL.app"
  echo "$app" "$app/PlugIns/BarkbellWidgets.appex" "$app/Watch/BarkbellWatch.app" \
    "$app/Watch/BarkbellWatch.app/PlugIns/BarkbellWatchWidgets.appex"
}
binary() { /usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$1/Info.plist" 2>/dev/null | sed "s|^|$1/|"; }
key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist" 2>/dev/null || true; }
groups() { # App Groups from the simulator binary's embedded entitlements (__TEXT,__entitlements)
  otool -arch arm64 -X -s __TEXT __entitlements "$(binary "$1")" 2>/dev/null | python3 -c '
import plistlib,sys
raw=b""
for line in sys.stdin:
    for word in line.split()[1:]:
        raw+=bytes.fromhex(word)[::-1]
start=raw.find(b"<?xml"); end=raw.find(b"</plist>")
print(" ".join(plistlib.loads(raw[start:end+8]).get("com.apple.security.application-groups",[])) if start>=0 else "")'
}
echo
echo "== 2. what the normal build must not carry"
markers=(AdminCenter AdminPanel AdminActions AdminOverlay AdminSystem AdminWatchList AdminFixtureBrowser FixtureRouter
  admin.clock.offset admin.clockOffset "BB ADMIN" BARKBELL_ADMIN
  HomeFixture LoggerFixture CardsFixture PacksFixture PlanFixture LogFixture BodyGroupFixture OnboardingFixture
  CardioFixture SwapFixture DetailFixture SettingsFixtures RestActivityFixture ImportFixture CoachFixture FixtureHost
  -ui-fixture -shell-testing -training-fresh -cloud-fixture -widget-fixture "Developer tools" CloudFixture
  WatchWireLab DeviceScenario ScenarioArguments FakeTrainingPort ProbeFixture --live-scenario --screen)
for bundle in $(products Release); do
  file="$(binary "$bundle")"
  [ -f "$file" ] || { bad "missing $file"; continue; }
  hits=()
  for m in "${markers[@]}"; do LC_ALL=C grep -aqF -- "$m" "$file" && hits+=("$m"); done
  [ ${#hits[@]} = 0 ] && ok "$(basename "$file") carries none of ${#markers[@]} admin/fixture/lab/DEBUG markers" \
    || bad "$(basename "$file") carries: ${hits[*]}"
done
app="$derived/Build/Products/Release-iphonesimulator/BARKBELL.app"
for resource in fixtures.txt import_sample_hevy.csv; do
  [ -e "$app/$resource" ] && bad "normal app bundles $resource" || ok "normal app has no $resource"
done
for car in "$app/Assets.car" "$app/Watch/BarkbellWatch.app/Assets.car"; do
  info="$(xcrun assetutil --info "$car" 2>/dev/null)"
  grep -q AppIconAdmin <<< "$info" && bad "$(dirname "$car" | xargs basename): AppIconAdmin in Assets.car" \
    || ok "$(dirname "$car" | xargs basename): no admin icon in Assets.car"
done
admin="$derived/Build/Products/Admin-iphonesimulator/BARKBELL.app"
for m in AdminPanel FixtureRouter; do
  LC_ALL=C grep -aqF "$m" "$(binary "$admin")" && ok "admin app carries $m" || bad "admin app lacks $m"
done
LC_ALL=C grep -aqF AdminWatchList "$(binary "$admin/Watch/BarkbellWatch.app")" && ok "admin watch app carries AdminWatchList" \
  || bad "admin watch app lacks AdminWatchList"
for car in "$admin/Assets.car" "$admin/Watch/BarkbellWatch.app/Assets.car"; do
  info="$(xcrun assetutil --info "$car" 2>/dev/null)"
  grep -q AppIconAdmin <<< "$info" && ok "$(dirname "$car" | xargs basename) (admin): AppIconAdmin is the icon" \
    || bad "$(dirname "$car" | xargs basename) (admin): no AppIconAdmin"
done
if [ -f "$derived/build-Admin.log" ]; then
  grep -E 'swift-frontend|swiftc' "$derived/build-Admin.log" | grep -F 'BARKBELL' | grep -q -- ' -Onone' \
    && bad "admin app compiled without optimisation" || ok "admin app compiled optimised (no -Onone), without DEBUG"
fi

echo
echo "== 3. identifiers per flavour"
declare -a seen_normal seen_admin
for pair in "normal Release" "admin Admin"; do
  set -- $pair
  flavor=$1; config=$2
  expect() { python3 "$RELEASE/flavor.py" get "$1" "$flavor"; }
  read -r a w wa ww <<< "$(products "$config")"
  values=()
  check() { # <what> <actual> <expected>
    [ "$2" = "$3" ] && ok "$flavor $1 = $2" || bad "$flavor $1 = '$2', expected '$3'"
    values+=("$2")
  }
  check "app id" "$(key "$a" CFBundleIdentifier)" "$(expect BARKBELL_BUNDLE_ID)"
  check "widgets id" "$(key "$w" CFBundleIdentifier)" "$(expect BARKBELL_WIDGETS_BUNDLE_ID)"
  check "watch id" "$(key "$wa" CFBundleIdentifier)" "$(expect BARKBELL_WATCH_BUNDLE_ID)"
  check "watch widgets id" "$(key "$ww" CFBundleIdentifier)" "$(expect BARKBELL_WATCH_WIDGETS_BUNDLE_ID)"
  check "watch companion" "$(key "$wa" WKCompanionAppBundleIdentifier)" "$(expect BARKBELL_BUNDLE_ID)"
  check "app group (app)" "$(groups "$a")" "$(expect BARKBELL_APP_GROUP)"
  check "app group (widgets)" "$(groups "$w")" "$(expect BARKBELL_APP_GROUP)"
  check "watch group (watch)" "$(groups "$wa")" "$(expect BARKBELL_WATCH_GROUP)"
  check "watch group (watch widgets)" "$(groups "$ww")" "$(expect BARKBELL_WATCH_GROUP)"
  check "app group key" "$(key "$a" BarkbellAppGroup)" "$(expect BARKBELL_APP_GROUP)"
  check "watch group key" "$(key "$wa" BarkbellWatchGroup)" "$(expect BARKBELL_WATCH_GROUP)"
  check "url scheme" "$(key "$a" CFBundleURLTypes:0:CFBundleURLSchemes:0)" "$(expect BARKBELL_URL_SCHEME)"
  check "watch url scheme" "$(key "$wa" CFBundleURLTypes:0:CFBundleURLSchemes:0)" "$(expect BARKBELL_WATCH_URL_SCHEME)"
  check "display name" "$(key "$a" CFBundleDisplayName)" "$(expect BARKBELL_DISPLAY_NAME)"
  check "flavour key" "$(key "$a" BarkbellFlavor)" "$flavor"
  if [ "$flavor" = normal ]; then seen_normal=("${values[@]}"); else seen_admin=("${values[@]}"); fi
done
shared=0
for v in "${seen_normal[@]}"; do
  [ "$v" = "" ] && continue
  for x in "${seen_admin[@]}"; do [ "$v" = "$x" ] && { [ "$v" = "normal" ] || shared=$((shared + 1)); }; done
done
[ $shared = 0 ] && ok "no identifier is shared between the flavours" || bad "$shared identifiers shared between the flavours"

if [ $install = 1 ]; then
  echo
  echo "== 4. both on one simulator ($sim)"
  booted=0
  if ! xcrun simctl list devices | grep -q "$sim) (Booted)"; then
    xcrun simctl boot "$sim"; booted=1
    # Nothing may play out loud on this Mac (shared rule of the build machine).
    "${BB_MUTE_SIMS:-$(cd "$(dirname "$0")/.." && pwd)/mute_sims.sh}" > /dev/null 2>&1 || true
  fi
  xcrun simctl bootstatus "$sim" -b > /dev/null
  for flavor in normal admin; do
    config=Release; [ $flavor = admin ] && config=Admin
    xcrun simctl install "$sim" "$derived/Build/Products/$config-iphonesimulator/BARKBELL.app"
  done
  n="$(python3 "$RELEASE/flavor.py" get BARKBELL_BUNDLE_ID normal)"
  a="$(python3 "$RELEASE/flavor.py" get BARKBELL_BUNDLE_ID admin)"
  xcrun simctl get_app_container "$sim" "$n" > /dev/null && xcrun simctl get_app_container "$sim" "$a" > /dev/null \
    && ok "both installed: $n and $a" || bad "not both installed"
  pn="$(xcrun simctl launch --terminate-running-process "$sim" "$n" | awk '{print $NF}')"
  pa="$(xcrun simctl launch --terminate-running-process "$sim" "$a" | awk '{print $NF}')"
  sleep 6
  running="$(xcrun simctl spawn "$sim" launchctl list 2>/dev/null)"
  echo "$running" | grep -q "UIKitApplication:$n\[" && ok "normal app running (pid $pn)" || bad "normal app not running"
  echo "$running" | grep -q "UIKitApplication:$a\[" && ok "admin app running (pid $pa)" || bad "admin app not running"
  dn="$(xcrun simctl get_app_container "$sim" "$n" data)"; da="$(xcrun simctl get_app_container "$sim" "$a" data)"
  [ "$dn" != "$da" ] && ok "separate data containers" || bad "shared data container"
  xcrun simctl terminate "$sim" "$n" > /dev/null 2>&1 || true
  xcrun simctl terminate "$sim" "$a" > /dev/null 2>&1 || true
  [ $booted = 1 ] && [ "${BB_KEEP_SIM:-0}" != 1 ] && xcrun simctl shutdown "$sim" || true
fi

echo
[ $fail = 0 ] && echo "FLAVORS CLEAN" || { echo "FLAVORS FAILED"; exit 1; }
