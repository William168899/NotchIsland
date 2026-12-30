import SwiftUI
import AppKit

// Render only this offscreen island, with generated art and simulated data.
// No external players, files, camera or display capture are used.
@MainActor func runIslandChecks() {
    if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--mock-progress" {
        let file = URL(fileURLWithPath: CommandLine.arguments[2])
        let progress = Progress(totalUnitCount: 1000)
        progress.kind = .file
        progress.fileURL = file
        progress.fileOperationKind = .downloading
        progress.completedUnitCount = 370
        progress.publish()
        RunLoop.main.run(until: Date().addingTimeInterval(1.8))
        progress.completedUnitCount = 870
        RunLoop.main.run(until: Date().addingTimeInterval(1.8))
        progress.unpublish()
        return
    }
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    if !CommandLine.arguments.contains("--dark") { try! checkPublishedProgress() }
    let domain = "Notcha.ActivityWindow." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    for key in ["activities.updates", "activities.airPods", "activities.calendar"] {
        prefs.set(false, forKey: key)
    }
    let model = Model(forLyricsCheck: ())
    model.musicAppOpen = false
    var audio = BluetoothOutputs()
    let headphones = HeadphoneMonitor(outputs: { audio }, registerListeners: false,
                                     makeReport: { WindowHeadphoneReport() })
    let activities = IslandActivities(prefs: prefs, headphones: headphones)
    let g = Geo(notchH: 32, notchW: CommandLine.arguments.contains("--wide") ? 239 : 190)
    let island = IslandView(m: model, study: IslandStudy(), activities: activities,
                            companions: CompanionCenter(), g: g, timer: IslandTimer(),
                            shelf: IslandShelfPanel(), camera: IslandCamera(), weather: IslandWeather(prefs: prefs))
    let root = island.frame(width: 564, height: 360, alignment: .top)
        .background(Color(white: CommandLine.arguments.contains("--dark") ? 0.045 : 0.72))
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                .fill(.black).frame(width: g.notchW, height: g.notchH)
                .allowsHitTesting(false)
        }
    let host = NSHostingView(rootView: root)
    host.sizingOptions = []
    let panel = NSPanel(contentRect: NSRect(x: -6000, y: -6000, width: 564, height: 360),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.contentView = host
    panel.orderBack(nil)
    defer { panel.close() }
    func rest(_ t: Double = 0.62) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    @discardableResult func snapshot(_ name: String, _ height: Int = 92, delay: Double = 0.62) -> NSBitmapImageRep {
        rest(delay)
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let directory = ProcessInfo.processInfo.environment["GUIDE_RENDER"] {
            let scale = bitmap.pixelsWide / 564
            let image = bitmap.cgImage!.cropping(to: CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: height * scale))!
            let variant = CommandLine.arguments.contains("--dark") ? "dark-" : ""
            let url = URL(fileURLWithPath: directory).appendingPathComponent("activity-" + variant + name + ".png")
            try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
        }
        return bitmap
    }
    func blueCount(_ bitmap: NSBitmapImageRep, y: Range<Int>) -> Int {
        let scale = bitmap.pixelsWide / 564
        var result = 0
        for x in (210*scale)..<(354*scale) {
            for row in (y.lowerBound*scale)..<(y.upperBound*scale) {
                guard let color = bitmap.colorAt(x: x, y: row)?.usingColorSpace(.sRGB) else { continue }
                if color.blueComponent > 0.65 && color.blueComponent > color.redComponent + 0.25 {
                    result += 1
                }
            }
        }
        return result / (scale * scale)
    }
    let start = Date()
    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    func update(_ bytes: Int64, _ total: Int64?, _ instant: Double) {
        let sample = DownloadSample(path: URL(fileURLWithPath: "/fixture/Field Notes.zip.download"),
                                    bytes: bytes, total: total, inode: 1)
        activities.downloadsChanged(.init(active: [sample]), now: at(instant))
    }
    rest(0.2)
    update(400, 1000, 0)
    let announcement = snapshot("start")
    precondition(blueCount(announcement, y: 56..<71) > 40, "The visible card needs a progress bar")
    activities.tick(power: nil, now: at(6))
    let compact = snapshot("compact", 55)
    let initialPixels = blueCount(compact, y: 32..<40)
    precondition(initialPixels > 80 && initialPixels < 240, "The blue bar should sit below the closed notch")
    update(870, 1000, 70)
    let late = snapshot("progress", 55)
    precondition(blueCount(late, y: 32..<40) > initialPixels + 85 && activities.current == nil)
    model.otherAppFullScreen = true
    precondition(blueCount(snapshot("hidden", 55), y: 32..<40) == 0, "A fullscreen app must have a clear view")
    model.otherAppFullScreen = false
    model.expanded = true
    let details = snapshot("open", 135)
    precondition(blueCount(details, y: 105..<116) > 100, "Hover reveals download details")
    model.expanded = false
    model.musicAppOpen = true
    model.title = "Sample"
    model.playing = true
    model.dur = 210
    model.clock.sync(remaining: 171, at: Date(), playing: false)
    let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
        NSColor(srgbRed: 0.27, green: 0.55, blue: 0.92, alpha: 1).setFill()
        rect.fill()
        return true
    }
    model.art = image
    model.palette = .sample(image)
    snapshot("playing", 55)
    model.expanded = true
    snapshot("player", 270)
    model.expanded = false
    rest()
    update(920000, nil, 75)
    snapshot("unknown", 55)
    let finish = IslandActivity(kind: .downloaded, id: "done", title: "Field Notes.zip", reading: "100%",
                                progress: 1, action: .reveal(URL(fileURLWithPath: "/fixture/Field Notes.zip")))
    activities.downloadsChanged(.init(completion: finish), now: at(80))
    snapshot("finished", delay: 1.0)
    precondition(activities.current == finish && activities.transfer == nil)
    activities.tick(power: nil, now: at(86))
    precondition(blueCount(snapshot("idle", 55), y: 32..<40) == 0, "Nothing should remain after completion")
    func battery(_ level: Int, _ second: Double, connected: Bool = false) {
        activities.tick(power: IslandPower(percent: level, connected: connected, charging: connected), now: at(second))
    }
    battery(21, 90)
    battery(20, 91)
    snapshot("low", 58)
    battery(2, 110)
    snapshot("critical", 58)
    battery(2, 120, connected: true)
    snapshot("charging", 58)
    battery(3, 124)
    let timer = IslandCountdown(label: "Tea", remaining: 8, deadline: at(140))
    activities.timersChanged([timer], now: at(132))
    snapshot("timer", 58)
    activities.timersChanged([], now: at(142))
    prefs.set(true, forKey: "activities.airPods")
    activities.refreshHeadphones()
    let renamed = BluetoothRoute(uid: "11-22-33-44-55-66:output", name: "Daily")
    audio = BluetoothOutputs(devices: [renamed], selected: renamed)
    headphones.tick(.distantFuture)
    snapshot("airpods", 132, delay: 1)
    precondition(activities.current?.headphones?.family == "AirPods Pro")
    precondition(activities.current?.headphones?.levels == PodLevels(left: 78, right: 79, caseLevel: 43))
    audio = BluetoothOutputs()
    headphones.tick(.distantFuture)
    precondition(activities.current?.headphones == nil)
    headphones.stop()

    // Sample the glass between the top-left controls and the physical notch.
    // These frames use the real Home layout, with no audio or external player.
    func warmth(_ image: NSBitmapImageRep) -> CGFloat {
        let scale = image.pixelsWide / 564
        let left = Int((564 - g.idleWidth) / 2)
        var difference: CGFloat = 0
        for x in ((left + 59) * scale)..<((left + 79) * scale) {
            for y in (9 * scale)..<(24 * scale) {
                let pixel = image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                difference += pixel.redComponent - pixel.blueComponent
            }
        }
        return difference / CGFloat(20 * 15 * scale * scale)
    }
    model.showNormalNotch()
    model.expanded = true
    let blue = warmth(snapshot("home-blue", 100))
    let cover = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
        NSColor(srgbRed: 0.94, green: 0.18, blue: 0.25, alpha: 1).setFill()
        rect.fill()
        return true
    }
    model.title = "Another Sample"
    model.art = cover
    model.palette = .sample(cover)
    let red = warmth(snapshot("home-red", 100))
    model.playing = false
    let paused = warmth(snapshot("home-paused", 100))
    model.playing = true
    let resumed = warmth(snapshot("home-resumed", 100))
    precondition(blue < paused - 0.04 && red > paused + 0.04 && abs(resumed - red) < 0.04,
                 "Home should follow the cover and return to graphite on pause")
    precondition(!model.showsNowPlaying && model.beatSource(studyOpen: false, reduceMotion: false) == nil)
    print("PASS Home follows blue and red artwork, pause and resume without opening Now Playing")
    print("PASS rendered download progress, closed notch, full-screen hiding, hover, player, completion, alerts and AirPods")
}

// No "AirPods" name or manual popup. Match a live audio route to its Bluetooth report.
private final class WindowHeadphoneReport: HeadphoneReport {
    func read(_ route: BluetoothRoute) -> HeadphoneSnapshot? {
        let data = Data("""
        {"SPBluetoothDataType":[{"device_connected":[{"Daily":{
          "device_address":"11:22:33:44:55:66", "device_productID":"0x2027", "device_vendorID":"0x004C",
          "device_batteryLevelLeft":"78%", "device_batteryLevelRight":"79%", "device_batteryLevelCase":"43%"
        }}]}]}
        """.utf8)
        return route.snapshot(in: data)
    }
    func cancel() {}
}

// Cross-process fixture for a browser posting its byte counts to Finder.
// Filesystem progress stays unchanged until after the browser unpublishes.
@MainActor private func checkPublishedProgress() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let file = folder.appendingPathComponent("Progress.zip.crdownload")
    var readings = [DownloadSnapshot]()
    let observer = DownloadFolderObserver(folder: folder) { if let value = $0 { readings.append(value) } }
    observer.start()
    defer { observer.setPaused(true) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    try Data(count: 16).write(to: file)
    let sender = Process()
    sender.executableURL = Bundle.main.executableURL!
    sender.arguments = ["--mock-progress", file.path]
    try sender.run()
    defer { if sender.isRunning { sender.terminate() } }
    let end = Date().addingTimeInterval(8)
    while sender.isRunning && Date() < end {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    precondition(!sender.isRunning && sender.terminationStatus == 0)
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let percentages = readings.compactMap { $0.card?.reading }
    precondition(percentages.contains("37%") && percentages.contains("87%"), "Missing published progress \(percentages)")
    precondition(readings.last?.card?.progress == 0.87 && readings.allSatisfy { $0.completion == nil })
    try fm.moveItem(at: file, to: file.deletingPathExtension())
    let stop = Date().addingTimeInterval(3)
    while readings.last?.completion == nil && Date() < stop {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    precondition(readings.last?.completion?.kind == .downloaded && readings.last?.active == [])
    print("PASS real macOS progress subscription, 37% to 87%, early unpublish, verified rename")
}
