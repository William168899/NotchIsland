import AppKit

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
}
