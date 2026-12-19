#!/bin/bash
# Usage: ./install.sh          -> build + start now + auto-start at login
#        ./install.sh remove   -> stop + remove auto-start
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
BIN="$HOME/Applications/NotchIsland"
LABEL="com.local.notchisland"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
UID_NUM="$(id -u)"

if [ "$1" = "remove" ]; then
  launchctl bootout "gui/$UID_NUM" "$PLIST" 2>/dev/null || true
  rm -f "$PLIST" "$BIN"
  echo "Removed. NotchIsland will no longer start at login."
  exit 0
fi

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"

echo "Building..."
STAGING="$(mktemp -d "$HOME/Applications/.notchisland.XXXXXXXX")"
trap 'rm -rf -- "$STAGING"' EXIT
swiftc -O "$DIR/main.swift" "$DIR/StudyReader.swift" -o "$STAGING/NotchIsland"
mv -f "$STAGING/NotchIsland" "$BIN"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string></array>
  <key>MachServices</key><dict><key>com.local.notchisland.study</key><true/></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
</dict>
</plist>
EOF

launchctl bootout "gui/$UID_NUM" "$PLIST" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$PLIST"

echo "Done. NotchIsland is running and will start at every login."
