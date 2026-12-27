import AppKit
import CoreAudio

// Run with the installed Safari YT Music app open. Only inspect process metadata.
@MainActor func runIslandChecks() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    DispatchQueue.global().async {
        guard let y = BeatRoute.resolve(.youtube) else { print("No verified route. Open the YT Music web app and try again."); exit(5) }
        let tap = y.tapDescription()
        guard !tap.isExclusive, tap.isPrivate, tap.processes == y.objects,
              !y.objects.isEmpty, tap.muteBehavior == .unmuted else { exit(6) }
        if #available(macOS 26.0, *) {
            precondition(tap.bundleIDs.isEmpty && !tap.isProcessRestoreEnabled)
        }
        print("PASS verified YT Music route, \(y.objects.count) specific Core Audio objects. No shared WebKit tap, no other sources, no capture started.")
        if let native = BeatRoute.resolve(.music) {
            precondition(native.bundle == "com.apple.Music" && native.owner != y.owner && Set(native.objects).isDisjoint(with: y.objects))
            print("PASS Apple Music and YT Music use separate sources.")
        }
        exit(0)
    }
    RunLoop.main.run()
}
