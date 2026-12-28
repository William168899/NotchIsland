import AppKit
import SwiftUI

// Offscreen only. Render the production view with simulated status values,
// and send clicks directly to its panel. No consent request can be dispatched.
@MainActor func runIslandChecks() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    precondition(Bundle.main.bundleIdentifier != "com.local.notchisland")
    NSApp.applicationIconImage = NSImage(contentsOfFile: "Notcha-Titanium.png")!
    var tools = ToolSetupStatus()
    tools.update(.snapPaste, response: Data("ready|permission".utf8))
    tools.update(.study, response: Data(StudyAnswerStatus.unavailable.rawValue.utf8))
    let first = tools.rows(online: [.study, .snapPaste], study: .screenPermission, guidance: "Screen Recording")
    let music = GuideRow.musicRows(players: [.music: .closed, .spotify: .denied], requesting: nil,
                                   youtubeInstalled: true, hasAccess: false, canSeek: false,
                                   testing: false, audioWorked: false)
    let extra = GuideRow.extras(location: .notDetermined, local: false, askingLocation: false,
                                camera: .notDetermined, checkingCamera: false, events: .notDetermined,
                                enabled: false, waiting: false, downloads: false)
    precondition(first.count == 4 && music.count == 4 && extra.count == 5)
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.13)) }
    func exercise(_ page: GuidePage, _ rows: [GuideRow], _ variant: String,
                  message: String? = nil, action: GuideRow.Action = .none, height: CGFloat = 600) {
        var selection: GuidePage?
        var performed: GuideRow.Action?
        var closed = false
        let root = GuideContent(page: page, rows: rows, message: message, noticeAction: action,
                                select: { selection = $0 }, perform: { performed = $0 }, finish: { closed = true })
        let view = NSHostingView(rootView: root)
        view.sizingOptions = []
        let frame = NSRect(x: -6000, y: -6000, width: 550, height: height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: page == .music ? .aqua : .darkAqua)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.orderBack(nil)
        defer { panel.close() }
        settle()
        view.layoutSubtreeIfNeeded()
        precondition(view.bounds.size == frame.size)
        if let directory = ProcessInfo.processInfo.environment["GUIDE_RENDER"] {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            let file = URL(fileURLWithPath: directory).appendingPathComponent(variant + ".png")
            try! rep.representation(using: .png, properties: [:])!.write(to: file)
        }
        func click(_ x: CGFloat, _ y: CGFloat) {
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: true)
            panel.sendEvent(event(.leftMouseDown))
            if let up = panel.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
                panel.sendEvent(up)
            }
            settle()
        }
        func check(_ ok: Bool, _ label: String) {
            guard ok else { print("FAIL \(variant) \(label)"); exit(1) }
        }
        click(481, 60)
        click(478, 176)
        check(performed == nil, "How to use shows help instead of requesting access")
        if let directory = ProcessInfo.processInfo.environment["GUIDE_RENDER"] {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            let file = URL(fileURLWithPath: directory).appendingPathComponent(variant + "-help.png")
            try! rep.representation(using: .png, properties: [:])!.write(to: file)
        }
        click(481, 60)
        click(478, 176)
        check(performed == rows.first?.action, "first feature")
        if action != .none {
            click(482, height - 82)
            check(performed == action, "troubleshooting")
        }
        click(70, height - 28)
        check(page == .tools ? closed : selection == GuidePage(rawValue: page.rawValue - 1), "finish later/back")
        selection = nil
        closed = false
        click(491, height - 28)
        check(page == .extras ? closed : selection == GuidePage(rawValue: page.rawValue + 1), "continue/done")
        print("PASS \(variant) buttons and navigation")
    }
    tools.update(.snapPaste, response: Data("ready|off".utf8))
    tools.update(.clipboard, response: Data("firstCopy".utf8))
    tools.update(.study, response: Data("planReady".utf8))
    let ready = tools.rows(online: Set(Companion.allCases), study: .ready,
                           guidance: "Press ⌃⌥R, then drag around a question.")
    exercise(.tools, ready, "ready")
    exercise(.tools, first, "features")
    exercise(.music, music, "music", message: "No music detected. Play a song and check Screen & System Audio Recording, then test again.", action: .privacy("ScreenCapture"))
    exercise(.extras, extra, "extras")
    exercise(.tools, first, "small-display", message: "Allow screen recording for Margin Study, then return to setup.", action: .privacy("ScreenCapture"), height: 455)
}
