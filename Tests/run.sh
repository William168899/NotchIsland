#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchChecks.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
if [[ "${1:-}" == --guide-window ]]; then
    swiftc -parse-as-library FeatureSetup.swift Tests/GuideLaunchChecks.swift -o "$work/guide-launch"
    NOTCHISLAND_SUITE=1 NOTCHISLAND_SETUP_ID="$(uuidgen)" "$work/guide-launch"
    swiftc -D ISLAND_CHECKS *.swift Tests/GuideWindowChecks.swift -o "$work/guide-checks"
    "$work/guide-checks"
    exit 0
fi
if [[ "${1:-}" == --menu-bar ]]; then
    # Run the settings UI in a separate preferences domain.
    swiftc -D ISLAND_CHECKS *.swift Tests/MenuBarChecks.swift -o "$work/menu-checks"
    "$work/menu-checks"
    "$work/menu-checks" --restore
    swiftc -swift-version 5 -D NOTCHISLAND_EMBEDDED Suite/SnapPaste/Interface.swift \
        Tests/SnapPasteControls/main.swift -o "$work/snap-controls"
    "$work/snap-controls"
    exit 0
fi
if [[ "${1:-}" == --beat-route ]]; then
    # Optional metadata check. No process tap is started.
    swiftc -D ISLAND_CHECKS *.swift Tests/BeatRouteCheck.swift -o "$work/beat-route"
    "$work/beat-route"
    exit 0
fi
if [[ "${1:-}" == --youtube-window ]]; then
    swiftc -D ISLAND_CHECKS *.swift Tests/YouTubeSeekWindow.swift -o "$work/seek-window"
    "$work/seek-window"
    exit 0
fi
if [[ "${1:-}" == --study-window ]]; then
    # Opt-in GUI test. Limit ScreenCaptureKit to a window owned by this process.
    swiftc -parse-as-library -D STUDY_CAPTURE_CHECKS -D NOTCHISLAND_EMBEDDED -swift-version 5 Suite/MarginStudy/*.swift \
        Tests/StudySelfCapture.swift -o "$work/study-window"
    "$work/study-window"
    exit 0
fi
swiftc -D ISLAND_CHECKS main.swift StudyReader.swift IslandTools.swift IslandCamera.swift IslandChat.swift ChatLogin.swift IslandActivities.swift ActivitySources.swift LiveActivityView.swift Companions.swift IslandClipboard.swift AirPods.swift YouTubeMusic.swift IslandStartup.swift FeatureSetup.swift \
    Tests/Checks.swift Tests/ActivityChecks.swift Tests/CompanionChecks.swift Tests/GuideChecks.swift Tests/StartupChecks.swift -o "$work/checks"
"$work/checks" "$@"
if [[ $# -eq 0 ]]; then
    swiftc -swift-version 5 -warnings-as-errors Suite/SnapPaste/{Capture,Watcher,PasteKey}.swift \
        Tests/SnapPaste/main.swift -o "$work/snap-checks"
    "$work/snap-checks"
    swiftc -parse-as-library -D STUDY_CAPTURE_CHECKS -D NOTCHISLAND_EMBEDDED -swift-version 5 Suite/MarginStudy/*.swift \
        Tests/StudyCaptureChecks.swift -o "$work/study-checks"
    "$work/study-checks"
fi
