#!/bin/bash
# Builds Luna and packs it into dist/release/Luna-<version>.dmg with a SHA-256 file.
#   --no-layout   skip the Finder window layout (for machines without a logged-in desktop)
set -euo pipefail

cd "$(dirname "$0")/.."
layout=true
case "${1:-}" in
    "") ;;
    --no-layout) layout=false ;;
    *) printf 'Usage: %s [--no-layout]\n' "$0" >&2; exit 2 ;;
esac

volume="Luna"
[[ ! -e "/Volumes/$volume" ]] || { printf 'A volume named %s is already mounted. Eject it first.\n' "$volume" >&2; exit 1; }

app="$(./scripts/build-app.sh | tail -1)"
plist="$app/Contents/Info.plist"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$plist")"
repository="$(/usr/libexec/PlistBuddy -c 'Print LunaReleaseRepository' "$plist" 2>/dev/null || true)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { printf 'Unexpected version: %s\n' "$version" >&2; exit 1; }
[[ -n "$repository" ]] || { printf 'The bundle has no LunaReleaseRepository.\n' >&2; exit 1; }
codesign --verify --deep --strict "$app"
# The binary must not carry the name of the account that built it.
if strings -a "$app/Contents/MacOS/Luna" | grep -E "/Users/[A-Za-z0-9._-]+/" >/dev/null; then
    printf 'The executable records a home folder path. Refusing to package it.\n' >&2
    exit 1
fi

work="$(mktemp -d /private/tmp/luna-package.XXXXXXXX)"
mounted=""
cleanup() {
    [[ -z "$mounted" ]] || hdiutil detach "$mounted" -force >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT

stage="$work/stage"
mkdir -p "$stage/.background"
ditto "$app" "$stage/Luna.app"
ln -s /Applications "$stage/Applications"
textutil -convert rtf packaging/how-to-open.html -output "$stage/How to Open Luna.rtf"
swift scripts/make-dmg-background.swift "$work/art"
cp "$work/art/background.png" "$stage/.background/background.png"

hdiutil create -quiet -volname "$volume" -srcfolder "$stage" -fs HFS+ -format UDRW -ov "$work/layout.dmg"
mounted="$(hdiutil attach -readwrite -noverify -noautoopen "$work/layout.dmg" | awk -F'\t' '/\/Volumes\//{print $NF}' | tail -1)"
[[ "$mounted" == "/Volumes/$volume" ]] || { printf 'Unexpected mount point: %s\n' "$mounted" >&2; exit 1; }

if $layout; then
    # Window content is 680 x 480. The title bar adds 28 points to the window.
    osascript <<'APPLESCRIPT'
tell application "Finder"
    tell disk "Luna"
        open
        delay 2
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {160, 120, 840, 628}
        delay 1
        set options to the icon view options of container window
        set arrangement of options to not arranged
        set icon size of options to 112
        set text size of options to 12
        set background picture of options to file ".background:background.png"
        delay 1
        set position of item "Luna.app" of container window to {170, 168}
        set position of item "Applications" of container window to {510, 168}
        set position of item "How to Open Luna.rtf" of container window to {585, 395}
        delay 1
        close
        open
        update without registering applications
        delay 3
        close
    end tell
end tell
APPLESCRIPT
fi
chmod -Rf go-w "$mounted" || true
sync
hdiutil detach "$mounted" -quiet
mounted=""

mkdir -p dist/release
image="dist/release/Luna-$version.dmg"
rm -f "$image" "$image.sha256"
hdiutil convert -quiet "$work/layout.dmg" -format UDZO -imagekey zlib-level=9 -o "$image"
(cd dist/release && shasum -a 256 "Luna-$version.dmg" > "Luna-$version.dmg.sha256")

# Open the finished image the way a person would and check what is inside.
hdiutil verify -quiet "$image"
check="$work/check"
mkdir "$check"
hdiutil attach -readonly -noverify -nobrowse -noautoopen -mountpoint "$check" "$image" >/dev/null
mounted="$check"
[[ -d "$check/Luna.app" && "$(readlink "$check/Applications")" == /Applications && -f "$check/How to Open Luna.rtf" ]] \
    || { printf 'The image is missing an item.\n' >&2; exit 1; }
codesign --verify --deep --strict "$check/Luna.app"
resources="$check/Luna.app/Contents/Resources"
for notice in LICENSE NOTICE.md THIRD_PARTY_NOTICES.md; do
    cmp "$notice" "$resources/$notice"
done
diff -qr LICENSES "$resources/LICENSES"
(cd "$resources/LICENSES" && shasum -a 256 -c SHA256SUMS >/dev/null)
# The tools inside the app must still match the pins in the source, and the app's own check must pass.
"$(swift build --configuration release --arch arm64 --show-bin-path)/luna-inspect" verify-helpers \
    "$check/Luna.app/Contents/Resources/Helpers" >/dev/null
[[ "$(shasum -a 256 < "$check/Luna.app/Contents/MacOS/Luna")" == "$(shasum -a 256 < "$app/Contents/MacOS/Luna")" ]] \
    || { printf 'The packaged executable differs from the build.\n' >&2; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$check/Luna.app/Contents/Info.plist")" == "$build" ]]
hdiutil detach "$check" -quiet
mounted=""

printf '%s\n' "$PWD/$image"
cat "$image.sha256"
