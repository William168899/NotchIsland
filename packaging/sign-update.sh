#!/bin/bash
# Use the dedicated publisher key only on the maintainer's release Mac.
# Verification and build tests work without a Keychain identity.
set -euo pipefail
cd "$(dirname "$0")/.."
source packaging/sources.sh
mode="${1:-}"
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchaSigner.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
tool="$work/SignUpdate"
swiftc "${strict_flags[@]}" -parse-as-library UpdateTrust.swift packaging/SignUpdate.swift -o "$tool"
if [[ "$mode" != --verify ]]; then
    identity="$(bash packaging/local-signing.sh --identity)"
    [[ -n "$identity" ]] || { echo "Use the original release Mac and its local signing identity." >&2; exit 1; }
    codesign --force --sign "$identity" --keychain "$HOME/Library/Keychains/login.keychain-db" \
        --identifier com.local.notchisland.sign-update --options runtime --timestamp=none "$tool"
fi
if [[ "$mode" == --self-test || "$mode" == --public-key ]]; then
    "$tool" "$mode"
    exit 0
fi
[[ "$mode" == --verify || "$mode" == --sign ]] && [[ $# == 2 ]] || {
    echo "Usage: bash packaging/sign-update.sh --sign|--verify RELEASE_DIRECTORY" >&2; exit 2;
}
release="$(cd "$2" && pwd -P)"
archive="$release/Notcha-Setup.zip"
version="$(plutil -extract CFBundleShortVersionString raw -o - packaging/Player.plist)"
if [[ "$mode" == --sign ]]; then
    [[ "$release" != */personal/* && -f "$archive" && ! -L "$archive" ]] || exit 1
    (cd "$release" && shasum -a 256 Notcha-Setup.zip | cmp -s - Notcha-Setup.zip.sha256)
    ditto -x -k "$archive" "$work/package"
    app="$work/package/Notcha Setup.app"
    codesign --verify --strict --deep --all-architectures "$app"
    bash packaging/check-version.sh "$app" "$version"
    # A personal installer may be moved or renamed. Check the identity too.
    player="$app/Contents/Helpers/Notcha.app"
    codesign -dvv "$player" > "$work/identity" 2>&1
    if ! grep -Eq '^Signature=adhoc$|^Authority=Developer ID Application: ' "$work/identity"; then
        echo "Refusing to sign a private build as an update." >&2; exit 1
    fi
fi
"$tool" "$mode" "$version" "$release"
