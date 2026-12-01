#!/bin/bash
set -euo pipefail

[[ $# -le 1 ]] || { printf 'Usage: %s [staged source directory]\n' "$0" >&2; exit 2; }
if [[ $# -eq 1 ]]; then
    cd "$1"
    mode=staged
else
    cd "$(dirname "$0")/.."
    mode=tracked
fi
python3 - "$mode" <<'PY'
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(".")
if sys.argv[1] == "tracked":
    names = subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0")
    files = [root / name for name in names if name]
else:
    files = sorted(path for path in root.rglob("*") if path.is_file() or path.is_symlink())

private_names = {
    "enrollment.snapshot", "models", "history.json", "installs.json", "compatibility-notes.json", "updates.json",
}
private_extensions = {".ipa", ".sinf", ".fpauth", ".p8", ".p12", ".mobileprovision", ".bin", ".app"}
secrets = re.compile(
    rb"-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----|\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[0-9A-Z]{16})\b"
)
local_address = re.compile(rb"[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.local\b")
local_path = re.compile(rb"/(?:Users/[A-Za-z0-9._-]+|var/folders/)")
forbidden_implementation = re.compile(
    rb"\b(?:UnfairPlay|AppleAcquisition|InstallationFlow|IPAPreflight|ipatool)\b|export-enrollment|convert-decrypted|FairPlay",
    re.IGNORECASE,
)
failures = []
for path in files:
    if path.is_symlink() or any(
        part.lower() in private_names or pathlib.Path(part).suffix.lower() in private_extensions
        for part in path.parts
    ):
        failures.append((path, "private material or symbolic link"))
        continue
    if not path.is_file():
        failures.append((path, "missing file"))
        continue
    if path.stat().st_size > 5 * 1024 * 1024:
        failures.append((path, "larger than review limit"))
        continue
    data = path.read_bytes()
    if secrets.search(data) and path.name != "check-private-material.sh":
        failures.append((path, "credential pattern"))
    if path.suffix in {".swift", ".md", ".plist", ".sh", ".yml", ".txt", ".json", ".html", ".rtf"}:
        checker = path.name in {"check-private-material.sh", "verify-archive.sh"}
        if (local_path.search(data) or local_address.search(data)) and not checker:
            failures.append((path, "local path or personal address"))
        if sys.argv[1] == "staged" and forbidden_implementation.search(data):
            failures.append((path, "private program references"))
for path, reason in failures:
    print(f"{path}: {reason}", file=sys.stderr)
if failures:
    sys.exit(1)
print(f"Checked {len(files)} {sys.argv[1]} files for private material.")
PY
