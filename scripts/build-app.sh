#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
# ICON chooses the 1024 pixel source image. SIGN_IDENTITY selects a Developer ID for distribution.
# LUNA_BUNDLE_HELPERS=0 leaves the preparation tools out (see below).
icon="${ICON:-Assets/LunaMoon.png}"
identity="${SIGN_IDENTITY:--}"
[[ -f "$icon" ]] || { printf 'Icon not found: %s\n' "$icon" >&2; exit 1; }
# The bundle takes its name from Info.plist, so differently named builds never overwrite each other.
name="$(/usr/libexec/PlistBuddy -c 'Print CFBundleName' Sources/LunaApp/Info.plist)"
[[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9\ ]*$ ]]
swift build --configuration release --arch arm64 --product Luna
bin_dir="$(swift build --configuration release --arch arm64 --show-bin-path)"

stage="$(mktemp -d "$PWD/.build/luna-stage.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
iconset="$stage/Luna.iconset"
app="$stage/$name.app"
mkdir -p "$iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$icon" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$app/Contents/Resources/Luna.icns" "$iconset"
install -m 755 "$bin_dir/Luna" "$app/Contents/MacOS/Luna"
# Debug symbol entries record build folders, which include the account name.
strip -S "$app/Contents/MacOS/Luna"
install -m 644 Sources/LunaApp/Info.plist "$app/Contents/Info.plist"
# The two preparation tools ship inside the app, so a new install needs no download. They come from their
# official releases and must match the SHA-256 values pinned in the source. LUNA_BUNDLE_HELPERS=0 skips
# this for a quick development build; Luna then downloads them on first use instead.
if [[ "${LUNA_BUNDLE_HELPERS:-1}" != 0 ]]; then
    swift build --configuration release --arch arm64 --product luna-inspect >&2
    inspect="$bin_dir/luna-inspect"
    cache="$PWD/.build/helpers-cache"
    "$inspect" fetch-helpers "$cache" >&2
    mkdir -p "$app/Contents/Resources/Helpers"
    for tool in ipatool unfairplay; do
        install -m 755 "$cache/$tool" "$app/Contents/Resources/Helpers/$tool"
        install -m 644 "$cache/$tool-LICENSE.txt" "$app/Contents/Resources/Helpers/$tool-LICENSE.txt"
    done
    "$inspect" verify-helpers "$app/Contents/Resources/Helpers" >&2
fi
if [[ -n "${LUNA_RELEASE_REPOSITORY:-}" ]]; then
    if [[ ! "$LUNA_RELEASE_REPOSITORY" =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]]; then
        printf 'LUNA_RELEASE_REPOSITORY must be a GitHub owner/repository slug.\n' >&2
        exit 1
    fi
    plutil -replace LunaReleaseRepository -string "$LUNA_RELEASE_REPOSITORY" "$app/Contents/Info.plist"
fi
for notice in LICENSE NOTICE.md THIRD_PARTY_NOTICES.md; do
    install -m 644 "$notice" "$app/Contents/Resources/$notice"
done
(cd LICENSES && shasum -a 256 -c SHA256SUMS >/dev/null)
cp -R LICENSES "$app/Contents/Resources/LICENSES"
if [[ "$identity" == - ]]; then
    codesign --sign - --timestamp=none "$app"
else
    codesign --sign "$identity" --options runtime --timestamp "$app"
fi
codesign --verify --strict "$app"

bundle="$PWD/.build/$name.app"
if [[ -e "$bundle" || -L "$bundle" ]]; then
    expected="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")"
    if [[ -L "$bundle" || "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Contents/Info.plist")" != "$expected" ]]; then
        printf 'Unexpected bundle at %s\n' "$bundle" >&2
        exit 1
    fi
    mv "$bundle" "$stage/previous.app"
fi
if ! mv "$app" "$bundle"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$bundle"; fi
    exit 1
fi
printf '%s\n' "$bundle"
