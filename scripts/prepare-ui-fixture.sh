#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
welcome=false
appearance=Light
recovery=false
update=false
progress=false
enrollment_failure=false
install_result=""
captures=false
for argument in "$@"; do
    case "$argument" in
        --welcome) welcome=true ;;
        --dark) appearance=Dark ;;
        --recovery) recovery=true ;;
        --update) update=true ;;
        --progress) progress=true ;;
        --enrollment-failure) enrollment_failure=true ;;
        --launch-problem) install_result=launchProblem ;;
        --needs-icloud) install_result=needsICloud ;;
        --needs-newer-macos) install_result=needsNewerMacOS ;;
        --captures) captures=true ;;
        *) printf 'Usage: %s [--welcome] [--dark] [--recovery] [--update] [--progress] [--enrollment-failure] [--launch-problem] [--needs-icloud] [--needs-newer-macos] [--captures]\n' "$0" >&2; exit 2 ;;
    esac
done
swift build --configuration debug --arch arm64 --product Luna >&2
bin_dir="$(swift build --configuration debug --arch arm64 --show-bin-path)"
fixture="$(mktemp -d /private/tmp/luna-ui.XXXXXXXX)"
nonce="${fixture##*.}"
luna="$fixture/Luna QA.app"
mkdir -p "$luna/Contents/MacOS" "$luna/Contents/Resources" "$fixture/Applications" \
    "$fixture/Staged" "$fixture/Evidence" "$fixture/Support/Preparation/Operations"
install -m 755 "$bin_dir/Luna" "$luna/Contents/MacOS/Luna"
install -m 644 Sources/LunaApp/Info.plist "$luna/Contents/Info.plist"
plist=/usr/libexec/PlistBuddy
"$plist" -c "Set CFBundleIdentifier app.luna.local.ui-fixture.$nonce" -c 'Set CFBundleName Luna QA' "$luna/Contents/Info.plist"
plutil -insert LunaFixtureWelcome -bool "$welcome" "$luna/Contents/Info.plist"
plutil -insert LunaFixtureAppearance -string "$appearance" "$luna/Contents/Info.plist"
plutil -insert LunaFixtureUpdate -bool "$update" "$luna/Contents/Info.plist"
plutil -insert LunaFixtureProgress -bool "$progress" "$luna/Contents/Info.plist"
plutil -insert LunaFixtureCaptures -bool "$captures" "$luna/Contents/Info.plist"
if [[ -n "$install_result" ]]; then
    plutil -insert LunaFixtureInstallResult -string "$install_result" "$luna/Contents/Info.plist"
fi
if [[ "$enrollment_failure" == true ]]; then
    plutil -insert LunaFixtureEnrollment -string notEnrolled "$luna/Contents/Info.plist"
    plutil -insert LunaFixtureAccount -string signedIn "$luna/Contents/Info.plist"
fi
iconset="$fixture/Luna.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/LunaMoon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/LunaMoon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$luna/Contents/Resources/Luna.icns" "$iconset"
codesign --force --sign - --timestamp=none "$luna"
codesign --verify --deep --strict "$luna"

swiftc -parse-as-library -target arm64-apple-macosx14.0 Tests/UIFixtures/Receiver.swift -o "$fixture/Receiver"
make_receiver() {
    local bundle="$1" role="$2" name="$3" id="$4" version="$5"
    mkdir -p "$bundle/Contents/MacOS"
    install -m 755 "$fixture/Receiver" "$bundle/Contents/MacOS/Receiver"
    local info="$bundle/Contents/Info.plist"
    plutil -create xml1 "$info"
    plutil -insert CFBundleIdentifier -string "app.luna.local.fixture.$role.$id.$nonce" "$info"
    plutil -insert CFBundleName -string "$name" "$info"
    plutil -insert CFBundlePackageType -string APPL "$info"
    plutil -insert CFBundleExecutable -string Receiver "$info"
    plutil -insert CFBundleShortVersionString -string "$version" "$info"
    plutil -insert CFBundleVersion -string 1 "$info"
    plutil -insert LSBackgroundOnly -bool YES "$info"
    plutil -insert LunaFixtureRole -string "$role" "$info"
    plutil -insert LunaEvidenceFolder -string "$fixture/Evidence" "$info"
    if [[ "$role" == open ]]; then plutil -insert LSRequiresIPhoneOS -bool YES "$info"; fi
    codesign --force --sign - --timestamp=none "$bundle"
    codesign --verify --strict "$bundle"
}
make_receiver "$fixture/Applications/Aster Notes.app" open "Aster Notes" aster 1.2.0
make_receiver "$fixture/Applications/Field Atlas.app" open "Field Atlas" field 2.0.0
make_receiver "$fixture/Applications/Orbit Tasks.app" open "Orbit Tasks" orbit 3.2.0
make_receiver "$fixture/Applications/Stillwater Reader.app" open "Stillwater Reader" stillwater 1.5.0
make_receiver "$fixture/Staged/Studio Sketch.app" open "Studio Sketch" sketch 1.0.0
make_receiver "$fixture/Luna Handoff Fixture.app" handoff "Luna Handoff Fixture" store 1.0.0

python3 - "$fixture" "$nonce" "$recovery" <<'PY'
import datetime
import json
import pathlib
import sys
import uuid

fixture = pathlib.Path(sys.argv[1])
suffix = sys.argv[2]
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
support = fixture / "Support"
operations = support / "Preparation" / "Operations"

def write(path, value):
    path.write_text(json.dumps(value), encoding="utf-8")
    path.chmod(0o600)

field = f"app.luna.local.fixture.open.field.{suffix}"
write(support / "updates.json", {
    "checkedAt": now, "storefront": "us", "checked": 4, "unknown": 0,
    "updates": [{"bundleID": field, "appID": 101, "name": "Field Atlas", "installedVersion": "2.0.0",
                 "listedVersion": "2.1.0", "storefront": "us", "guidance": "appStore", "supportsBatch": True}],
})
write(support / "compatibility-notes.json", {field.lower(): "Maps and keyboard shortcuts checked in the sample build."})
for name, source, stage, outcome in (
    ("Field Atlas", "appleDownload", "confirmed", "installation confirmed"),
    ("Selected IPA", "authorizedIPA", "stopped before installation", "cancelled"),
    ("Aster Notes", "appleDownload", "stopped before installation", "failed"),
):
    identifier = str(uuid.uuid4()).upper()
    record = dict(id=identifier, type="install", bundleID="", name=name, expectedVersion="", expectedBuild="",
                  stage=stage, verification="pending", cleanup="temporary files removed", recovery="not needed",
                  outcome=outcome, source=source, startedAt=now, finishedAt=now)
    if outcome == "failed":
        record["explanation"] = "The connection timed out. Check your connection and start again."
    write(operations / (identifier + ".json"), record)
if sys.argv[3] == "true":
    # A replacement that was never confirmed, with its previous copy still on disk.
    identifier = str(uuid.uuid4()).upper()
    applications = fixture / "Applications"
    backup = applications / f".luna-old-{identifier}-Stillwater Reader.app"
    backup.mkdir()
    write(operations / (identifier + ".json"), dict(
        id=identifier, type="replacement", bundleID=f"app.luna.local.fixture.open.stillwater.{suffix}", name="Stillwater Reader", expectedVersion="1.6.0",
        expectedBuild="1", destination=str(applications / "Stillwater Reader.app"), backup=str(backup),
        stage="replacement placed", verification="pending", cleanup="pending", recovery="previous copy retained",
        outcome="confirmation pending", source="appleDownload", startedAt=now, finishedAt=now))
PY
printf '%s\n' "$fixture"
