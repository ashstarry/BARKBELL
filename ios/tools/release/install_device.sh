#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# TASK-019: build one flavour for the connected iPhone with automatic signing and install it (the watch app comes with it).
#   ios/tools/release/install_device.sh normal|admin [--dry-run] [--no-watch] [--device <id>]
#     --no-watch the phone app alone, without the embedded Apple Watch app (for when no watch can be registered with
#                the developer account yet: its signing needs one). Install again without the flag to add the watch.
#     normal  the app as a user gets it (scheme BARKBELL, Release)
#     admin   the admin ("cheat") app, next to it (scheme BARKBELL-Admin, configuration Admin)
#     --dry-run  check what can be checked locally and print the exact commands; nothing is built, signed or sent to Apple
# Automatic signing (-allowProvisioningUpdates) registers the App IDs, App Groups and the device in the developer
# account of the team in ios/Local.xcconfig — see FOUNDER_INSTALL.md for the list.
set -euo pipefail
source "$(dirname "$0")/common.sh"

flavor="${1:-}"; shift || true
device=""; NO_WATCH=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --no-watch) NO_WATCH=1; shift ;;
    --device) device="$2"; shift 2 ;;
    *) stop "未知参数：$1" ;;
  esac
done
flavor_setup "$flavor"
need_xcode
if [ "$DRY_RUN" = 1 ]; then
  [ -f "$IOS/Local.xcconfig" ] && grep -Eq '^[[:space:]]*BARKBELL_DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}' "$IOS/Local.xcconfig" \
    && say "Team: ios/Local.xcconfig 已填写" || say "Team: ios/Local.xcconfig 未填写（真跑时会停在这里）"
else
  need_team
fi

out="$IOS/build/device/$FLAVOR"
mkdir -p "$out"

# 1. The phone: connected, trusted (paired), Developer Mode on.
if [ -z "$device" ]; then
  devices="$out/devices.json"
  if ! xcrun devicectl list devices --json-output "$devices" > "$out/devicectl.log" 2>&1; then
    [ "$DRY_RUN" = 1 ] || stop "devicectl 无法列出设备（见 $out/devicectl.log）。用数据线连上 iPhone 再试。"
  fi
  verdict="$(python3 - "$devices" <<'PY' 2>/dev/null || echo "none"
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    print("none"); sys.exit()
phones = [d for d in data.get("result", {}).get("devices", [])
          if d.get("hardwareProperties", {}).get("platform") == "iOS"
          and d.get("hardwareProperties", {}).get("reality") == "physical"
          and d.get("hardwareProperties", {}).get("deviceType") == "iPhone"]
def state(d):
    c = d.get("connectionProperties", {})
    if c.get("pairingState") != "paired": return "untrusted"
    if d.get("deviceProperties", {}).get("developerModeStatus") == "disabled": return "devmode"
    return "ok"
ready = [d for d in phones if state(d) == "ok"]
if ready:
    d = ready[0]
    udid = d.get("hardwareProperties", {}).get("udid") or d["identifier"]
    print("ok", udid, d.get("deviceProperties", {}).get("name", "iPhone").replace(" ", "_"))
elif phones:
    print(state(phones[0]))
else:
    print("none")
PY
)"
  case "$verdict" in
    ok\ *) set -- $verdict; device="$2"; say "iPhone: ${3//_/ }" ;;
    untrusted) stop "iPhone 连上了但还没信任这台 Mac：解锁手机，在弹出的「要信任此电脑吗？」点信任并输入密码。" ;;
    devmode) stop "手机的开发者模式没打开：iPhone 设置 → 隐私与安全性 → 开发者模式 → 打开，重启后确认。（列表里看不到这一项时，先用 Xcode 连一次手机。）" ;;
    *)
      if [ "$DRY_RUN" = 1 ]; then device="<iPhone-id>"; say "iPhone: 没有连接（dry run 用占位符）"
      else stop "没找到连接的 iPhone。用数据线连上，解锁，再运行一次。"; fi ;;
  esac
fi

# 2. Build and sign for that phone (the watch app and both widget extensions are embedded).
# The coaches' full voice packs go inside the app (EMBED_ASSET_PACKS_IN_PRODUCT_BUNDLE): a build installed this way
# has no App Store to download them from. About 136 MB more than the store build.
ensure_admin_icons
spec="$IOS/project.yml"
if [ "$NO_WATCH" = 1 ]; then
  # The same project without the watch app embedded in the phone app. The usual project is generated again when the
  # script ends, however it ends.
  mkdir -p "$out"
  spec="$out/project-nowatch.yml"
  python3 - "$IOS/project.yml" "$spec" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
embedded = "      - target: BarkbellWatch\n        embed: true\n"
if text.count(embedded) != 1:
    raise SystemExit("project.yml: the embedded watch app was not found where expected")
open(sys.argv[2], "w", encoding="utf-8").write(text.replace(embedded, ""))
PY
  trap 'xcodegen generate --spec "$IOS/project.yml" --project "$IOS" --quiet > /dev/null 2>&1 || true' EXIT
  say "不带手表 App（--no-watch）：只装手机上的部分。"
fi
run xcodegen generate --spec "$spec" --project "$IOS" --project-root "$IOS" --quiet
log="$out/build.log"
say "构建 ${FLAVOR}（$SCHEME / ${CONFIG}），日志：$log"
if [ "$DRY_RUN" = 1 ]; then
  run xcodebuild -project "$IOS/BARKBELL.xcodeproj" -scheme "$SCHEME" -configuration "$CONFIG" \
    -destination "id=$device" -derivedDataPath "$out/DerivedData" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    BARKBELL_GIT_COMMIT="$(git_commit)" EMBED_ASSET_PACKS_IN_PRODUCT_BUNDLE=YES build
else
  printf '+ xcodebuild … -allowProvisioningUpdates -allowProvisioningDeviceRegistration build > %s\n' "$log"
  xcodebuild -project "$IOS/BARKBELL.xcodeproj" -scheme "$SCHEME" -configuration "$CONFIG" \
    -destination "id=$device" -derivedDataPath "$out/DerivedData" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    BARKBELL_GIT_COMMIT="$(git_commit)" EMBED_ASSET_PACKS_IN_PRODUCT_BUNDLE=YES build > "$log" 2>&1 || explain_failure "$log"
fi
app="$out/DerivedData/Build/Products/$CONFIG-iphoneos/BARKBELL.app"

# 3. Install and open it.
if [ "$DRY_RUN" = 1 ]; then
  run xcrun devicectl device install app --device "$device" "$app"
  run xcrun devicectl device process launch --device "$device" "$BUNDLE_ID"
else
  say "安装到 iPhone…"
  xcrun devicectl device install app --device "$device" "$app" > "$out/install.log" 2>&1 || {
    grep -Ei 'error|Developer Mode|trust|locked' "$out/install.log" | head -6 >&2
    grep -qi 'Developer Mode' "$out/install.log" && stop "手机的开发者模式没打开（设置 → 隐私与安全性 → 开发者模式）。"
    grep -qi 'locked' "$out/install.log" && stop "手机锁着。解锁后再试。"
    stop "安装失败，见 $out/install.log。"
  }
  xcrun devicectl device process launch --device "$device" "$BUNDLE_ID" > /dev/null 2>&1 || true
fi

name="BARKBELL"; [ "$FLAVOR" = admin ] && name="BB ADMIN"
say ""
say "完成：「${name}」（${BUNDLE_ID}）已装到 iPhone。"
if [ "$NO_WATCH" = 1 ]; then
  say "这次没有带手表 App。手表能连上 Mac 之后，去掉 --no-watch 再装一次即可，手机上的数据不受影响。"
  exit 0
fi
say "手表：配对的 Apple Watch 开着「自动安装 App」时，手表 App（${WATCH_ID}）会自己装上，等一两分钟；"
say "      否则打开 iPhone 上的 Watch App → 我的手表 → 往下找到「${name}」→ 安装。"
say "      手表也要打开开发者模式：手表 设置 → 隐私与安全性 → 开发者模式。"
