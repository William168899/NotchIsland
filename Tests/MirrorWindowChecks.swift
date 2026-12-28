import AppKit
import CoreVideo
import SwiftUI

// Neither the camera nor system brightness is accessed. The mock surface
// exercises the same AppKit / SwiftUI layering as the real live view.
@MainActor private final class MirrorFeed: CameraFeed {
    let preview = CALayer()
    let supportsTracking = true
    func start(_ update: @escaping @MainActor @Sendable (IslandCamera.Phase) -> Void) {
        preview.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.14, blue: 0.21, alpha: 1).cgColor
        update(.live)
    }
    func stop() {}
    func setTrackingEnabled(_ enabled: Bool) {}
}

@MainActor func runIslandChecks() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let key = "mirror-test." + UUID().uuidString
    let prefs = UserDefaults(suiteName: key)!
    defer { prefs.removePersistentDomain(forName: key) }
    prefs.set(100, forKey: "camera.lightPercent")
    let camera = IslandCamera(authorization: { .authorized }, preferences: prefs, makeFeed: { MirrorFeed() })
    camera.open()
    defer { camera.stop() }
    var closed = false
    let shape = UnevenRoundedRectangle(bottomLeadingRadius: 27, bottomTrailingRadius: 27, style: .continuous)
    let root = CameraPage(camera: camera, notchHeight: 32) { closed = true }
        .frame(width: 504, height: 344).clipShape(shape)
    let host = NSHostingView(rootView: root)
    host.sizingOptions = []
    let panel = NSPanel(contentRect: NSRect(x: -6000, y: -6000, width: 504, height: 344),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.contentView = host
    panel.orderBack(nil)
    defer { panel.close() }
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25)) }
    func check(_ ok: Bool, _ label: String) {
        if !ok { print("FAIL mirror " + label); exit(1) }
    }
    func snapshot(_ name: String) {
        settle()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        // Compare points away from the controls. The center must stay clear.
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        func red(_ x: Int, _ y: Int) -> CGFloat {
            bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.redComponent
        }
        let center = red(width / 2, height / 2)
        check(center < 0.25, "center stays clear")
        let margin = Int(24 * host.window!.backingScaleFactor)
        check(red(margin, height / 2) < 0.25 && red(width - margin, height / 2) < 0.25,
              "no light beyond the 24-point margin")
        for value in [red(3, height / 2), red(width - 4, height / 2),
                      red(width / 2, 2), red(width / 2, height - 3)] {
            check(value < 0.25, "no illuminated border")
        }
        guard let directory = ProcessInfo.processInfo.environment["GUIDE_RENDER"] else { return }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("mirror-" + name + ".png")
        try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
    func click(_ x: CGFloat, _ y: CGFloat) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        panel.sendEvent(event(.leftMouseDown))
        if let up = panel.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
            panel.sendEvent(up)
        }
        settle()
    }
    let originalFrame = panel.frame
    func checkDisplay() {
        check(panel.frame == originalFrame, "the mirror keeps the same bounds")
        check(!NSApp.windows.contains {
            $0 !== panel && $0.isVisible && $0.frame.width > 504 && $0.frame.height > 344
        }, "no light window covers the desktop")
    }
    snapshot("default")
    checkDisplay()
    func marker(_ view: NSView) -> ControlScrollInput.Marker? {
        if let found = view as? ControlScrollInput.Marker { return found }
        for child in view.subviews { if let found = marker(child) { return found } }
        return nil
    }
    check(marker(host) == nil, "mirror leaves scrolling alone")
    click(437, 328)
    check(!camera.trackingEnabled, "tracking")
    click(468, 328)
    check(closed, "close")
    camera.stop()
    checkDisplay()
    print("PASS unlit mirror, tracking and close")

    // Exercise Home and Now Playing with no external apps, location or audio.
    prefs.set(false, forKey: "activities.updates")
    prefs.set(false, forKey: "activities.timers")
    prefs.set(false, forKey: "activities.airPods")
    let timer = IslandTimer()
    let model = Model(forLyricsCheck: ())
    model.musicAppOpen = false
    model.expanded = true
    let island = IslandView(m: model, study: IslandStudy(), activities: IslandActivities(prefs: prefs),
                            companions: CompanionCenter(), g: Geo(notchH: 32, notchW: 160),
                            timer: timer, shelf: IslandShelfPanel(), camera: camera,
                            weather: IslandWeather(prefs: prefs))
    let islandHost = NSHostingView(rootView: island)
    islandHost.sizingOptions = []
    panel.contentView = islandHost
    func preview(_ name: String) {
        settle()
        let bitmap = islandHost.bitmapImageRepForCachingDisplay(in: islandHost.bounds)!
        islandHost.cacheDisplay(in: islandHost.bounds, to: bitmap)
        let scale = bitmap.pixelsWide / 504
        // The orange countdown is visible without entering the timer controls.
        let x = (name == "player" ? 37 : 106) * scale
        let y = (name == "player" ? 188 : 58) * scale
        var digits = 0
        for i in (x - 20 * scale)..<(x + 20 * scale) {
            for j in (y - 6 * scale)..<(y + 6 * scale) {
                if let pixel = bitmap.colorAt(x: i, y: j)?.usingColorSpace(.sRGB),
                   pixel.redComponent > 0.65 && pixel.blueComponent < 0.45 { digits += 1 }
            }
        }
        check(digits >= 8, name + " countdown rendered")
        if let directory = ProcessInfo.processInfo.environment["GUIDE_RENDER"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("timer-" + name + ".png")
            try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
        }
    }
    timer.start(seconds: 10859)
    preview("long")
    timer.toggle()
    preview("paused")
    timer.start(seconds: 95)
    model.musicAppOpen = true
    model.openNowPlaying()
    settle()
    preview("player")
    check(timer.displayTimer?.running == true && timer.timers.count == 2, "selected timer")
    model.expanded = false
    settle()
    check(timer.customMinutes == 0 && timer.customSeconds == 0 && !timer.adding, "dismiss editor")
    model.expanded = true
    model.showNormalNotch()
    settle()
    preview("home")
    check(timer.timers.count == 2, "reopen preserves timers")
    print("PASS Home and Now Playing countdown, pause, long duration and reopen")
}
