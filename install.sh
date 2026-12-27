#!/bin/bash
# Source install: bash install.sh. Setup supplies a signed app bundle.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/NotchIsland.app"
BIN="$APP/Contents/MacOS/NotchIsland"
OLD="$HOME/Applications/NotchIsland"
LINK_TARGET="NotchIsland.app/Contents/MacOS/NotchIsland"
LABEL="com.local.notchisland"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"
mode="${1:-}"

fail() { echo "$*" >&2; exit 1; }
conflict() { fail "Another file conflicts with NotchIsland. Check $APP, $OLD and $PLIST."; }
exists() { [[ -e "$1" || -L "$1" ]]; }
is_player() {
    [[ -d "$1" && ! -L "$1" && ! -L "$1/Contents" && ! -L "$1/Contents/MacOS" &&
       ! -L "$1/Contents/Info.plist" && ! -L "$1/Contents/MacOS/NotchIsland" &&
       -x "$1/Contents/MacOS/NotchIsland" ]] &&
        [[ "$(plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist")" == "$LABEL" ]]
}

# Accept only a matching login item and its own legacy executable or app.
# The old path remains a link for the local Margin Study process check.
if exists "$PLIST"; then
    [[ -f "$PLIST" && ! -L "$PLIST" ]] || conflict
    [[ "$(plutil -extract Label raw -o - "$PLIST")" == "$LABEL" ]] || conflict
    previous="$(plutil -extract ProgramArguments.0 raw -o - "$PLIST")"
    if [[ "$previous" == "$OLD" ]]; then
        if exists "$APP" || [[ -L "$OLD" || -d "$OLD" ]]; then conflict; fi
    elif [[ "$previous" == "$BIN" ]]; then
        if exists "$APP"; then is_player "$APP" || conflict; fi
        if exists "$OLD"; then
            [[ -L "$OLD" && "$(readlink "$OLD")" == "$LINK_TARGET" ]] || conflict
        fi
    else
        conflict
    fi
elif exists "$OLD" || exists "$APP"; then
    conflict
fi

# A Finder reopen of 2.0.0 may still be running on a temporary macOS mount.
# Recognize that exact build only during a confirmed user update. A matching
# filename, an unrelated copy of the app or a standalone helper is insufficient.
relocated_island() {
    [[ "${NOTCHISLAND_UPDATE_FROM_SETUP:-0}" == 1 && -f "$BIN" &&
       "$1" =~ /AppTranslocation/[a-fA-F0-9-]{36}/d/NotchIsland\.app/Contents/MacOS/NotchIsland$ &&
       -f "$1" && ! -L "$1" ]] && cmp -s "$BIN" "$1"
}

# Stop the old session before moving its bundle. Check each path again just
# before sending TERM. Fail explicitly if the process inventory is unavailable.
stop_helpers() {
    local root="$APP/Contents/Helpers" pid exe i inventory
    [[ ! -L "$root" ]] || return 1
    inventory=$(ps -xww -o pid=,comm=) || return 1
    while read -r pid exe; do
        case "$exe" in
            "$BIN" | \
            "$root/Clipboard History.app/Contents/MacOS/ClipboardHistory" | \
            "$root/Margin Study.app/Contents/MacOS/MarginStudy" | \
            "$root/SnapPaste.app/Contents/MacOS/SnapPaste") ;;
            */AppTranslocation/*/d/NotchIsland.app/Contents/MacOS/NotchIsland)
                relocated_island "$exe" || continue ;;
            *) continue ;;
        esac
        [[ "$pid" =~ ^[0-9]+$ && "$(ps -xww -p "$pid" -o comm= 2>/dev/null)" == "$exe" ]] || continue
        kill -TERM "$pid" 2>/dev/null || true
        for ((i=0; i<30; ++i)); do
            [[ "$(ps -xww -p "$pid" -o comm= 2>/dev/null)" == "$exe" ]] || break
            sleep 0.1
        done
        if (( i == 30 )); then return 1; fi
    done <<< "$inventory"
    return 0
}
stop_installed() {
    launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
    if ! stop_helpers; then
        launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null || true
        fail "Couldn’t close the old session. Choose Quit NotchIsland from the capsule, then open Setup again."
    fi
}

case "$mode" in
    remove)
        if exists "$PLIST"; then
            stop_installed
            rm -f "$PLIST" "$OLD"
            if [[ "$previous" == "$BIN" ]] && is_player "$APP"; then rm -rf -- "$APP"; fi
        fi
        echo "NotchIsland removed."
        exit 0 ;;
    --prebuilt)
        [[ -n "${2:-}" ]] && is_player "$2" || fail "The installer is incomplete. Download a fresh copy."
        codesign --verify --deep --strict "$2" ;;
    "") ;;
    *) fail "Usage: bash install.sh [remove]" ;;
esac

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
STAGING="$(mktemp -d "$HOME/Applications/.notchisland.XXXXXXXX")"
trap 'rm -rf -- "$STAGING"' EXIT
bundle="$STAGING/NotchIsland.app"
if [[ "$mode" == --prebuilt ]]; then
    ditto "$2" "$bundle"
else
    echo "Building..."
    mkdir -p "$bundle/Contents"/{MacOS,Resources}
    cp "$DIR/packaging/Player.plist" "$bundle/Contents/Info.plist"
    swiftc -O "$DIR/main.swift" "$DIR/StudyReader.swift" "$DIR/IslandTools.swift" "$DIR/IslandCamera.swift" \
        "$DIR/IslandChat.swift" "$DIR/ChatLogin.swift" "$DIR/IslandActivities.swift" "$DIR/ActivitySources.swift" "$DIR/LiveActivityView.swift" "$DIR/Companions.swift" "$DIR/IslandClipboard.swift" "$DIR/AirPods.swift" "$DIR/YouTubeMusic.swift" "$DIR/IslandStartup.swift" "$DIR/FeatureSetup.swift" -o "$bundle/Contents/MacOS/NotchIsland"
    swift "$DIR/packaging/Icon.swift" "$bundle/Contents/Resources/NotchIsland.icns"
    # Reuse the opted-in personal identity for all permission owners. This
    # branch runs only for a local source build, never for a downloaded ZIP.
    local_id=$(bash "$DIR/packaging/local-signing.sh" --identity)
    host_signing=(--options runtime --sign -)
    if [[ -n "$local_id" ]]; then
        host_signing=(--options runtime --sign "$local_id" --keychain "$HOME/Library/Keychains/login.keychain-db" --timestamp=none)
    fi
    (
        cd "$DIR"
        work="$STAGING/build"
        mkdir -p "$work"
        player="$bundle"
        if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
        source packaging/companions.sh
    )
    codesign --force "${host_signing[@]}" --entitlements "$DIR/packaging/Player.entitlements" "$bundle"
fi
codesign --verify --deep --strict "$bundle"
ln -s "$LINK_TARGET" "$STAGING/NotchIsland"
# Only show one NotchIsland in Finder. Don't follow the compatibility link.
chflags -h hidden "$STAGING/NotchIsland" 2>/dev/null || true

cat > "$STAGING/job.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.local.notchisland</string>
  <key>ProgramArguments</key><array/>
  <key>EnvironmentVariables</key><dict><key>NOTCHISLAND_AGENT</key><string>1</string></dict>
  <key>MachServices</key><dict><key>com.local.notchisland.study</key><true/><key>com.local.notchisland.companions</key><true/></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
</dict>
</plist>
PLIST
plutil -insert ProgramArguments.0 -string "$BIN" "$STAGING/job.plist"

# The three tools move and roll back atomically with the player. Never
# install a second copy into Applications or replace a standalone tool.
helpers="$bundle/Contents/Helpers"
[[ -d "$helpers" && ! -L "$helpers" ]] || fail "The built-in tools are missing. Download a fresh copy."
check_tool() {
    local app="$1" id="$2" exe="$3"
    local plist="$app/Contents/Info.plist"
    [[ -d "$app" && ! -L "$app" && ! -L "$app/Contents" &&
       ! -L "$plist" && ! -L "$app/Contents/MacOS" && ! -L "$app/Contents/MacOS/$exe" &&
       -x "$app/Contents/MacOS/$exe" &&
       "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" == "$id" &&
       "$(plutil -extract CFBundleExecutable raw -o - "$plist")" == "$exe" ]] ||
        fail "A built-in tool is missing or invalid. Download a fresh copy of NotchIsland Setup."
    codesign --verify --strict --deep "$app" || fail "Could not verify $app."
}
check_tool "$helpers/Clipboard History.app" com.local.clipboardhistory ClipboardHistory
check_tool "$helpers/Margin Study.app" com.local.marginstudy MarginStudy
check_tool "$helpers/SnapPaste.app" local.snappaste SnapPaste
plutil -insert EnvironmentVariables.NOTCHISLAND_SUITE -string 1 "$STAGING/job.plist"


# Stage the replacement before stopping the old app. If startup fails,
# put its exact binary (or bundle), compatibility link and login item back.
rollback() {
    local code=$?
    trap - EXIT
    if [[ "$code" -ne 0 ]]; then
        if [[ -f "$STAGING/old.plist" || "$fresh" == yes ]]; then
            if [[ -f "$PLIST" ]]; then
                launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
                stop_helpers || true
                mv "$PLIST" "$STAGING/failed.plist"
            fi
            if exists "$OLD"; then mv "$OLD" "$STAGING/failed-link"; fi
            if exists "$APP"; then mv "$APP" "$STAGING/failed.app"; fi
        fi
        if exists "$STAGING/old.app"; then mv "$STAGING/old.app" "$APP"; fi
        if exists "$STAGING/old-link"; then mv "$STAGING/old-link" "$OLD"; fi
        if exists "$STAGING/old.plist"; then mv "$STAGING/old.plist" "$PLIST"; fi
        if exists "$PLIST"; then launchctl bootstrap "$DOMAIN" "$PLIST" || true; fi
    fi
    rm -rf -- "$STAGING"
    exit "$code"
}

fresh=yes
if [[ -f "$PLIST" ]]; then
    fresh=no
    if [[ "${NOTCHISLAND_REVIEW_AFTER_UPDATE:-0}" == 1 ]]; then
        # Reviewing permissions on an upgrade must never reset tool startup.
        plutil -insert EnvironmentVariables.NOTCHISLAND_REVIEW_ID -string "$(/usr/bin/uuidgen)" "$STAGING/job.plist"
    fi
    stop_installed
else
    # Only a new installation presents the guide. The installed app remembers
    # completion for this installation across logins, even after a reinstall.
    plutil -insert EnvironmentVariables.NOTCHISLAND_SETUP_ID -string "$(/usr/bin/uuidgen)" "$STAGING/job.plist"
fi
trap rollback EXIT
if [[ "$fresh" == no ]]; then
    if exists "$OLD"; then mv "$OLD" "$STAGING/old-link"; fi
    if exists "$APP"; then mv "$APP" "$STAGING/old.app"; fi
    mv "$PLIST" "$STAGING/old.plist"
fi
mv "$bundle" "$APP"
mv "$STAGING/NotchIsland" "$OLD"
mv "$STAGING/job.plist" "$PLIST"
launchctl bootstrap "$DOMAIN" "$PLIST" || fail "Allow NotchIsland under System Settings → General → Login Items & Extensions, then run Setup again."
# A slow first launch can take several seconds. Require the same running
# process on two checks and reject a job which exited without an active app.
previous_pid=""
for ((attempt=0; attempt<28; ++attempt)); do
    state="$(launchctl print "$DOMAIN/$LABEL" 2>/dev/null)" || break
    pid="$(awk '$1 == "pid" && $2 == "=" && $3 ~ /^[1-9][0-9]*$/ { print $3; exit }' <<< "$state")"
    if [[ -n "$pid" && "$pid" == "$previous_pid" ]]; then break; fi
    previous_pid="$pid"
    sleep 0.35
done
if [[ -z "${pid:-}" || "$attempt" -ge 28 || "$pid" != "$previous_pid" || -z "$state" ]]; then
    fail "NotchIsland exited during startup. Allow NotchIsland under System Settings → General → Login Items & Extensions, then reopen Setup."
fi
echo "NotchIsland is running and will start at login."
