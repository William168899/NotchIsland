#!/bin/bash
# Build a universal, ad-hoc signed setup app on macOS with the macOS 26 SDK or later.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-1.1.0}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected a version like 1.1.0" >&2; exit 1; }
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchIsland.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
app="$work/NotchIsland Setup.app"
contents="$app/Contents"
mkdir -p "$contents"/{MacOS,Resources,Helpers} Release
export COPYFILE_DISABLE=1
cp packaging/Info.plist "$contents/Info.plist"
for key in CFBundleVersion CFBundleShortVersionString; do
    plutil -replace "$key" -string "$VERSION" "$contents/Info.plist"
done
cp install.sh "$contents/Resources/"
for arch in arm64 x86_64; do
    swiftc -O -target "$arch-apple-macosx15.0" main.swift StudyReader.swift IslandTools.swift IslandChat.swift ChatLogin.swift \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker packaging/Player.plist \
        -o "$work/NotchIsland-$arch"
    swiftc -O -target "$arch-apple-macosx15.0" packaging/Setup.swift -o "$work/Setup-$arch"
done
swift packaging/Icon.swift "$contents/Resources/NotchIsland.icns"
lipo -create "$work"/NotchIsland-* -output "$contents/Helpers/NotchIsland"
lipo -create "$work"/Setup-* -output "$contents/MacOS/Setup"
codesign --force --sign - --identifier com.local.notchisland "$contents/Helpers/NotchIsland"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
for binary in "$contents/Helpers/NotchIsland" "$contents/MacOS/Setup"; do
    lipo "$binary" -verify_arch arm64
    lipo "$binary" -verify_arch x86_64
done
archive=NotchIsland-Setup.zip
ditto -c -k --norsrc --keepParent "$app" "$work/$archive"
ditto -x -k "$work/$archive" "$work/check"
codesign --verify --deep --strict "$work/check/NotchIsland Setup.app"
mv "$work/$archive" "Release/$archive"
(cd Release && shasum -a 256 "$archive" > "$archive.sha256")
echo "Created Release/$archive"
