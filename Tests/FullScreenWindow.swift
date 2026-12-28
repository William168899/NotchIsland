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
    model.page = .clipboard
    delegate.update(at: outside, buttons: 0, now: time)
    precondition(model.expanded && model.clipboardPinned)
    delegate.applyFullScreen(true)
    hidden()
    delegate.setOpen(true) // A timer or setup shortcut cannot reveal the panel.
    hidden()
    model.dropOn = true
    delegate.update(at: outside, buttons: 0, now: time)
    hidden()
    model.dropOn = false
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
