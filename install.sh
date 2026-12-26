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

case "$mode" in
    remove)
        if exists "$PLIST"; then
            launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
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
        "$DIR/IslandChat.swift" "$DIR/ChatLogin.swift" "$DIR/IslandActivities.swift" "$DIR/ActivitySources.swift" "$DIR/LiveActivityView.swift" -o "$bundle/Contents/MacOS/NotchIsland"
    swift "$DIR/packaging/Icon.swift" "$bundle/Contents/Resources/NotchIsland.icns"
    codesign --force --sign - "$bundle"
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
  <key>MachServices</key><dict><key>com.local.notchisland.study</key><true/></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
</dict>
</plist>
PLIST
plutil -insert ProgramArguments.0 -string "$BIN" "$STAGING/job.plist"

# Stage the replacement before stopping the old app. If startup fails,
# put its exact binary (or bundle), compatibility link and login item back.
rollback() {
    local code=$?
    trap - EXIT
    if [[ "$code" -ne 0 ]]; then
        if [[ -f "$STAGING/old.plist" || "$fresh" == yes ]]; then
            if [[ -f "$PLIST" ]]; then
                launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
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
    launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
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
launchctl bootstrap "$DOMAIN" "$PLIST" || fail "Could not start NotchIsland. Check Login Items in System Settings."
sleep 1
if ! launchctl print "$DOMAIN/$LABEL" | grep -Eq '^[[:space:]]*pid = [0-9]+'; then
    fail "NotchIsland exited during startup. Check Login Items in System Settings before trying again."
fi
echo "NotchIsland is running and will start at login."
