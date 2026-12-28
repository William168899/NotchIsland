#!/bin/bash
# Sourced by install.sh after the destination is validated. Match only our
# own paths, or a macOS translocation containing the same signed build.
island_process_path() {
    local path="$1" tail root expected mounted uuid prefix
    case "$path" in
        "$BIN" | "$APP/Contents/Helpers/Clipboard History.app/Contents/MacOS/ClipboardHistory" | \
        "$APP/Contents/Helpers/Margin Study.app/Contents/MacOS/MarginStudy" | \
        "$APP/Contents/Helpers/SnapPaste.app/Contents/MacOS/SnapPaste") return 0 ;;
        */AppTranslocation/*/d/*) ;;
        *) return 1 ;;
    esac
    tail="${path##*/AppTranslocation/}"
    uuid="${tail%%/*}"
    [[ "$uuid" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ &&
       "$tail" == "$uuid/d/"* && -f "$path" && ! -L "$path" ]] || return 1
    tail="${tail#*/d/}"
    prefix="NotchIsland.app/Contents/Helpers/"
    case "$tail" in
        NotchIsland.app/Contents/MacOS/NotchIsland) expected="$BIN" ;;
        *)
            root="${tail#"$prefix"}"
            case "$root" in
                "Clipboard History.app/Contents/MacOS/ClipboardHistory" | \
                "Margin Study.app/Contents/MacOS/MarginStudy" | "SnapPaste.app/Contents/MacOS/SnapPaste")
                    expected="$APP/Contents/Helpers/$root" ;;
                *) return 1 ;;
            esac ;;
    esac
    mounted="${path%/Contents/MacOS/*}"
    # The standalone variants have different executables. A matching name,
    # version or bundle identifier alone must never authorize a process stop.
    [[ -f "$expected" && ! -L "$expected" && ! -L "$mounted" ]] &&
        cmp -s "$expected" "$path" && codesign --verify --strict --deep "$mounted" 2>/dev/null
}

stop_helpers() {
    local pid exe i inventory
    [[ ! -L "$APP/Contents/Helpers" ]] || return 1
    inventory=$(ps -xww -o pid=,comm=) || return 1
    while read -r pid exe; do
        [[ "$pid" =~ ^[1-9][0-9]*$ ]] || continue
        island_process_path "$exe" || continue
        [[ "$(ps -xww -p "$pid" -o comm= 2>/dev/null)" == "$exe" ]] || continue
        kill -TERM "$pid" 2>/dev/null || true
        for ((i=0; i<40; ++i)); do
            [[ "$(ps -xww -p "$pid" -o comm= 2>/dev/null)" == "$exe" ]] || break
            sleep 0.1
        done
        if (( i == 40 )); then return 1; fi
    done <<< "$inventory"
    return 0
}
