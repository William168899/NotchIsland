import AppKit

// Quartz uses display-relative *points* in global top-down coordinates.
// Match the screen containing the island, even if another screen has focus.
enum FullScreenDisplay {
    static let desktop = Int(CGWindowLevelForKey(.desktopWindow))
    static let desktopIcons = Int(CGWindowLevelForKey(.desktopIconWindow))

    struct Window {
        let frame: CGRect
        let layer: Int
        let pid: pid_t
        let alpha: Double

        init(_ frame: CGRect, layer: Int = 0, pid: pid_t = 1, alpha: Double = 1) {
            self.frame = frame
            self.layer = layer
            self.pid = pid
            self.alpha = alpha
        }

        init?(_ info: [String: Any]) {
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            self.init(frame, layer: layer, pid: pid, alpha: info[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    struct Snapshot {
        let screen: CGRect
        let inset: CGFloat
        let menuHeight: CGFloat
        let presentation: Bool
        let singleDisplay: Bool
        let frontPID: pid_t?
        let ownPID: pid_t
        let windows: [Window]

        // Look at the front window of the presenting process before applying
        // global presentation flags. A second monitor can be in another Space.
        var presentationOnScreen: Bool {
            guard presentation else { return false }
            if singleDisplay { return true }
            guard let frontPID, frontPID != ownPID else { return false }
            guard let front = windows.first(where: {
                $0.pid == frontPID && $0.layer >= 0 && $0.alpha > 0 &&
                $0.frame.width >= 160 && $0.frame.height >= 120
            }) else { return false }
            return screen.contains(CGPoint(x: front.frame.midX, y: front.frame.midY))
        }

        func active(bundleID: (pid_t) -> String?) -> Bool {
            guard screen.width > 0, screen.height > 0 else { return false }
            if presentationOnScreen { return true }
            let top = screen.minY
            let menuEdge = max(inset + 1, menuHeight)
            var desktopPresent = false
            var backdrop = false
            var wallpaper = false
            var managerBackground = false
            var visibleDesktopIcons = false
            var topStrips = [Window]()
            var menuWindows = [Window]()
            var tallApp = false
            var elevatedPlayer = false
            for window in windows {
                let r = window.frame
                guard window.pid != ownPID, !r.isEmpty,
                      r.intersects(screen), screen.contains(CGPoint(x: r.midX, y: r.midY)) else { continue }
                let across = abs(r.minX - screen.minX) <= 2 && abs(r.maxX - screen.maxX) <= 2
                let reachesBottom = abs(r.maxY - screen.maxY) <= 2
                let gap = r.minY - top
                let edge = abs(gap) <= 2
                // A full-screen toolbar is its own window. When the user
                // works on another monitor, Safari can keep the wallpaper
                // surface, lose the presentation flags, and start the video
                // exactly at the desktop menu divider. The toolbar can fade
                // to alpha zero while remaining in the on-screen list.
                if window.layer == 0, r.width >= 160, (20...46).contains(r.height),
                   abs(gap - inset) <= 2 || abs(gap - menuEdge) <= 2 {
                    topStrips.append(window)
                    continue
                }
                guard window.alpha > 0 else { continue }
                if window.layer < 0 {
                    guard across, reachesBottom, edge, abs(window.layer - desktop) <= 32 else { continue }
                    if window.layer == desktop { desktopPresent = true }
                    if window.layer == desktop + 1 { backdrop = true }
                    // A widget or wallpaper utility can keep a desktop-level
                    // surface visible in a full-screen Space on recent macOS.
                    let owner = bundleID(window.pid)
                    if owner == "com.apple.wallpaper.agent" { wallpaper = true }
                    if window.layer == desktopIcons && (owner == "com.apple.finder" || owner == "com.apple.WindowManager") {
                        visibleDesktopIcons = true
                    }
                    if window.layer == desktop + 1 && owner == "com.apple.WindowManager" {
                        managerBackground = true
                    }
                    continue
                }
                guard reachesBottom, gap >= -2, gap <= max(menuEdge + 2, 42) else { continue }
                let id = bundleID(window.pid)
                switch id {
                case "com.apple.dock", "com.apple.WindowManager", "com.apple.wallpaper.agent",
                     "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.WindowServer",
                     "com.local.marginstudy", "com.local.notchisland": continue
                default: break
                }
                guard r.width >= min(160, screen.width * 0.2) else { continue }
                // Safari and other video players use separate, sometimes
                // elevated windows. A normal zoomed app starts a point below
                // the camera strip. Keep this distinction at Retina scales.
                let toCamera = inset > 0 && gap >= inset - 2 && gap <= inset + 0.5
                if across && (edge || toCamera) { return true }
                if across && window.layer > 0 && abs(gap - menuEdge) <= 2 { elevatedPlayer = true }
                if window.layer == 0 && abs(gap - menuEdge) <= 2 { menuWindows.append(window) }
                tallApp = true
            }
            if elevatedPlayer { return true }
            guard tallApp, backdrop, !visibleDesktopIcons else { return false }
            // Covers Split View and the "always show menu bar" setting.
            if !wallpaper && (!desktopPresent || managerBackground) { return true }
            // The strip must belong to the same app, on this display, with
            // the same horizontal bounds. A maximized desktop window, menu
            // bar or unrelated floating panel by itself isn't evidence.
            return menuWindows.contains { app in
                topStrips.contains { bar in
                    app.pid == bar.pid && abs(app.frame.minX - bar.frame.minX) <= 2 &&
                    abs(app.frame.maxX - bar.frame.maxX) <= 2
                }
            }
        }
    }

    @MainActor static func isActive(on screen: NSScreen) -> Bool? {
        let options = NSApp.currentSystemPresentationOptions
        let presentation = options.contains(.fullScreen) || options.contains([.hideDock, .hideMenuBar])
        let single = NSScreen.screens.count == 1
        if presentation && single { return true }
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let info = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
              !info.isEmpty else { return nil }
        let display = CGDisplayBounds(number.uint32Value)
        guard !display.isEmpty else { return nil }
        let sample = Snapshot(screen: display, inset: screen.safeAreaInsets.top,
                              menuHeight: screen.frame.maxY - screen.visibleFrame.maxY,
                              presentation: presentation, singleDisplay: single,
                              frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                              ownPID: getpid(), windows: info.compactMap(Window.init))
        var owners = [pid_t: String]()
        return sample.active { pid in
            if let id = owners[pid] { return id }
            let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
            owners[pid] = id
            return id
        }
    }
}

// Space animations briefly report neither window at its final coordinates.
// Hide immediately on entry. Require an additional clear reading on exit.
struct FullScreenState {
    private(set) var active = false
    private var clearSince: TimeInterval?
    var confirmingExit: Bool { clearSince != nil }

    mutating func observe(_ sample: Bool?, at now: TimeInterval) {
        guard let sample else { clearSince = nil; return }
        if sample {
            active = true
            clearSince = nil
        } else if active {
            if let since = clearSince {
                if now - since >= 0.16 { active = false; clearSince = nil }
            } else {
                clearSince = now
            }
        }
    }
}
