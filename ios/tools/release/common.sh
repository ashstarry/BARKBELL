#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# TASK-019: shared by install_device.sh and package.sh. Sourced, not run.
#   flavor_setup <normal|admin>   sets FLAVOR SCHEME CONFIG BUNDLE_ID WATCH_ID and checks the flavour name
#   need_team                     stops unless ios/Local.xcconfig names a development team (never prints it)
#   git_commit                    the checkout's short commit (read-only), or "unknown"
#   ensure_admin_icons            draws the admin icons when they are missing (git-ignored art)
#   run                           prints a command; runs it unless DRY_RUN=1

IOS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT="$(cd "$IOS/.." && pwd)"
RELEASE="$IOS/tools/release"
DRY_RUN=${DRY_RUN:-0}

say() { printf '%s\n' "$*"; }
stop() { printf '\n停止：%s\n' "$*" >&2; exit 1; }

run() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  [ "$DRY_RUN" = 1 ] || "$@"
}

flavor_setup() {
  FLAVOR="$1"
  case "$FLAVOR" in
    normal) SCHEME=BARKBELL; CONFIG=Release ;;
    admin) SCHEME=BARKBELL-Admin; CONFIG=Admin ;;
    *) stop "用法：$(basename "$0") normal|admin [--dry-run]（正常版或作弊版）" ;;
  esac
  BUNDLE_ID="$(python3 "$RELEASE/flavor.py" get BARKBELL_BUNDLE_ID "$FLAVOR")"
  WATCH_ID="$(python3 "$RELEASE/flavor.py" get BARKBELL_WATCH_BUNDLE_ID "$FLAVOR")"
}

need_team() {
  local file="$IOS/Local.xcconfig"
  [ -f "$file" ] || stop "缺少 ios/Local.xcconfig。复制 ios/Local.xcconfig.example 为 ios/Local.xcconfig，填上 BARKBELL_DEVELOPMENT_TEAM（开发者账号的 Team ID，10 位）。"
  grep -Eq '^[[:space:]]*BARKBELL_DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}[[:space:]]*$' "$file" \
    || stop "ios/Local.xcconfig 里的 BARKBELL_DEVELOPMENT_TEAM 是空的或格式不对（应为 10 位 Team ID，见 developer.apple.com → Membership）。"
}

team_id() {
  sed -nE 's/^[[:space:]]*BARKBELL_DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*([A-Z0-9]{10})[[:space:]]*$/\1/p' "$IOS/Local.xcconfig" | head -1
}

git_commit() {
  git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown
}

need_xcode() {
  local developer
  developer="$(xcode-select -p 2>/dev/null)" || stop "找不到 Xcode。请从 App Store 安装 Xcode 并打开一次。"
  case "$developer" in
    *CommandLineTools*) stop "xcode-select 指向 CommandLineTools。请运行：sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" ;;
  esac
  command -v xcodegen > /dev/null || stop "缺少 xcodegen（brew install xcodegen）。"
}

ensure_admin_icons() {
  [ "$FLAVOR" = admin ] || return 0
  local phone="$IOS/App/Admin/AdminIcon.xcassets/AppIconAdmin.appiconset/AppIconAdmin.png"
  local watch="$IOS/App/Admin/WatchAdminIcon.xcassets/AppIconAdmin.appiconset/AppIconAdmin.png"
  [ -f "$phone" ] && [ -f "$watch" ] && return 0
  run /opt/homebrew/bin/uv run --offline --with pillow python3 "$RELEASE/admin_icon.py"
}

# Explain an xcodebuild failure in plain words (the log stays in the build folder).
explain_failure() {
  local log="$1"
  say ""
  say "构建或签名失败。完整日志：$log"
  if grep -Eqi 'No Accounts|No account for team|not signed in|requires a development team|Your session has expired|There are no accounts registered' "$log"; then
    stop "Xcode 没有登录这个开发者团队。打开 Xcode → Settings… → Accounts，用开发者 Apple ID 登录，然后再运行一次。"
  fi
  if grep -Eqi 'Developer Mode' "$log"; then
    stop "手机的开发者模式没打开：iPhone 设置 → 隐私与安全性 → 开发者模式 → 打开，按提示重启并确认。"
  fi
  if grep -Eqi "doesn't support the .* capability|doesn't include the .* entitlement|Failed to register bundle identifier|is not available|Automatic signing is unable|Provisioning profile .* doesn't|App Group|capabilit" "$log"; then
    grep -Ei "error:" "$log" | sort -u | head -8 >&2
    stop "开发者账号里无法开通某个功能（App ID / App Group / HealthKit）。上面几行写了是哪一个；见 FOUNDER_INSTALL.md「失败时怎么办」。"
  fi
  if grep -Eqi 'device is locked|passcode' "$log"; then
    stop "手机锁着。解锁 iPhone，保持亮屏，再运行一次。"
  fi
  grep -E "error:" "$log" | sort -u | head -12 >&2
  stop "未识别的错误，见上面几行和日志。"
}
