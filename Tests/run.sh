#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source packaging/sources.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchChecks.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
if [[ "${1:-}" == --player-performance ]]; then
    swiftc -O -D ISLAND_CHECKS -D PREPARED_COVERS "${host_sources[@]}" Tests/PlayerPerformance.swift -o "$work/player-performance"
    "$work/player-performance"
    exit 0
fi
if [[ "${1:-}" == --mirror-window ]]; then
    swiftc -D ISLAND_CHECKS "${host_sources[@]}" Tests/MirrorWindowChecks.swift -o "$work/mirror-window"
    "$work/mirror-window"
    exit 0
fi
if [[ "${1:-}" == --update-launch ]]; then
    swiftc "${strict_flags[@]}" -parse-as-library UpdateHandoff.swift Tests/UpdateLaunchChecks.swift -o "$work/launch-check"
    "$work/launch-check"
    exit 0
fi
if [[ "${1:-}" == --activity-window ]]; then
    swiftc -D ISLAND_CHECKS "${host_sources[@]}" Tests/ActivityWindow.swift -o "$work/activity-window"
    "$work/activity-window"
    "$work/activity-window" --dark --wide
    exit 0
fi
if [[ "${1:-}" == --fullscreen-window ]]; then
    swiftc -D ISLAND_CHECKS "${host_sources[@]}" Tests/FullScreenWindow.swift -o "$work/fullscreen-window"
    "$work/fullscreen-window"
    exit 0
fi
if [[ "${1:-}" == --guide-window ]]; then
    swiftc -parse-as-library CompanionWire.swift FeatureSetup.swift Tests/GuideLaunchChecks.swift -o "$work/guide-launch"
    NOTCHISLAND_SUITE=1 NOTCHISLAND_SETUP_ID="$(uuidgen)" "$work/guide-launch"
    swiftc -D ISLAND_CHECKS "${host_sources[@]}" Tests/GuideWindowChecks.swift -o "$work/guide-checks"
    "$work/guide-checks"
    exit 0
fi
if [[ "${1:-}" == --menu-bar ]]; then
    # Run the settings UI in a separate preferences domain.
    swiftc -D ISLAND_CHECKS "${host_sources[@]}" Tests/MenuBarChecks.swift -o "$work/menu-checks"
    "$work/menu-checks"
    "$work/menu-checks" --restore
    swiftc -swift-version 5 -D NOTCHISLAND_EMBEDDED Suite/SnapPaste/Interface.swift \
        Tests/SnapPasteControls/main.swift -o "$work/snap-controls"
    "$work/snap-controls"
    exit 0
fi
if [[ "${1:-}" == --beat-route ]]; then
    # Optional metadata check. No process tap is started.
    swiftc -D ISLAND_CHECKS "${host_sources[@]}" Tests/BeatRouteCheck.swift -o "$work/beat-route"
    "$work/beat-route"
    exit 0
fi
if [[ "${1:-}" == --youtube-window ]]; then
    swiftc -D ISLAND_CHECKS "${host_sources[@]}" Tests/YouTubeSeekWindow.swift -o "$work/seek-window"
    "$work/seek-window"
    exit 0
fi
if [[ "${1:-}" == --study-window || "${1:-}" == --study-view ]]; then
    # Opt-in GUI test. Limit ScreenCaptureKit to a window owned by this process.
    swiftc -parse-as-library -D STUDY_CAPTURE_CHECKS -D NOTCHISLAND_EMBEDDED -swift-version 5 "${shared_sources[@]}" Suite/MarginStudy/*.swift \
        Tests/StudySelfCapture.swift -o "$work/study-window"
    if [[ "$1" == --study-view ]]; then "$work/study-window" --own-view; else "$work/study-window"; fi
    exit 0
fi
swiftc -D ISLAND_CHECKS "${host_sources[@]}" \
    Tests/Checks.swift Tests/PlayerChecks.swift Tests/ActivityChecks.swift Tests/CompanionChecks.swift Tests/GuideChecks.swift Tests/StartupChecks.swift Tests/FullScreenChecks.swift -o "$work/checks"
"$work/checks" "$@"
if [[ $# -eq 0 ]]; then
    swiftc "${strict_flags[@]}" -parse-as-library -D SETUP_CHECKS "${setup_sources[@]}" Tests/SetupChecks.swift -o "$work/setup-checks"
    "$work/setup-checks"
    swiftc "${strict_flags[@]}" -parse-as-library UpdateTrust.swift UpdateHandoff.swift UpdatePackage.swift Tests/UpdateChecks.swift -o "$work/update-checks"
    "$work/update-checks"
    swiftc -swift-version 5 -warnings-as-errors Suite/SnapPaste/{Capture,Watcher}.swift \
        Tests/SnapPaste/main.swift -o "$work/snap-checks"
    "$work/snap-checks"
    swiftc -parse-as-library -swift-version 5 -D NOTCHISLAND_EMBEDDED -D CLIP_INTEGRATION "${shared_sources[@]}" \
        Suite/ClipboardHistory/main.swift Suite/SnapPaste/Capture.swift -o "$work/clip-integration"
    "$work/clip-integration" --self-test
    swiftc -parse-as-library -D STUDY_CAPTURE_CHECKS -D NOTCHISLAND_EMBEDDED -swift-version 5 "${shared_sources[@]}" Suite/MarginStudy/*.swift \
        Tests/StudyCaptureChecks.swift -o "$work/study-checks"
    "$work/study-checks"
fi
