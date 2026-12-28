import AppKit
import SwiftUI

// Run as a disposable test executable, never in the installed app's defaults
// domain. The second invocation checks that hiding survives a process restart.
@MainActor func runIslandChecks() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    precondition(Bundle.main.bundleIdentifier != "com.local.notchisland")
    if IslandMenuBar.usesSystemMenuControls {
        if !CommandLine.arguments.contains("--restore") { checkIconSettings() }
        return
    }
    let bar = IslandMenuBar()
    let item = bar.item
    let restore = CommandLine.arguments.contains("--restore")
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.16)) }
    settle()
    precondition(item.autosaveName == "Notcha" && item.button?.toolTip == "Notcha")
    precondition(item.behavior.contains(.removalAllowed))
    precondition(!item.behavior.contains(.terminationOnRemoval))
    precondition(item.menu === bar.menu && item.button?.image != nil)
    precondition(bar.menu.item(withTitle: "Settings…")?.action == #selector(IslandMenuBar.showSettings))
    precondition(bar.menu.item(withTitle: "Set Up Features…")?.action == #selector(IslandMenuBar.showGuide))
    guard item.isVisible != restore else {
        print("Unexpected initial visibility", item.isVisible, "restore", restore)
        exit(2)
    }
    var closed = false
    var opened = false
    bar.onSetup = { opened = true }
    let view = NSHostingView(rootView: MenuBarSettings(item: item, setup: bar.showGuide) { closed = true })
    let size = view.fittingSize
    print("Settings size", size)
    precondition(size.width == 400 && (145...250).contains(size.height))
    let frame = CGRect(origin: CGPoint(x: -6000, y: -6000), size: size)
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.contentView = view
    panel.orderBack(nil)
    settle()
    view.layoutSubtreeIfNeeded()
    if let folder = ProcessInfo.processInfo.environment["MENU_TEST_RENDER"],
       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        let file = URL(fileURLWithPath: folder).appendingPathComponent(restore ? "hidden.png" : "visible.png")
        try! rep.representation(using: .png, properties: [:])!.write(to: file)
    }
    func click(_ x: CGFloat, fromTop y: CGFloat) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: size.height - y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        panel.sendEvent(event(.leftMouseDown))
        if let up = panel.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
            panel.sendEvent(up)
        }
        settle()
    }
    click(318, fromTop: 49)
    guard item.isVisible == restore else { print("The switch failed to toggle"); exit(3) }
    precondition(item.menu === bar.menu && bar.menu.item(withTitle: "Settings…") != nil)
    click(90, fromTop: size.height - 31)
    guard opened else { print("Settings could not reopen setup"); exit(5) }
    click(345, fromTop: size.height - 31)
    guard closed else { print("Done did not close the view"); exit(4) }
    panel.close()
    UserDefaults.standard.synchronize()
    print(restore ? "PASS hidden on relaunch, switch restored icon and menu"
                  : "PASS removable icon, hide switch, menu retained and Done")
}

// Test modern and legacy controls without registering another menu bar app.
// Local clicks stay inside the offscreen fixture, including Open Menu Bar.
@MainActor private func checkIconSettings() {
    let mark = IslandMenuBar.menuIcon()
    precondition(mark.isTemplate && mark.size == NSSize(width: 18, height: 18))
    NSApp.applicationIconImage = NSImage(contentsOfFile: "Notcha-Titanium.png")!
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)) }
    for mode in ["hidden", "allowed", "legacy", "legacy-off"] {
        let modern = mode == "hidden" || mode == "allowed"
        let wasVisible = mode == "allowed" || mode == "legacy"
        var chosen: Bool?
        var openCount = 0, setupCount = 0, closeCount = 0
        let visible = Binding(get: { wasVisible }, set: { chosen = $0 })
        let controls = MenuBarControls(visible: visible, systemManaged: modern,
                                      openSystemSettings: { openCount += 1 },
                                      setup: { setupCount += 1 }, close: { closeCount += 1 })
        let view = NSHostingView(rootView: controls)
        let size = view.fittingSize
        precondition(size.width == 400 && (145...260).contains(size.height))
        let frame = CGRect(origin: CGPoint(x: -6000, y: -6000), size: size)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.orderBack(nil)
        defer { panel.close() }
        settle()
        view.layoutSubtreeIfNeeded()
        if let folder = ProcessInfo.processInfo.environment["GUIDE_RENDER"] {
            func save(_ source: NSView, _ filename: String) {
                let rep = source.bitmapImageRepForCachingDisplay(in: source.bounds)!
                source.cacheDisplay(in: source.bounds, to: rep)
                let url = URL(fileURLWithPath: folder).appendingPathComponent(filename + ".png")
                try! rep.representation(using: .png, properties: [:])!.write(to: url)
            }
            save(view, "settings-" + mode)
            if mode == "allowed" {
                for dark in [false, true] {
                    let icon = NSImageView(frame: NSRect(x: 0, y: 0, width: 32, height: 28))
                    icon.wantsLayer = true
                    icon.layer?.backgroundColor = (dark ? NSColor.black : .white).cgColor
                    icon.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    icon.image = mark
                    icon.contentTintColor = dark ? .white : .black
                    view.addSubview(icon)
                    settle()
                    save(icon, dark ? "mark-dark" : "mark-light")
                    icon.removeFromSuperview()
                }
            }
        }
        func click(_ x: CGFloat, _ top: CGFloat) {
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: size.height - top),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                    clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: true)
            panel.sendEvent(event(.leftMouseDown))
            if let up = panel.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
                panel.sendEvent(up)
            }
            settle()
        }
        click(304, 52)
        if mode == "allowed" { precondition(openCount == 1 && chosen == nil) }
        else { precondition(openCount == 0 && chosen == !wasVisible) }
        click(80, size.height - 31)
        click(345, size.height - 31)
        precondition(setupCount == 1 && closeCount == 1)
        print("PASS menu icon settings", mode)
    }
}

