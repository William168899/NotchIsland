# One manifest for the local installer, packaged app and checks. Paths may contain spaces.
source_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
strict_flags=(-swift-version 5 -strict-concurrency=complete -warnings-as-errors)
host_sources=()
for source_name in main PlaybackScroll LyricSearch LyricMatch PlayerReader StudyReader IslandTools IslandCamera IslandChat ChatLogin IslandActivities \
    ActivitySources UpdateTrust UpdateHandoff UpdatePackage UpdateWindow LiveActivityView CompanionWire Companions IslandClipboard AirPods YouTubeMusic IslandStartup IslandFullscreen FeatureSetup; do
    host_sources+=("$source_root/$source_name.swift")
done
shared_sources=("$source_root/CompanionWire.swift" "$source_root/Suite/Shared/NotchLink.swift"
                "$source_root/Suite/Shared/ClipboardPrivacy.swift")
setup_sources=("$source_root/packaging/Setup.swift" "$source_root/UpdateHandoff.swift")
