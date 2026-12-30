#!/bin/bash
# These tests require a window server. They use only generated, app-owned views.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(stat -f %u /dev/console)" != "$(id -u)" ]]; then
    echo "No active desktop for this user. Run bash Tests/desktop.sh in a logged-in Mac session."
    [[ "${1:-}" != --required ]] || exit 1
    exit 0
fi
for check in guide-window mirror-window menu-bar youtube-window study-view activity-window fullscreen-window update-launch; do
    bash Tests/run.sh "--$check"
done
