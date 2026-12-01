#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
developer_dir="$(xcode-select -p)"
if [[ "$developer_dir" == */CommandLineTools ]]; then
    frameworks="$developer_dir/Library/Developer/Frameworks"
    swift test --disable-xctest "$@" \
        -Xswiftc -F -Xswiftc "$frameworks" \
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
        -Xlinker -F"$frameworks" -Xlinker -rpath -Xlinker "$frameworks"
else
    swift test --disable-xctest "$@"
fi
