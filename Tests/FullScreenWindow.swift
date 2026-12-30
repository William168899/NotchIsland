import AppKit
import SwiftUI

// Run against a real, transparent panel with synthetic pointer locations and
// a silent model. Don't launch companions, open a camera or control a player.
@MainActor func runIslandChecks() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    precondition(Bundle.main.bundleIdentifier != "com.local.notchisland")
    guard let screen = NSScreen.screens.first else { preconditionFailure("Need a desktop") }
    let top = NSPoint(x: screen.frame.midX, y: screen.frame.maxY)
    let inside = NSPoint(x: top.x, y: top.y - 75)
    let outside = NSPoint(x: top.x, y: top.y - 402)
    let model = Model(forLyricsCheck: ())
    model.musicAppOpen = true
    model.playing = true
    model.title = "Test"
    model.art = NSImage(size: NSSize(width: 32, height: 32))
    model.pos = 25
    model.dur = 390
    model.clipboardPinned = true
    model.visiblePageWidth = 504
    model.visiblePageHeight = 344
    let delegate = AppDelegate(model: model, refreshOnOpen: { _ in })
    let panel = NotchPanel(contentRect: NSRect(x: top.x - 282, y: top.y - 368, width: 564, height: 368),
                           styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.backgroundColor = .clear
    panel.ignoresMouseEvents = true
    panel.orderBack(nil)
    defer { panel.close() }
    delegate.panel = panel
    delegate.configureStudy()
    delegate.collapsedRect = NSRect(x: top.x - 144, y: top.y - 1, width: 288, height: 2)
    delegate.dragRect = NSRect(x: top.x - 144, y: top.y - 36, width: 288, height: 38)
    delegate.idleHoverRect = NSRect(x: top.x - 50, y: top.y - 1, width: 100, height: 2)
    delegate.pageRect = panel.frame
    func hidden() {
        precondition(model.overlayHidden && !model.expanded && model.page == .home)
        precondition(panel.alphaValue == 0 && panel.ignoresMouseEvents && !panel.canBecomeKey)
        precondition(panel.isVisible && panel.contentView != nil && panel.screen != nil)
        precondition(delegate.study.preview == nil)
    }
    var time = 10.0
    func reveal() {
        time += 1
        delegate.update(at: inside, buttons: 0, now: time)
        delegate.update(at: top, buttons: 0, now: time + 0.1)
        delegate.update(at: top, buttons: 0, now: time + 0.27)
        hidden()
        delegate.update(at: top, buttons: 0, now: time + 0.28)
        precondition(model.expanded && !model.overlayHidden)
        precondition(panel.alphaValue == 1 && !panel.ignoresMouseEvents)
        delegate.update(at: inside, buttons: 0, now: time + 0.34)
        precondition(model.expanded)
    }
    delegate.setOpen(true)
    model.dropOn = true
    model.airDropOn = true
    delegate.update(at: outside, buttons: 0, now: time)
    delegate.update(at: outside, buttons: 0, now: time + 0.1)
    precondition(!model.receivingFiles && !model.expanded && panel.ignoresMouseEvents)
    delegate.setOpen(true)
    model.page = .clipboard
    delegate.update(at: outside, buttons: 0, now: time)
    precondition(model.expanded && model.clipboardPinned)
    model.dropOn = true
    model.airDropOn = true
    delegate.applyFullScreen(true)
    precondition(!model.receivingFiles)
    hidden()
    delegate.setOpen(true) // A timer or setup shortcut cannot reveal the panel.
    hidden()
    model.dropOn = true
    delegate.update(at: outside, buttons: 0, now: time)
    hidden()
    precondition(!model.receivingFiles)
    let studyAllowed = StudyLink.allowed && delegate.study.previewsEnabled
    delegate.study.updateResult("answer", title: "24", detail: "18 + 6", announce: true)
    hidden()
    for page in [IslandPage.home, .clipboard, .chat, .camera, .weather] {
        reveal()
        if studyAllowed { precondition(delegate.study.preview != nil) }
        model.page = page
        delegate.study.refreshPresentation()
        delegate.update(at: outside, buttons: 0, now: time + 0.50)
        hidden()
    }
    delegate.applyFullScreen(false)
    precondition(!model.overlayHidden && panel.alphaValue == 1 && model.clipboardPinned)
    if studyAllowed { precondition(delegate.study.preview != nil) }
    precondition(model.playing && model.pos == 25 && model.hasTrack && model.art != nil)
    delegate.study.close()
    model.musicAppOpen = false
    model.fullScreen = true
    delegate.setOpen(false)
    hidden()
    reveal()
    delegate.update(at: outside, buttons: 0, now: time + 0.50)
    hidden()
    delegate.applyFullScreen(true)
    model.fullScreen = false
    hidden()
    delegate.applyFullScreen(false)
    precondition(!model.overlayHidden && !model.expanded && panel.alphaValue == 1)
    print("PASS panel transparency, click-through, startup readiness, hover, pinned pages, preview and nested fullscreen")
    checkSeekBar()
    checkPlayerWindows()
    checkUpdateCard()
}

// Deliver gestures only to our offscreen panel. An empty app name also
// prevents a completed drag from sending a command to a real player.
@MainActor private func checkSeekBar() {
    let panel = NSPanel(contentRect: NSRect(x: -6000, y: -6000, width: 400, height: 64),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    let model = Model(forLyricsCheck: ())
    var song = Track(app: "", title: "Demo", artist: "Artist", playing: false, pos: 2, dur: 90,
                     key: "a", musicLyrics: "[00:00]Local")
    model.applyForLyricsCheck(song)
    let host = NSHostingView(rootView: SeekBar(model: model, height: 32).frame(width: 400, height: 64))
    host.sizingOptions = []
    panel.contentView = host
    panel.orderBack(nil)
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12)) }
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat) {
        let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 32), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        panel.sendEvent(event)
        settle()
    }
    settle()
    mouse(.leftMouseDown, 120)
    mouse(.leftMouseDragged, 280)
    precondition(model.scrubProgress == 0.7)
    mouse(.leftMouseUp, 280)
    precondition(model.scrubProgress == nil)
    mouse(.leftMouseDown, 150)
    mouse(.leftMouseDragged, 200)
    precondition(model.scrubProgress == 0.5)
    song.key = "b"
    model.applyForLyricsCheck(song)
    settle()
    mouse(.leftMouseDragged, 320)
    precondition(model.scrubProgress == nil)
    mouse(.leftMouseUp, 320)
    precondition(model.scrubProgress == nil)
    mouse(.leftMouseDown, 100)
    mouse(.leftMouseDragged, 300)
    precondition(model.scrubProgress == 0.75)
    panel.contentView = NSView()
    settle()
    precondition(model.scrubProgress == nil)
    print("PASS SwiftUI seek preview on mouse-up, same-title song replacement and disappearing controls")
}

// Render both production layouts with original test text and a generated
// cover. Check the real AppKit regions instead of assuming fixed coordinates.
@MainActor private func checkPlayerWindows() {
    let suite = "PlayerWindows." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    for key in ["activities.updates", "activities.timers", "activities.airPods"] { prefs.set(false, forKey: key) }
    let activities = IslandActivities(prefs: prefs)
    let model = Model(forLyricsCheck: ())
    model.musicAppOpen = true
    model.openNowPlaying()
    let sky = Color(red: 0.12, green: 0.21, blue: 0.36)
    let light = Color(red: 0.99, green: 0.67, blue: 0.50)
    let art = ImageRenderer(content: ZStack {
        LinearGradient(colors: [sky, .indigo, light, sky], startPoint: .topLeading, endPoint: .bottomTrailing)
        Circle().fill(LinearGradient(colors: [.white, light], startPoint: .top, endPoint: .bottom))
            .frame(width: 278).offset(x: 55, y: -68)
        ForEach(0..<7, id: \.self) { index in
            Ellipse().fill(sky.opacity(0.33 + 0.09 * Double(index)))
                .frame(width: 1550, height: 425)
                .rotationEffect(.degrees(Double(index % 2 == 0 ? -12 : 9)))
                .offset(x: CGFloat(index % 2 == 0 ? 170 : -200), y: 212 + CGFloat(index) * 46)
        }
    }.frame(width: 700, height: 700).clipped()).nsImage!
    let words = """
    [00:00]A little before morning
    [00:05]Lights along the pier
    [00:11]The last ferry turns
    [00:17]The rooftops catch the sun
    [00:24]A window opens wide
    [00:30]The city starts to move
    [00:36]I take the long way home
    [00:42]Over the river
    [00:48]<00:48>The <00:49>sky <00:50>turns <00:52>gold
    [00:54]One street at a time
    [01:00]Above the garden walls
    [01:07]A soft and quiet glow
    [01:13]The first train pulls away
    [01:19]The harbor wakes again
    [01:25]Beyond the water
    [01:31]A day begins
    """
    model.applyForLyricsCheck(Track(app: "", title: "First Light", artist: "Sample Track", playing: false,
        pos: 51, dur: 206, key: "fixture", musicLyrics: words, artFetched: true, art: art, palette: .sample(art)))
    func show<V: View>(_ view: V, _ name: String, _ width: CGFloat, _ height: CGFloat) {
        let root = NSHostingView(rootView: view)
        root.sizingOptions = []
        let panel = NSPanel(contentRect: NSRect(x: -6000, y: -6000, width: width, height: height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = root
        panel.orderBack(nil)
        defer { panel.contentView = nil; panel.close() }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.65))
        root.layoutSubtreeIfNeeded()
        func regions(_ view: NSView) -> [PlaybackRegion.Marker] {
            if let area = view as? PlaybackRegion.Marker { return [area] }
            return view.subviews.flatMap { regions($0) }
        }
        let markers = regions(root)
        let volume = markers.filter { $0.kind == .volume }
        precondition(!volume.isEmpty)
        for target in volume {
            let rect = target.convert(target.bounds, to: nil)
            precondition(rect.width >= 26 && rect.height >= 24 && root.bounds.contains(rect))
            for x in [rect.minX + 6, rect.midX, rect.maxX - 6] {
                precondition(PlaybackRegion.Marker.at(CGPoint(x: x, y: rect.midY), in: panel) === target)
            }
            print("PASS", name, "volume region", rect)
        }
        if name == "player" || name == "player-sound" {
            precondition(volume.count == 3)
            let speaker = volume.first { $0.bounds.width == 30 }!
            let y = speaker.convert(speaker.bounds, to: nil).midY
            precondition(PlaybackRegion.Marker.at(NSPoint(x: width / 2, y: y), in: panel)?.kind == .volume)
            precondition(PlaybackRegion.Marker.at(NSPoint(x: width / 2, y: y + 44), in: panel) == nil)
        }
        if name == "sound" || name == "home" || name == "timer" {
            let middle = NSPoint(x: width / 2, y: volume.last!.convert(volume.last!.bounds, to: nil).midY)
            if name == "timer" { precondition(PlaybackRegion.Marker.at(middle, in: panel) == nil) }
            else { precondition(PlaybackRegion.Marker.at(middle, in: panel)?.kind == .volume) }
            return
        }
        guard let bar = markers.first(where: { $0.kind == .timeline }) else { fatalError("Missing timeline in " + name) }
        let frame = bar.convert(bar.bounds, to: nil)
        precondition(frame.width >= 140 && frame.height >= 16 && root.bounds.contains(frame))
        let hit = PlaybackRegion.Marker.at(CGPoint(x: frame.midX, y: frame.midY), in: panel)
        precondition(hit === bar)
        precondition(PlaybackRegion.Marker.at(CGPoint(x: frame.midX, y: frame.maxY + 3), in: panel) == nil)
        if let directory = ProcessInfo.processInfo.environment["GUIDE_RENDER"] {
            let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
            root.cacheDisplay(in: root.bounds, to: rep)
            let file = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
            try! rep.representation(using: .png, properties: [:])!.write(to: file)
        }
        print("PASS", name, "visible seek area", frame)
    }
    model.expanded = true
    let weather = IslandWeather(prefs: prefs, shortcut: { "64°F and Partly Cloudy" })
    weather.select(nil, useApple: true)
    let timer = IslandTimer()
    let sound = IslandSoundPanel()
    let island = IslandView(m: model, study: IslandStudy(), activities: activities, companions: CompanionCenter(),
        g: Geo(notchH: 32, notchW: 160), timer: timer, sound: sound, shelf: IslandShelfPanel(),
        camera: IslandCamera(), weather: weather)
    show(island.background(LinearGradient(colors: [sky, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)), "player", 570, 240)
    sound.pinned = true
    show(island, "player-sound", 570, 240)
    sound.pinned = false
    model.showNormalNotch()
    show(island, "home", 570, 240)
    sound.pinned = true
    show(island, "sound", 570, 240)
    sound.pinned = false
    timer.pinned = true
    show(island, "timer", 570, 240)
    timer.pinned = false
    model.openNowPlaying()
    model.expanded = false
    model.fullScreen = true
    let full = FullLyricsView(m: model, activities: activities, onClose: {})
    show(full, "fullscreen", 1200, 760)
    show(full, "compact", 680, 460)
}

// Render the same window content in a disposable process. No click can
// install anything from this test, and no request goes to the network.
@MainActor private func checkUpdateCard() {
    var cancelledChecks = 0
    let cancellable = UpdateWindow(installed: "2.1.0", cancelCheck: { cancelledChecks += 1 }) {}
    for stage in [UpdateWindow.Phase.checking, .downloading(0.4), .verifying] {
        precondition(cancellable.begin() && cancellable.phase == .checking)
        NSApp.windows.first { $0.title == "Notcha Updates" }?.setFrameOrigin(NSPoint(x: -6500, y: -6500))
        cancellable.displayForChecks(stage)
        cancellable.dismiss()
        precondition(!cancellable.phase.busy)
    }
    precondition(cancelledChecks == 1 && cancellable.begin())
    cancellable.displayForChecks(.current)
    cancellable.dismiss()
    print("PASS cancel and reopen during update check, transfer and verification")
    var retried = false
    let controller = UpdateWindow(installed: "2.1.0") { retried = true }
    controller.receive(nil)
    precondition(controller.phase == .current)
    let tag = "v2.1.1"
    let url = "https://github.com/William168899/Notcha/releases/download/\(tag)/"
    func asset(_ name: String, _ size: Int) -> ReleaseAsset {
        ReleaseAsset(name: name, size: size, state: "uploaded", browser_download_url: url + name,
                     digest: "sha256:" + String(repeating: "a", count: 64))
    }
    controller.receive(IslandRelease(assets: [], tag_name: tag, draft: false, prerelease: false))
    guard case .failed = controller.phase else { preconditionFailure("Missing signature offered for installation") }
    controller.act()
    precondition(retried)
    let items = [asset(UpdateTrust.archive, 10_588_465), asset(UpdateTrust.signature, 72)]
    controller.receive(IslandRelease(assets: items, tag_name: tag, draft: false, prerelease: false))
    precondition(controller.phase == .ready("2.1.1", 10_588_465))
    let offer = controller.phase
    if let path = ProcessInfo.processInfo.environment["NOTCHA_TEST_SETUP"] {
        // Use only a disposable copy of a packaged test installer. Never launch it.
        let staged = UpdateHandoff()
        try! staged.create()
        defer { staged.discard() }
        try! FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: staged.setup)
        let identity = UpdateHandoff.identity(staged.setup)!
        let receipt = try! staged.approve(from: "2.1.0", to: "2.1.1")
        controller.refusedLaunchForChecks(staged, identity: identity)
        try! receipt.close()
        precondition(controller.phase == .review("2.1.1"))
        controller.receive(IslandRelease(assets: items, tag_name: tag, draft: false, prerelease: false))
        precondition(controller.phase == .review("2.1.1"))
        try! FileManager.default.removeItem(at: staged.setup)
        controller.act()
        guard case .failed = controller.phase else { preconditionFailure("Revealed missing installer") }
        controller.receive(IslandRelease(assets: items, tag_name: tag, draft: false, prerelease: false))
        precondition(controller.phase == offer)
        print("PASS blocked launch, review on repeated checks, and missing installer recovery")
    }
    let icon = NSApp.applicationIconImage
    if let sample = NSImage(contentsOfFile: "Notcha-Titanium.png") { NSApp.applicationIconImage = sample }
    defer { NSApp.applicationIconImage = icon }
    let stages: [(String, UpdateWindow.Phase)] = [
        ("offer", offer), ("review", .review("2.1.1")), ("checking", .checking), ("latest", .current), ("progress", .downloading(0.65)),
        ("verify", .verifying), ("installing", .restarting), ("invalid", .failed(UpdateFailure.integrity.localizedDescription))
    ]
    for (name, phase) in stages {
        controller.displayForChecks(phase)
        for dark in [true, false] {
            let root = NSHostingView(rootView: UpdateCard(controller: controller).environment(\.colorScheme, dark ? .dark : .light))
            let rect = NSRect(x: -6500, y: -6500, width: 430, height: 286)
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.isReleasedWhenClosed = false
            panel.contentView = root
            panel.orderBack(nil)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
            root.layoutSubtreeIfNeeded()
            precondition(root.fittingSize.width == rect.width && root.fittingSize.height == rect.height)
            if let directory = ProcessInfo.processInfo.environment["GUIDE_RENDER"] {
                let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
                root.cacheDisplay(in: root.bounds, to: rep)
                let file = URL(fileURLWithPath: directory).appendingPathComponent("update-" + name + (dark ? "-dark" : "") + ".png")
                try! rep.representation(using: .png, properties: [:])!.write(to: file)
            }
            panel.contentView = nil
            panel.close()
        }
    }
    print("PASS native updater, missing signature, retry, install offer and all eight stages in light and dark appearances")
}
