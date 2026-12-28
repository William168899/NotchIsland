#!/bin/bash
# Render a version-specific download link only after selecting the release tag.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1#v}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid tag" >&2; exit 1; }
for meta in packaging/Info.plist packaging/Player.plist; do
    for field in CFBundleVersion CFBundleShortVersionString; do
        [[ "$(plutil -extract "$field" raw -o - "$meta")" == "$version" ]] || { echo "Wrong tag for $meta." >&2; exit 1; }
    done
done
grep -Fq "**Version $version**" README.md || { echo "Update the README source version." >&2; exit 1; }
grep -Fq 'releases/latest/download/Notcha-Setup.zip' README.md
for image in setup setup-help clipboard snappaste; do
    grep -Fq "docs/$image.png" README.md
    [[ -s "docs/$image.png" ]] && file "docs/$image.png" | grep -q 'PNG image data' || exit 1
done
if cmp -s docs/clipboard.png docs/snappaste.png || cmp -s docs/setup.png docs/setup-help.png; then
    echo "The setup illustrations must show distinct features." >&2; exit 1
fi
case "${2:-local}" in
    local) status='**macOS may block this download.** This build is ad hoc signed and has no Apple notarization. Review [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it.' ;;
    --notarized) status='Signed with Developer ID and notarized by Apple.' ;;
    *) echo "Unexpected signing mode." >&2; exit 1 ;;
esac
sed -e "s/@VERSION@/$version/g" -e "s#@SIGNING@#$status#g" packaging/release.md
