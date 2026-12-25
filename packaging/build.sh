#!/bin/bash
# Build a universal, ad-hoc signed setup app on macOS with the macOS 26 SDK or later.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-1.1.10}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected a version like 1.1.10" >&2; exit 1; }
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchIsland.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
app="$work/NotchIsland Setup.app"
contents="$app/Contents"
player="$contents/Helpers/NotchIsland.app"
binary="$player/Contents/MacOS/NotchIsland"
mkdir -p "$contents"/{MacOS,Resources,Helpers} "$player/Contents"/{MacOS,Resources} Release
export COPYFILE_DISABLE=1
cp packaging/Info.plist "$contents/Info.plist"
cp packaging/Player.plist "$player/Contents/Info.plist"
for key in CFBundleVersion CFBundleShortVersionString; do
    plutil -replace "$key" -string "$VERSION" "$contents/Info.plist"
    plutil -replace "$key" -string "$VERSION" "$player/Contents/Info.plist"
done
cp install.sh "$contents/Resources/"
for arch in arm64 x86_64; do
    swiftc -O -target "$arch-apple-macosx15.0" main.swift StudyReader.swift IslandTools.swift IslandCamera.swift IslandChat.swift ChatLogin.swift \
        -o "$work/NotchIsland-$arch"
    swiftc -O -target "$arch-apple-macosx15.0" packaging/Setup.swift -o "$work/Setup-$arch"
done
swift packaging/Icon.swift "$contents/Resources/NotchIsland.icns"
cp "$contents/Resources/NotchIsland.icns" "$player/Contents/Resources/"
lipo -create "$work"/NotchIsland-* -output "$binary"
lipo -create "$work"/Setup-* -output "$contents/MacOS/Setup"
codesign --force --sign - "$player"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
for binary in "$binary" "$contents/MacOS/Setup"; do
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
