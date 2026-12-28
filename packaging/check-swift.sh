#!/bin/bash
# Lower all five production targets to SIL. Some isolation diagnostics are
# emitted after a plain type check. Release builds also enforce these flags.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
source packaging/sources.sh
native=$(uname -m)
verify_swift() {
    local name="$1" version="$2"
    shift 2
    swiftc "${strict_flags[@]}" -target "$native-apple-macosx$version" \
        -whole-module-optimization -emit-sil -o /dev/null "$@"
    echo "PASS strict Swift code generation for $name"
}
verify_swift NotchIsland 15.0 "${host_sources[@]}"
verify_swift Setup 15.0 -parse-as-library packaging/Setup.swift
for tool in ClipboardHistory MarginStudy SnapPaste; do
    minimum=$(plutil -extract LSMinimumSystemVersion raw -o - "Suite/$tool/Info.plist")
    flags=(-D NOTCHISLAND_EMBEDDED)
    if [[ "$tool" != SnapPaste ]]; then flags+=(-parse-as-library); fi
    verify_swift "$tool" "$minimum" "${flags[@]}" "${shared_sources[@]}" Suite/"$tool"/*.swift
done
