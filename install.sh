#!/bin/bash
# Source install: bash install.sh. Setup supplies a signed app bundle.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Applications/Notcha.app"
LEGACY_APP="$HOME/Applications/NotchIsland.app"
OLD="$HOME/Applications/NotchIsland"
LINK_TARGET="Notcha.app/Contents/MacOS/NotchIsland"
LABEL="com.local.notchisland"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"
mode="${1:-}"

fail() { echo "$*" >&2; exit 1; }
conflict() { fail "An unrecognized file is in the way. Nothing was replaced. Check $APP, $OLD and $PLIST in Finder. Back up any unrelated files and move them aside before retrying."; }
exists() { [[ -e "$1" || -L "$1" ]]; }
valid_version() { [[ "$1" =~ ^[0-9]{1,8}(\.[0-9]{1,8}){0,2}$ ]]; }
newer_version() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        split(a, x, "[.]"); split(b, y, "[.]")
        for (i=1; i<=3; i++) if (x[i]+0 != y[i]+0) exit !(x[i]+0 > y[i]+0)
        exit 1
    }'
}
known_bundle() {
    local meta="$1/Contents/Info.plist"
    [[ -d "$1" && ! -L "$1" && ! -L "$1/Contents" && ! -L "$1/Contents/MacOS" &&
       -f "$meta" && ! -L "$meta" && ! -L "$1/Contents/MacOS/NotchIsland" && ! -L "$1/Contents/Helpers" &&
       "$(plutil -extract CFBundleIdentifier raw -o - "$meta" 2>/dev/null)" == "$LABEL" &&
       "$(plutil -extract CFBundleExecutable raw -o - "$meta" 2>/dev/null)" == NotchIsland &&
       "$(plutil -extract CFBundlePackageType raw -o - "$meta" 2>/dev/null)" == APPL ]]
}
is_player() { known_bundle "$1" && [[ -f "$1/Contents/MacOS/NotchIsland" && -x "$1/Contents/MacOS/NotchIsland" ]]; }

# Only a recognized installation can be repaired. An unrecognized item
# (including a redirected app, job, helper root or compatibility link) is kept.
if [[ -f "$DIR/processes.sh" ]]; then source "$DIR/processes.sh"; else source "$DIR/packaging/processes.sh"; fi
mkdir -p "$HOME/Library/Caches"
lock="$HOME/Library/Caches/$LABEL.setup.lock"
/usr/bin/shlock -f "$lock" -p "$$" || fail "Notcha Setup is already running. Let it finish before trying again."
trap 'rm -f -- "$lock"' EXIT
# APP and BIN refer to the existing owner until it has stopped. Keep the
# original path for rollback, including a pre-rename job with a missing app.
APP="$DEST"
if exists "$LEGACY_APP" && ! exists "$DEST"; then APP="$LEGACY_APP"; fi
previous=""
installed_version=""
repair=no
fresh=yes
staged_owner=""
if exists "$PLIST"; then
    fresh=no
    [[ -f "$PLIST" && ! -L "$PLIST" ]] || conflict
    [[ "$(plutil -extract Label raw -o - "$PLIST" 2>/dev/null)" == "$LABEL" ]] || conflict
    previous="$(plutil -extract ProgramArguments.0 raw -o - "$PLIST" 2>/dev/null)" || conflict
    # launchd can run Program instead of the first argument.
    if plutil -type Program "$PLIST" >/dev/null 2>&1; then
        [[ "$(plutil -extract Program raw -o - "$PLIST")" == "$previous" ]] || conflict
    fi
    if [[ "$previous" == "$LEGACY_APP/Contents/MacOS/NotchIsland" ]]; then
        if exists "$DEST"; then
            fail "Both names are in use. Check ~/Applications/Notcha.app and ~/Applications/NotchIsland.app in Finder. Setup left both untouched."
        fi
        APP="$LEGACY_APP"
    elif [[ "$previous" != "$OLD" && "$previous" != "$DEST/Contents/MacOS/NotchIsland" ]]; then
        conflict
    elif [[ "$previous" != "$OLD" ]]; then
        APP="$DEST"
    fi
    if plutil -extract ProgramArguments.1 raw -o - "$PLIST" >/dev/null 2>&1; then conflict; fi
fi
BIN="$APP/Contents/MacOS/NotchIsland"
if [[ "$previous" == "$OLD" ]]; then
    if exists "$APP"; then conflict; fi
    if exists "$OLD"; then
        [[ -f "$OLD" && -x "$OLD" && ! -L "$OLD" ]] || conflict
    else
        repair=yes
    fi
else
    if exists "$APP"; then
        known_bundle "$APP" || conflict
        installed_version=$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist" 2>/dev/null) || conflict
        valid_version "$installed_version" || conflict
        fresh=no
        if [[ -z "$previous" ]] || ! is_player "$APP"; then repair=yes; fi
    elif [[ -n "$previous" ]]; then
        repair=yes
    fi
    if exists "$OLD"; then
        [[ "$fresh" == no && -L "$OLD" && "$(readlink "$OLD")" == "${APP##*/}/Contents/MacOS/NotchIsland" ]] || conflict
    fi
fi
if [[ "$repair" == yes && "${NOTCHISLAND_REPAIR:-0}" != 1 ]]; then
    fail "This installation needs repair. Open Notcha Setup and choose Back Up and Repair."
fi

# Building from source and verifying a ZIP can take time. A Finder move or
# another app can change one of these paths after the initial checks.
installation_entries() {
    local entry
    for entry in "$APP" "$DEST" "$OLD" "$PLIST"; do
        if exists "$entry"; then stat -f '%d:%i' "$entry" || return 1
        else echo missing; fi
    done
}
original_entries="$(installation_entries)"

place_new() {
    # mv -n can succeed without moving anything. Check the source as well.
    ! exists "$2" && mv -n "$1" "$2" && ! exists "$1"
}

stop_installed() {
    local state loaded=no
    [[ "$(installation_entries)" == "$original_entries" ]] || conflict
    # Loaded jobs can outlive their on-disk plist. Check the actual owner
    # before asking any app to quit, including when the plist still exists.
    if state="$(launchctl print "$DOMAIN/$LABEL" 2>/dev/null)"; then
        [[ "$(awk '/^[[:space:]]*program = / { sub(/^[[:space:]]*/, ""); print; exit }' <<< "$state")" == "program = ${previous:-$BIN}" ]] ||
            fail "Quit the current Notcha session, then run Setup again."
        loaded=yes
        resume_job=yes
    fi
    if [[ -n "$staged_owner" && -x "$staged_owner" && -x "$BIN" ]]; then
        "$staged_owner" --request-setup-quit || true
    fi
    if [[ "$loaded" == yes ]]; then
        if ! launchctl bootout "$DOMAIN/$LABEL"; then
            # The owner may already have honored the graceful quit request.
            # Kickstart without -k leaves a still-running session alone.
            launchctl kickstart "$DOMAIN/$LABEL" 2>/dev/null || true
            fail "Couldn’t unload the Notcha login item. Log out and back in, then run Setup again."
        fi
    fi
    if ! stop_helpers; then
        if [[ -f "$PLIST" ]]; then launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null || true; fi
        fail "Couldn’t close the old session. Choose Quit Notcha from the N in the menu bar, then open Setup again."
    fi
}

case "$mode" in
    remove)
        if exists "$PLIST"; then
            if [[ -f "$DIR/../Helpers/Notcha.app/Contents/MacOS/NotchIsland" ]]; then
                staged_owner="$DIR/../Helpers/Notcha.app/Contents/MacOS/NotchIsland"
            fi
            stop_installed
            rm -f "$PLIST" "$OLD"
            if [[ "$previous" == "$BIN" ]] && is_player "$APP"; then rm -rf -- "$APP"; fi
        fi
        echo "Notcha removed."
        exit 0 ;;
    --prebuilt)
        [[ -n "${2:-}" ]] && is_player "$2" || fail "The installer is incomplete. Download a fresh copy."
        codesign --verify --deep --strict "$2" ;;
    "") ;;
    *) fail "Usage: bash install.sh [remove]" ;;
esac

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
READY_ID="$(/usr/bin/uuidgen)"
STAGING="$HOME/Applications/.notchisland.$READY_ID"
mkdir -m 700 "$STAGING"
trap 'rm -rf -- "$STAGING"; rm -f -- "$lock"' EXIT
bundle="$STAGING/Notcha.app"
if [[ "$mode" == --prebuilt ]]; then
    ditto "$2" "$bundle"
else
    echo "Building..."
    mkdir -p "$bundle/Contents"/{MacOS,Resources}
    cp "$DIR/packaging/Player.plist" "$bundle/Contents/Info.plist"
    source "$DIR/packaging/sources.sh"
    swiftc -O "${strict_flags[@]}" "${host_sources[@]}" -o "$bundle/Contents/MacOS/NotchIsland"
    swift "$DIR/packaging/Icon.swift" "$STAGING/Notcha.iconset"
    iconutil -c icns "$STAGING/Notcha.iconset" -o "$bundle/Contents/Resources/Notcha.icns"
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
staged_owner="$bundle/Contents/MacOS/NotchIsland"
new_version=$(plutil -extract CFBundleShortVersionString raw -o - "$bundle/Contents/Info.plist")
valid_version "$new_version" || fail "The new app version could not be verified."
# A confirmed in-app update is valid only for the pair the user saw.
# Recheck under the installer lock before asking the running app to stop.
if [[ -n "${NOTCHA_UPDATE_FROM:-}" || -n "${NOTCHA_UPDATE_TO:-}" ]]; then
    [[ "$mode" == --prebuilt && "$fresh" == no && "$repair" == no && "$APP" == "$DEST" &&
       -n "$installed_version" && "$installed_version" == "${NOTCHA_UPDATE_FROM:-}" &&
       "$new_version" == "${NOTCHA_UPDATE_TO:-}" ]] && newer_version "$new_version" "$installed_version" ||
        fail "The installed version changed. Check for updates again."
fi
if [[ -n "$installed_version" ]] && newer_version "$installed_version" "$new_version"; then
    [[ "${NOTCHISLAND_DOWNGRADE_FROM:-}" == "$installed_version" ]] ||
        fail "Version $installed_version is newer than $new_version. Use the latest Setup or explicitly confirm the downgrade."
fi
ln -s "$LINK_TARGET" "$STAGING/NotchIsland"
# Only show one Notcha in Finder. Don't follow the compatibility link.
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
plutil -insert ProgramArguments.0 -string "$DEST/Contents/MacOS/NotchIsland" "$STAGING/job.plist"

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
        fail "A built-in tool is missing or invalid. Download a fresh copy of Notcha Setup."
    codesign --verify --strict --deep "$app" || fail "Could not verify $app."
}
check_tool "$helpers/Clipboard History.app" com.local.clipboardhistory ClipboardHistory
check_tool "$helpers/Margin Study.app" com.local.marginstudy MarginStudy
check_tool "$helpers/SnapPaste.app" local.snappaste SnapPaste
plutil -insert EnvironmentVariables.NOTCHISLAND_SUITE -string 1 "$STAGING/job.plist"
plutil -insert EnvironmentVariables.NOTCHISLAND_READY_ID -string "$READY_ID" "$STAGING/job.plist"
if [[ "$repair" == yes ]]; then
    recovery="$HOME/Library/Application Support/NotchIsland/Repairs"
    mkdir -p "$recovery"
    backup="$recovery/NotchIsland-$READY_ID.zip"
    mkdir "$STAGING/recovery"
    if exists "$APP"; then ditto "$APP" "$STAGING/recovery/${APP##*/}"; fi
    if exists "$PLIST"; then cp -p "$PLIST" "$STAGING/recovery/$LABEL.plist"; fi
    if exists "$OLD"; then cp -P "$OLD" "$STAGING/recovery/NotchIsland"; fi
    ditto -c -k "$STAGING/recovery" "$backup" && unzip -tqq "$backup" ||
        fail "Couldn’t verify the repair backup. The current installation is unchanged."
fi


# Move each original independently. Rollback also handles a missing job
# or executable, and a failure between any two moves.
moved=no
committed=no
resume_job=no
rollback() {
    local code=$? blocked=no
    trap - EXIT
    trap '' HUP INT TERM
    # Bash can report the last successful command's status to EXIT when
    # interrupted during a move. Only the readiness handshake commits an update.
    if [[ "$committed" != yes ]]; then
        if [[ "$code" == 0 ]]; then code=1; fi
        if [[ "$moved" == yes ]]; then
            if ! exists "$STAGING/job.plist" && exists "$PLIST"; then
                launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
                APP="$DEST" BIN="$DEST/Contents/MacOS/NotchIsland" stop_helpers || true
                mv "$PLIST" "$STAGING/failed.plist"
            fi
            if ! exists "$STAGING/NotchIsland" && exists "$OLD"; then mv "$OLD" "$STAGING/failed-link"; fi
            if ! exists "$bundle" && exists "$DEST"; then mv "$DEST" "$STAGING/failed.app"; fi
        fi
        if exists "$STAGING/old.app"; then place_new "$STAGING/old.app" "$APP" || blocked=yes; fi
        if exists "$STAGING/old-link"; then place_new "$STAGING/old-link" "$OLD" || blocked=yes; fi
        if exists "$STAGING/old.plist"; then place_new "$STAGING/old.plist" "$PLIST" || blocked=yes; fi
        if [[ "$blocked" == yes ]]; then
            echo "A destination changed during Setup. Unrestored originals are safe in $STAGING." >&2
            rm -f -- "$lock"
            exit "$code"
        fi
        if [[ "$resume_job" == yes ]] && exists "$PLIST"; then
            launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null || launchctl kickstart "$DOMAIN/$LABEL" 2>/dev/null || true
        fi
    fi
    rm -rf -- "$STAGING"
    rm -f -- "$lock"
    exit "$code"
}

trap rollback EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ "$fresh" == no ]]; then
    if [[ "${NOTCHISLAND_REVIEW_AFTER_UPDATE:-0}" == 1 || "$repair" == yes ]]; then
        plutil -insert EnvironmentVariables.NOTCHISLAND_REVIEW_ID -string "$(/usr/bin/uuidgen)" "$STAGING/job.plist"
    fi
    stop_installed
else
    if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
        fail "A Notcha login item is still loaded. Log out and back in, then run Setup again."
    fi
    plutil -insert EnvironmentVariables.NOTCHISLAND_SETUP_ID -string "$(/usr/bin/uuidgen)" "$STAGING/job.plist"
fi
[[ "$(installation_entries)" == "$original_entries" ]] || conflict
if [[ "$fresh" == no ]]; then
    if exists "$OLD"; then mv "$OLD" "$STAGING/old-link"; fi
    if exists "$APP"; then mv "$APP" "$STAGING/old.app"; fi
    if exists "$PLIST"; then mv "$PLIST" "$STAGING/old.plist"; fi
fi
if exists "$DEST"; then conflict; fi
moved=yes
place_new "$bundle" "$DEST" || conflict
place_new "$STAGING/NotchIsland" "$OLD" || conflict
place_new "$STAGING/job.plist" "$PLIST" || conflict
launchctl bootstrap "$DOMAIN" "$PLIST" || fail "Allow Notcha under System Settings → General → Login Items & Extensions, then run Setup again."
# Require the live PID to acknowledge a mounted island AND both XPC services.
# The random staging path exists only during this particular installation.
previous_pid=""
for ((attempt=0; attempt<45; ++attempt)); do
    state="$(launchctl print "$DOMAIN/$LABEL" 2>/dev/null)" || break
    pid="$(awk '$1 == "pid" && $2 == "=" && $3 ~ /^[1-9][0-9]*$/ { print $3; exit }' <<< "$state")"
    if [[ -n "$pid" && "$pid" == "$previous_pid" && -f "$STAGING/ready" && ! -L "$STAGING/ready" &&
          "$(cat "$STAGING/ready")" == "$pid" ]]; then
        plutil -remove EnvironmentVariables.NOTCHISLAND_READY_ID "$PLIST"
        committed=yes
        echo "Notcha is running and will start at login."
        exit 0
    fi
    previous_pid="$pid"
    sleep 0.35
done
if [[ -z "${state:-}" ]]; then
    fail "Notcha exited during startup. Check General → Login Items & Extensions, then reopen Setup."
fi
fail "The island or a built-in service did not become ready. Connect a display and check General → Login Items & Extensions before retrying."
