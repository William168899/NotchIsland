#!/bin/bash
# Sourced from build.sh and install.sh. Use the same Mac signing mode as the host.
build_companion() {
    local project="$1" name="$2" exe="$3" arch
    local src="$PWD/Suite/$project"
    local target="$player/Contents/Helpers/$name.app"
    local mac="$target/Contents/MacOS"
    local resources="$target/Contents/Resources"
    local flags=()
    mkdir -p "$mac" "$resources"
    cp -X "$src/Info.plist" "$target/Contents/"
    case "$project" in
        # The bundled tools use the island as their entry point. Standalone
        # builds still need their own menu bar controls.
        ClipboardHistory) flags=(-parse-as-library -D NOTCHISLAND_EMBEDDED) ;;
        MarginStudy)
            flags=(-parse-as-library -D NOTCHISLAND_EMBEDDED)
            swift "$src/Resources/MakeIcon.swift" "$resources/AppIcon.icns" ;;
        SnapPaste)
            mkdir -p "$work/SnapPaste.iconset"
            swift "$src/Resources/Icon.swift" "$work/SnapPaste.iconset"
            iconutil -c icns "$work/SnapPaste.iconset" -o "$resources/SnapPaste.icns"
            flags=(-warnings-as-errors -D NOTCHISLAND_EMBEDDED "$PWD/Suite/ClipboardHistory/NotchLink.swift") ;;
        *) return 1 ;;
    esac
    local minimum
    minimum=$(plutil -extract LSMinimumSystemVersion raw -o - "$src/Info.plist")
    for arch in arm64 x86_64; do
        swiftc -O -swift-version 5 -target "$arch-apple-macosx$minimum" "${flags[@]}" \
            "$src"/*.swift -o "$work/$exe-$arch"
    done
    lipo -create "$work/$exe-arm64" "$work/$exe-x86_64" -output "$mac/$exe"
    codesign --force "${host_signing[@]}" "$target"
    codesign --verify --strict --deep --all-architectures "$target"
}
build_companion ClipboardHistory "Clipboard History" ClipboardHistory
build_companion MarginStudy "Margin Study" MarginStudy
build_companion SnapPaste "SnapPaste" SnapPaste
