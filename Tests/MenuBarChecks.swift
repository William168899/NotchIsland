import AppKit
import SwiftUI

// Run as a disposable test executable, never in the installed app's defaults
// domain. The second invocation checks that hiding survives a process restart.
@MainActor func runIslandChecks() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    precondition(Bundle.main.bundleIdentifier != "com.local.notchisland")
    let bar = IslandMenuBar()
    let item = bar.item
    let restore = CommandLine.arguments.contains("--restore")
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.16)) }
    settle()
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
                  : "PASS removable capsule, hide switch, menu retained and Done")
}
