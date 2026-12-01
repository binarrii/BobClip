#!/bin/bash
# Builds the universal Release app with the commit and build time shown in Settings › About,
# and ad-hoc signs the embedded XPC service, event monitor helper, and app bundle inner-to-outer.
# Usage: Scripts/build-release.sh [derived-data-path]
# Prints the path of the built BobClip.app on success.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
derived_data="${1:-$root/build/ReleaseDerivedData}"
log="$derived_data/build-release.log"

commit=$(git -C "$root" rev-parse --short=7 HEAD)
# Mark builds of uncommitted changes, so About never claims a commit it doesn't match.
if [ -n "$(git -C "$root" status --porcelain)" ]; then
    commit="$commit-dirty"
fi
build_timestamp=$(date '+%Y-%m-%d %H:%M')

created_xcodeproj=0
cleanup() {
    if [ "$created_xcodeproj" -eq 1 ] && [ -d "$root/BobClip.xcodeproj" ]; then
        rm -rf "$root/BobClip.xcodeproj"
    fi
}
trap cleanup EXIT

if [ ! -d "$root/BobClip.xcodeproj" ]; then
    xcodegen generate --spec "$root/project.yml" --project "$root" >/dev/null
    created_xcodeproj=1
fi

mkdir -p "$derived_data"
if ! xcodebuild \
    -project "$root/BobClip.xcodeproj" \
    -scheme BobClip \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$derived_data" \
    ONLY_ACTIVE_ARCH=NO \
    ARCHS='arm64 x86_64' \
    ENABLE_TESTABILITY=NO \
    ENABLE_HARDENED_RUNTIME=NO \
    CODE_SIGNING_ALLOWED=NO \
    BOBCLIP_GIT_COMMIT="$commit" \
    BOBCLIP_BUILD_TIMESTAMP="$build_timestamp" \
    build > "$log" 2>&1; then
    tail -n 40 "$log" >&2
    printf 'Release build failed; full log: %s\n' "$log" >&2
    exit 1
fi

app_path="$derived_data/Build/Products/Release/BobClip.app"
info_plist="$app_path/Contents/Info.plist"
settings_app_path="$app_path/Contents/Helpers/BobClipSettings.app"
settings_info_plist="$settings_app_path/Contents/Info.plist"

if [ ! -d "$app_path" ] || [ ! -f "$info_plist" ]; then
    printf 'Expected app bundle not found at %s\n' "$app_path" >&2
    exit 1
fi

if [ ! -d "$settings_app_path" ] || [ ! -f "$settings_info_plist" ]; then
    printf 'Expected settings helper bundle not found at %s\n' "$settings_app_path" >&2
    exit 1
fi

for plist_file in "$info_plist" "$settings_info_plist"; do
    /usr/libexec/PlistBuddy -c "Set :BobClipGitCommit ${commit}" "$plist_file" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :BobClipGitCommit string ${commit}" "$plist_file"
    /usr/libexec/PlistBuddy -c "Set :BobClipBuildTimestamp ${build_timestamp}" "$plist_file" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :BobClipBuildTimestamp string ${build_timestamp}" "$plist_file"
done

xattr -cr "$app_path"

# Sign inner-to-outer with ad-hoc identity and entitlements.
codesign --force --sign - \
    --entitlements "$root/Resources/BobClipScriptRunner.entitlements" \
    "$app_path/Contents/XPCServices/BobClipScriptRunner.xpc"

codesign --force --sign - \
    --identifier com.bobclip.app.event-monitor \
    "$app_path/Contents/MacOS/Helper/BobClipEventMonitor"

codesign --force --sign - \
    "$settings_app_path"

codesign --force --sign - \
    --entitlements "$root/Resources/BobClip.entitlements" \
    "$app_path"

codesign --verify --deep --strict "$app_path"

printf '%s\n' "$app_path"
