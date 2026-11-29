#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Archive the normal app (with its embedded Apple Watch app and widgets), sign it for distribution and upload it to
# App Store Connect, where it becomes a TestFlight build. A TestFlight build installs on the iPhone and the paired
# watch like an App Store app: no Developer Mode and no pairing of the watch with Xcode.
#   ios/tools/release/upload_testflight.sh [--dry-run | --archive-only]
#     --dry-run       check what can be checked locally and print the exact commands; nothing is built, signed or
#                     sent to Apple
#     --archive-only  archive and sign, stop before the upload (to see that distribution signing works)
# Only the normal flavour goes to TestFlight; the admin app stays a development install (install_device.sh admin).
# Before the first upload the app's record has to exist in App Store Connect with the normal flavour's bundle id (the
# script prints it), and Xcode has to be signed in to the developer account: see FOUNDER_TESTFLIGHT.md.
# The build number (CFBundleVersion) is the upload's date and time, the same for the app, the watch app and the
# extensions, so every upload is new and they always match.
set -euo pipefail
source "$(dirname "$0")/common.sh"

archive_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --archive-only) archive_only=1; shift ;;
    *) stop "未知参数：$1（用法：upload_testflight.sh [--dry-run | --archive-only]）" ;;
  esac
done
flavor_setup normal
need_xcode
if [ "$DRY_RUN" = 1 ]; then
  [ -f "$IOS/Local.xcconfig" ] && grep -Eq '^[[:space:]]*BARKBELL_DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}' "$IOS/Local.xcconfig" \
    && say "Team: ios/Local.xcconfig 已填写" || say "Team: ios/Local.xcconfig 未填写（真跑时会停在这里）"
else
  need_team
fi

out="$IOS/build/testflight"
archive="$out/BARKBELL.xcarchive"
mkdir -p "$out"
build="$(date +%Y%m%d.%H%M)"
commit="$(git_commit)"
version="$(sed -nE "s/^[[:space:]]*MARKETING_VERSION:[[:space:]]*['\"]?([0-9.]+)['\"]?[[:space:]]*$/\1/p" "$IOS/project.yml" | sort -u | tr '\n' ' ' | sed 's/ $//')"
case "$version" in
  *" "*) stop "project.yml 里各个 target 的 MARKETING_VERSION 不一致（${version}）。手机 App、手表 App 和小组件的版本号必须相同，否则苹果会拒收。" ;;
esac
say "版本 ${version}，构建号 ${build}，提交 ${commit}"
say "包名：${BUNDLE_ID}（App Store Connect 里要先有这个 App 的记录），手表：${WATCH_ID}"

# The tree being uploaded is the tree that was tested: refuse a dirty checkout of the code.
if [ -n "$(git -C "$ROOT" status --porcelain -- ios 2>/dev/null | grep -v '^??' || true)" ]; then
  [ "$DRY_RUN" = 1 ] && say "注意：ios/ 下有未提交的改动（真跑时会停在这里）。" \
    || stop "ios/ 下有未提交的改动。先提交（或让 Claude 处理），上传的包才对得上某一个提交。"
fi

run xcodegen generate --spec "$IOS/project.yml" --project "$IOS" --quiet

# 1. Archive, signed automatically (the team comes from ios/Local.xcconfig through the project's settings).
log="$out/archive.log"
archive_cmd=(xcodebuild -project "$IOS/BARKBELL.xcodeproj" -scheme "$SCHEME" -configuration "$CONFIG"
  -destination 'generic/platform=iOS' -derivedDataPath "$out/DerivedData" -archivePath "$archive"
  -allowProvisioningUpdates "BARKBELL_GIT_COMMIT=$commit" "CURRENT_PROJECT_VERSION=$build" archive)
if [ "$DRY_RUN" = 1 ]; then
  run "${archive_cmd[@]}"
else
  say "归档，日志：${log}（约 5–10 分钟）"
  "${archive_cmd[@]}" > "$log" 2>&1 || explain_failure "$log"
fi

# 2. Export for App Store Connect. `destination` upload sends it; export keeps the .ipa here. The voice packs are
# On-Demand Resources: the App Store hosts them, so they are not embedded (unlike package.sh's development .ipa).
options="$out/ExportOptions.plist"
destination=upload
[ "$archive_only" = 1 ] && destination=export
if [ "$DRY_RUN" = 1 ]; then
  say "+ (write $options: method app-store-connect, destination $destination, signingStyle automatic, teamID from ios/Local.xcconfig)"
else
  cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>$destination</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$(team_id)</string>
<key>uploadSymbols</key><true/>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>testFlightInternalTestingOnly</key><false/>
</dict></plist>
PLIST
fi
log="$out/export.log"
export_cmd=(xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" -exportOptionsPlist "$options"
  -allowProvisioningUpdates)
if [ "$DRY_RUN" = 1 ]; then
  run "${export_cmd[@]}"
  say ""
  say "空跑结束：没有构建、没有签名、没有联系苹果。"
  exit 0
fi
if [ "$archive_only" = 1 ]; then
  say "导出（不上传），日志：$log"
else
  say "签名并上传到 App Store Connect，日志：${log}（约 5–15 分钟，取决于网速）"
fi
if ! "${export_cmd[@]}" > "$log" 2>&1; then
  say ""
  say "导出或上传失败。完整日志：$log"
  if grep -Eqi 'No suitable application records were found|Unable to find an app|could not find the app|no app record' "$log"; then
    stop "App Store Connect 里还没有包名为 ${BUNDLE_ID} 的 App。先按 FOUNDER_TESTFLIGHT.md 第 1 步新建，再运行一次。"
  fi
  if grep -Eqi 'No Accounts|not signed in|session has expired|Failed to authenticate|No account for team|requires a development team' "$log"; then
    stop "Xcode 没有登录开发者账号，或登录过期：Xcode → Settings… → Accounts 重新登录，再运行一次。"
  fi
  if grep -Eqi 'agreement|Program License|contract' "$log"; then
    stop "开发者账号有协议没签：登录 developer.apple.com 和 appstoreconnect.apple.com，按页面顶部的提示同意最新协议，再运行一次。"
  fi
  if grep -Eqi 'bundle version .* (must be higher|has already been used)|Redundant Binary Upload' "$log"; then
    stop "这个构建号已经传过了。等一分钟再运行一次（构建号按分钟取）。"
  fi
  grep -Ei 'error|Validation failed|ITMS-[0-9]+' "$log" | sort -u | head -14 >&2
  stop "未识别的错误，见上面几行和日志；把这几行发给 Claude。"
fi

if [ "$archive_only" = 1 ]; then
  say "完成：已签名的包在 $out/export（没有上传）。"
  exit 0
fi
say ""
say "完成：版本 ${version}（${build}）已上传。"
say "接下来：苹果要处理 10–30 分钟，处理完会发邮件。然后按 FOUNDER_TESTFLIGHT.md 第 3 步，在 TestFlight 里把这个构建给自己装上。"
