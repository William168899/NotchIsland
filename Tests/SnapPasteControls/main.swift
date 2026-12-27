import AppKit

// Exercise the controls menu on our own test window, with a synthetic menu and
// no screenshot watcher, keyboard shortcut, clipboard, or login item.
final class ControlsProbe: NSObject, NSMenuDelegate {
    private(set) var openings = 0
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: "Pause SnapPaste", action: nil, keyEquivalent: "")
    }
    func menuWillOpen(_ menu: NSMenu) {
        openings += 1
        let stop = Timer(timeInterval: 0.08, repeats: false) { _ in menu.cancelTrackingWithoutAnimation() }
        RunLoop.main.add(stop, forMode: .common)
    }
}

_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)
let probe = ControlsProbe()
let menu = NSMenu()
menu.delegate = probe
let setup = SetupWindow(controls: menu)
let window = setup.window!
window.setFrameOrigin(CGPoint(x: -4900, y: -4900))
let background = window.contentView!
let controls = background.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Controls" }!
var done = false
setup.configure(title: "Ready for screenshots", body: "Press ⇧⌘4 to select an area or ⇧⌘3 for the full screen. After the screenshot saves, paste it with Control-V or Command-V in an app that accepts images.", detail: "Watching for screenshots", color: .systemGreen, main: "Done", secondary: nil) { done = true }
window.orderBack(nil)
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.22))
precondition(background.bounds.contains(controls.frame))
for neighbor in background.subviews where neighbor !== controls && !neighbor.isHidden {
    precondition(!neighbor.frame.intersects(controls.frame))
}
if let folder = ProcessInfo.processInfo.environment["MENU_TEST_RENDER"],
   let rep = background.bitmapImageRepForCachingDisplay(in: background.bounds) {
    background.cacheDisplay(in: background.bounds, to: rep)
    try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:folder).appendingPathComponent("snap-window.png"))
}
for n in 1...2 {
    controls.performClick(nil)
    precondition(probe.openings == n && menu.item(withTitle: "Pause SnapPaste") != nil)
}
background.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Done" }!.performClick(nil)
precondition(done)
setup.close()
print("PASS SnapPaste Controls opens its menu twice, avoids other controls and preserves the primary action.")
