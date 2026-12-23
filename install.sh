#!/bin/bash
# Source install: bash install.sh. The downloadable Setup app supplies a built executable.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
BIN="$HOME/Applications/NotchIsland"
LABEL="com.local.notchisland"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

fail() { echo "$*" >&2; exit 1; }

# Do not replace unrelated files or follow a symlink at either destination.
if [[ -e "$PLIST" || -L "$PLIST" || -e "$BIN" || -L "$BIN" ]]; then
    [[ -f "$PLIST" && ! -L "$PLIST" && ! -L "$BIN" && ! -d "$BIN" ]] &&
        [[ "$(plutil -extract Label raw -o - "$PLIST")" == "$LABEL" ]] &&
        [[ "$(plutil -extract ProgramArguments.0 raw -o - "$PLIST")" == "$BIN" ]] ||
        fail "An existing file conflicts with NotchIsland. Check $BIN and $PLIST before continuing."
fi

case "${1:-}" in
    remove)
        if [[ -f "$PLIST" ]]; then
            launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
            rm -f "$PLIST" "$BIN"
        fi
        echo "NotchIsland removed."
        exit 0 ;;
    --prebuilt)
        [[ -x "${2:-}" ]] || fail "The installer is incomplete. Download a fresh copy."
        codesign --verify --strict "$2" ;;
    "") ;;
    *) fail "Usage: bash install.sh [remove]" ;;
esac

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
STAGING="$(mktemp -d "$HOME/Applications/.notchisland.XXXXXXXX")"
trap 'rm -rf -- "$STAGING"' EXIT
if [[ "${1:-}" == --prebuilt ]]; then
    cp "$2" "$STAGING/NotchIsland"
    chmod 755 "$STAGING/NotchIsland"
    codesign --verify --strict "$STAGING/NotchIsland"
else
    echo "Building..."
    swiftc -O "$DIR/main.swift" "$DIR/StudyReader.swift" "$DIR/IslandTools.swift" "$DIR/IslandChat.swift" "$DIR/ChatLogin.swift" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$DIR/packaging/Player.plist" -o "$STAGING/NotchIsland"
fi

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

# Keep the previous installation until the new login job starts successfully.
if [[ -f "$PLIST" ]]; then
    cp "$PLIST" "$STAGING/previous.plist"
    if [[ -f "$BIN" ]]; then cp -p "$BIN" "$STAGING/previous"; fi
    launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
fi
restore_previous() {
    rm -f "$PLIST" "$BIN"
    if [[ -f "$STAGING/previous" ]]; then
        mv "$STAGING/previous" "$BIN"
        mv "$STAGING/previous.plist" "$PLIST"
        launchctl bootstrap "$DOMAIN" "$PLIST" || true
    fi
}
if ! mv -f "$STAGING/NotchIsland" "$BIN" ||
   ! mv -f "$STAGING/job.plist" "$PLIST" ||
   ! launchctl bootstrap "$DOMAIN" "$PLIST"; then
    restore_previous
    fail "Could not start NotchIsland. Check Login Items in System Settings and try again."
fi
# launchctl can accept a job even when its executable immediately crashes.
sleep 1
if ! launchctl print "$DOMAIN/$LABEL" | grep -Eq '^[[:space:]]*pid = [0-9]+'; then
    launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
    restore_previous
    fail "NotchIsland exited during startup. Check Login Items in System Settings before trying again."
fi
echo "NotchIsland is running and will start at login."
