#!/bin/bash
# Build locally by default. Only --notarize may use a Developer ID or submit to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."
declared=$(plutil -extract CFBundleShortVersionString raw -o - packaging/Player.plist)
VERSION="${1:-$declared}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected a version like 2.1.1" >&2; exit 1; }
if (( $# > 2 )) || [[ $# == 2 && "${2:-}" != --notarize && "${2:-}" != --personal ]]; then
    echo "Usage: bash packaging/build.sh [version] [--personal | --notarize]" >&2
    exit 2
fi
for metadata in packaging/Info.plist packaging/Player.plist; do
    for key in CFBundleShortVersionString CFBundleVersion; do
        [[ "$(plutil -extract "$key" raw -o - "$metadata")" == "$VERSION" ]] || {
            echo "Version mismatch. Check $metadata and the intended release tag." >&2; exit 1
        }
    done
done
mode="${2:-local}"
signing=(--options runtime --sign -)
destination="Release/local/$VERSION"
if [[ "$mode" == --notarize ]]; then
    destination="Release/notarized/$VERSION"
    [[ ! -e "$destination" ]] || { echo "$destination already exists. Use a new version." >&2; exit 1; }
    : "${DEVELOPER_ID_APPLICATION:?Set the SHA-1 fingerprint of the authorized Developer ID Application identity}"
    : "${NOTARY_PROFILE:?Set the name of a notarytool Keychain profile}"
    identity=$(printf '%s' "$DEVELOPER_ID_APPLICATION" | tr '[:lower:]' '[:upper:]')
    if [[ ! "$identity" =~ ^[0-9A-F]{40}$ ]] ||
        ! security find-identity -v -p codesigning | awk -v id="$identity" '
            $2 == id && $0 ~ /"Developer ID Application: / { found = 1 }
            END { exit !found }'; then
        echo "No matching Developer ID Application identity. Nothing was submitted." >&2
        exit 1
    fi
    xcrun --find notarytool >/dev/null
    xcrun --find stapler >/dev/null
    command -v syspolicy_check >/dev/null
    signing=(--options runtime --timestamp --sign "$identity")
fi
host_signing=("${signing[@]}")
if [[ "$mode" == --personal ]]; then
    identity=$(bash packaging/local-signing.sh --identity)
    [[ -n "$identity" ]] || { echo "Run bash packaging/local-signing.sh --create first." >&2; exit 1; }
    host_signing=(--options runtime --sign "$identity" --keychain "$HOME/Library/Keychains/login.keychain-db" --timestamp=none)
    destination="Release/personal/$VERSION"
    mkdir -p "$destination"
fi
if [[ -e "$destination/Notcha-Setup.zip.sig" ]]; then
    echo "This release is already signed. Use a new version." >&2
    exit 1
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchIsland.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
app="$work/Notcha Setup.app"
contents="$app/Contents"
player="$contents/Helpers/Notcha.app"
binary="$player/Contents/MacOS/NotchIsland"
mkdir -p "$contents"/{MacOS,Resources,Helpers} "$player/Contents"/{MacOS,Resources} Release
export COPYFILE_DISABLE=1
cp packaging/Info.plist "$contents/Info.plist"
cp packaging/Player.plist "$player/Contents/Info.plist"
for key in CFBundleVersion CFBundleShortVersionString; do
    plutil -replace "$key" -string "$VERSION" "$contents/Info.plist"
    plutil -replace "$key" -string "$VERSION" "$player/Contents/Info.plist"
done
cp install.sh packaging/processes.sh "$contents/Resources/"
source packaging/sources.sh
for arch in arm64 x86_64; do
    swiftc -O "${strict_flags[@]}" -target "$arch-apple-macosx15.0" "${host_sources[@]}" \
        -o "$work/NotchIsland-$arch"
    swiftc -O "${strict_flags[@]}" -parse-as-library -target "$arch-apple-macosx15.0" "${setup_sources[@]}" -o "$work/Setup-$arch"
done
swift packaging/Icon.swift "$work/Notcha.iconset"
iconutil -c icns "$work/Notcha.iconset" -o "$contents/Resources/Notcha.icns"
cp "$contents/Resources/Notcha.icns" "$player/Contents/Resources/"
lipo -create "$work"/NotchIsland-* -output "$binary"
lipo -create "$work"/Setup-* -output "$contents/MacOS/Setup"
(
    if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
    source packaging/companions.sh
)
# Sign inside out. Only the player needs access to hardware and Apple events.
codesign --force "${host_signing[@]}" --entitlements packaging/Player.entitlements "$player"
codesign --force "${signing[@]}" "$app"
codesign --verify --deep --strict "$app"
for binary in "$binary" "$contents/MacOS/Setup"; do
    lipo "$binary" -verify_arch arm64
    lipo "$binary" -verify_arch x86_64
done
archive=Notcha-Setup.zip
# Preserve the stapled tickets when creating and checking the final ZIP.
unset COPYFILE_DISABLE
if [[ "$mode" == --notarize ]]; then
    ditto -c -k --keepParent "$app" "$work/submission.zip"
    result="$work/notarization.plist"
    if ! xcrun notarytool submit "$work/submission.zip" --keychain-profile "$NOTARY_PROFILE" \
        --wait --output-format plist > "$result" ||
        [[ "$(plutil -extract status raw -o - "$result")" != Accepted ]]; then
        echo "Apple did not confirm acceptance. No release was created." >&2
        if [[ -s "$result" ]]; then plutil -p "$result" >&2; fi
        exit 1
    fi
    # Setup copies the player out of its bundle. Both must work offline.
    for helper in "$player/Contents/Helpers/"*.app; do xcrun stapler staple "$helper"; done
    xcrun stapler staple "$player"
    xcrun stapler staple "$app"
fi

mkdir "$work/final"
ditto -c -k --keepParent "$app" "$work/final/$archive"
(cd "$work/final" && shasum -a 256 "$archive" > "$archive.sha256")
if [[ "$mode" == --notarize ]]; then
    bash packaging/sign-update.sh --sign "$work/final"
    bash packaging/test.sh "$work/final" --notarized
    mkdir -p Release/notarized
    mv "$work/final" "$destination"
else
    ditto -x -k "$work/final/$archive" "$work/check"
    codesign --verify --deep --strict --all-architectures "$work/check/Notcha Setup.app"
    bash packaging/check-version.sh "$work/check/Notcha Setup.app" "$VERSION"
    mkdir -p "$destination"
    mv "$work/final/$archive" "$work/final/$archive.sha256" "$destination/"
    echo "Local test build only. This ZIP has no Apple notarization."
fi
echo "Created $destination/$archive"
