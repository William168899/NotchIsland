#!/bin/bash
# Compare the extracted copies with the requested release tag, not a filename.
set -euo pipefail
setup="$1"
expected="${2#v}"
[[ "$expected" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid release version." >&2; exit 1; }
for file in "$setup/Contents/Info.plist" "$setup/Contents/Helpers/NotchIsland.app/Contents/Info.plist"; do
    for key in CFBundleShortVersionString CFBundleVersion; do
        version="$(plutil -extract "$key" raw -o - "$file")"
        [[ "$version" == "$expected" ]] || { echo "Expected $expected, found $version in $file" >&2; exit 1; }
    done
done
echo "PASS matching Setup and island versions ($expected)."
