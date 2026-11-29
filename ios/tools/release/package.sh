#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# TASK-019: an archive and a development-signed .ipa of one flavour, under ios/build/packages/<flavour>/.
#   ios/tools/release/package.sh normal|admin [--dry-run | --unsigned]
#     --dry-run   print the exact commands; nothing is built, signed or sent to Apple
#     --unsigned  build the device archive without signing (proves it compiles for iPhone; no .ipa, no Apple contact)
# Signing is automatic (-allowProvisioningUpdates) with the team in ios/Local.xcconfig, like install_device.sh. A
# development .ipa installs only on iPhones registered in that team (install_device.sh registers the connected one).
set -euo pipefail
source "$(dirname "$0")/common.sh"

flavor="${1:-}"; shift || true
unsigned=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --unsigned) unsigned=1; shift ;;
    *) stop "未知参数：$1" ;;
  esac
done
flavor_setup "$flavor"
need_xcode
[ "$DRY_RUN" = 1 ] || [ "$unsigned" = 1 ] || need_team

out="$IOS/build/packages/$FLAVOR"
archive="$out/BARKBELL-$FLAVOR.xcarchive"
mkdir -p "$out"
ensure_admin_icons
run xcodegen generate --spec "$IOS/project.yml" --project "$IOS" --quiet
commit="$(git_commit)"

if [ "$unsigned" = 1 ]; then
  log="$out/archive-unsigned.log"
  say "无签名归档 ${FLAVOR}，日志：$log"
  printf '+ xcodebuild archive … CODE_SIGNING_ALLOWED=NO > %s\n' "$log"
  [ "$DRY_RUN" = 1 ] && exit 0
  xcodebuild -project "$IOS/BARKBELL.xcodeproj" -scheme "$SCHEME" -configuration "$CONFIG" \
    -destination 'generic/platform=iOS' -derivedDataPath "$out/DerivedData" -archivePath "$archive" \
    CODE_SIGNING_ALLOWED=NO BARKBELL_GIT_COMMIT="$commit" archive > "$log" 2>&1 \
    || { grep -E 'error:' "$log" | sort -u | head -12 >&2; stop "无签名归档失败，见 ${log}。"; }
  say "完成：${archive}（未签名，不能安装；只证明能为 iPhone 编译）。"
  exit 0
fi

# 1. Archive (automatic signing).
log="$out/archive.log"
if [ "$DRY_RUN" = 1 ]; then
  run xcodebuild -project "$IOS/BARKBELL.xcodeproj" -scheme "$SCHEME" -configuration "$CONFIG" \
    -destination 'generic/platform=iOS' -derivedDataPath "$out/DerivedData" -archivePath "$archive" \
    -allowProvisioningUpdates BARKBELL_GIT_COMMIT="$commit" archive
else
  say "归档 ${FLAVOR}，日志：$log"
  xcodebuild -project "$IOS/BARKBELL.xcodeproj" -scheme "$SCHEME" -configuration "$CONFIG" \
    -destination 'generic/platform=iOS' -derivedDataPath "$out/DerivedData" -archivePath "$archive" \
    -allowProvisioningUpdates BARKBELL_GIT_COMMIT="$commit" archive > "$log" 2>&1 || explain_failure "$log"
fi

# The coaches' full voice packs are On-Demand Resources. An archive cannot embed them at build time (Xcode puts an
# archive's asset packs beside the app), so the export does: embedOnDemandResourcesAssetPacksInBundle. A package
# installed by hand has no App Store to download them from.
# 2. Export a development-signed .ipa. The options file names the team; it stays in the git-ignored build folder.
options="$out/ExportOptions.plist"
if [ "$DRY_RUN" = 1 ]; then
  say "+ (write $options: method debugging, signingStyle automatic, teamID from ios/Local.xcconfig)"
else
  cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>debugging</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$(team_id)</string>
<key>compileBitcode</key><false/>
<key>stripSwiftSymbols</key><true/>
<key>embedOnDemandResourcesAssetPacksInBundle</key><true/>
</dict></plist>
PLIST
fi
log="$out/export.log"
if [ "$DRY_RUN" = 1 ]; then
  run xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out" -exportOptionsPlist "$options" \
    -allowProvisioningUpdates
else
  say "导出 .ipa，日志：$log"
  xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out" -exportOptionsPlist "$options" \
    -allowProvisioningUpdates > "$log" 2>&1 || explain_failure "$log"
  ipa="$(ls "$out"/*.ipa 2>/dev/null | head -1)"
  [ -n "$ipa" ] || stop "导出没有生成 .ipa，见 ${log}。"
  final="$out/BARKBELL-$FLAVOR.ipa"
  [ "$ipa" = "$final" ] || mv -f "$ipa" "$final"
  say "完成：$final"
  say "安装：xcrun devicectl device install app --device <iPhone> \"$final\"，或拖进 Finder 里手机的窗口。"
fi
