import AppKit

// Coordinates here are Quartz points on a MacBook with a second, rotated
// screen. All fixtures are synthetic. No window listing or player is needed.
@MainActor func checkFullScreenDisplay() {
    typealias W = FullScreenDisplay.Window
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let portrait = CGRect(x: 1512, y: -938, width: 1080, height: 1920)
    let desktop = FullScreenDisplay.desktop
    let backdrop = W(laptop, layer: desktop + 1, pid: 50)
    let desktopItem = W(laptop, layer: desktop, pid: 51)
    let wallpaper = W(laptop, layer: desktop - 2, pid: 52)
    let desktopLayers = [backdrop, desktopItem, wallpaper]
    let icons = W(laptop, layer: FullScreenDisplay.desktopIcons, pid: 50)
    let toolbarBounds = CGRect(x: 0, y: 32, width: 1512, height: 33)
    let toolbar = W(toolbarBounds)
    let normal = W(CGRect(x: 0, y: 33, width: 1512, height: 949))
    let app = W(CGRect(x: 0, y: 32, width: 1512, height: 950))
    let movie = W(CGRect(x: -1, y: 31.5, width: 1514, height: 951), layer: 3, pid: 31)
    let other = W(portrait, pid: 22)
    let tiled = [W(CGRect(x: 0, y: 33, width: 741, height: 949)),
                 W(CGRect(x: 748, y: 33, width: 764, height: 949), pid: 2)]
    func detect(_ windows: [W], display: CGRect? = nil, presentation: Bool = false,
                single: Bool = false, front: pid_t = 1) -> Bool {
        let external = display == portrait
        let snapshot = FullScreenDisplay.Snapshot(screen: display ?? laptop, inset: external ? 0 : 32,
            menuHeight: external ? 30 : 33, presentation: presentation, singleDisplay: single,
            frontPID: front, ownPID: 99, windows: windows)
        return snapshot.active { pid in
            switch pid {
            case 50: return "com.apple.WindowManager"
            case 52: return "com.apple.wallpaper.agent"
            case 60: return "com.local.marginstudy"
            case 61: return "com.apple.dock"
            default: return nil
            }
        }
    }
    precondition(!detect([normal] + desktopLayers))
    // A fullscreen Safari movie on the laptop while another app has
    // focus on the rotated screen. The wallpaper and desktop item survive.
    let secondApp = W(CGRect(x: 1512, y: -908, width: 1080, height: 1833), pid: 22)
    let activeMovie = [secondApp, toolbar, normal] + desktopLayers
    precondition(detect(activeMovie, front: 22))
    precondition(!detect(activeMovie, display: portrait, front: 22))
    let rotatedStrip = W(CGRect(x: 1512, y: -938, width: 1080, height: 30), pid: 22)
    let rotatedPlayer = W(CGRect(x: 1512, y: -908, width: 1080, height: 1890), pid: 22)
    let rotatedLayers = [rotatedStrip, W(portrait, layer: desktop + 1, pid: 50),
                         W(portrait, layer: desktop, pid: 51), W(portrait, layer: desktop - 2, pid: 52)]
    // A maximized app on this display also leaves 57 points for the Dock.
    precondition(!detect([secondApp] + rotatedLayers, display: portrait))
    let rotatedMovie = [rotatedPlayer] + rotatedLayers
    precondition(detect(rotatedMovie + [normal], display: portrait, front: 1))
    precondition(!detect(rotatedMovie + [normal] + desktopLayers, front: 1))
    precondition(!detect([W(toolbarBounds), W(normal.frame, alpha: 0)] + desktopLayers))
    precondition(!detect([toolbar, normal, W(laptop, layer: desktop + 1, pid: 50, alpha: 0), wallpaper]))
    precondition(!detect([toolbar, W(laptop, layer: desktop + 1, pid: 50)]))
    precondition(detect([normal, W(toolbarBounds, alpha: 0)] + desktopLayers))
    precondition(!detect([normal, W(toolbarBounds, pid: 2)] + desktopLayers))
    precondition(!detect([normal, W(toolbarBounds, layer: 24)] + desktopLayers))
    precondition(!detect([normal, W(toolbarBounds.insetBy(dx: 20, dy: 0))] + desktopLayers))
    precondition(!detect(activeMovie + [icons], front: 22))
    precondition(!detect([normal, toolbar]))
    precondition(!detect([normal, backdrop, desktopItem, icons]))
    precondition(detect(tiled + [W(CGRect(x: 0, y: 32, width: 741, height: 33))] + desktopLayers))
    print("PASS inactive Safari video with visible wallpaper, matching strip, split pane and regular desktop exclusions")
    precondition(!detect([W(laptop, pid: 99), W(laptop, pid: 60), W(laptop, pid: 61), W(laptop, alpha: 0)]))
    precondition(detect([app] + desktopLayers) && detect([movie] + desktopLayers))
    for level in [0, 1, 3, 8, 24, 25, 101, 1000] {
        precondition(detect([W(laptop, layer: level)] + desktopLayers))
    }
    precondition(detect([normal, backdrop, desktopItem]))
    precondition(detect(tiled + [backdrop]))
    precondition(!detect(tiled + desktopLayers))
    precondition(!detect([other, normal] + desktopLayers, presentation: true, front: 22))
    precondition(detect([other, normal] + desktopLayers, display: portrait))
    precondition(detect([normal, other] + desktopLayers, presentation: true))
    precondition(detect([], presentation: true, single: true))
    precondition(!detect([W(CGRect(x: 60, y: 80, width: 952, height: 780))] + desktopLayers))
    precondition(!detect([W(CGRect(x: 0, y: 33, width: 1512, height: 850)), backdrop]))
    precondition(detect([W(CGRect(x: 1512, y: -938, width: 1080, height: 1920), layer: 4)], display: portrait))
    precondition(!detect([W(CGRect(x: 1512, y: -908, width: 1080, height: 1890))], display: portrait))

    var state = FullScreenState()
    state.observe(true, at: 10)
    state.observe(false, at: 10.06)
    precondition(state.active && state.confirmingExit)
    state.observe(nil, at: 10.25)
    precondition(state.active && !state.confirmingExit)
    state.observe(false, at: 10.3)
    state.observe(true, at: 10.4)
    precondition(state.active && !state.confirmingExit)
    state.observe(false, at: 11)
    state.observe(false, at: 11.18)
    precondition(!state.active && !state.confirmingExit)
    print("PASS native, video, raised player, tiled, maximized desktop, secondary display and Space transitions")

    var fileDrag = FileDragSession(change: 12)
    var checks = 0, types = 0, sequence = 12
    func checkSequence() -> Int { checks += 1; return sequence }
    func checkTypes() -> Bool { types += 1; return true }
    func receivesFile(_ pressed: Bool, began: Bool = false, over: Bool = true) -> Bool {
        fileDrag.hasFiles(pressed: pressed, began: began, targeting: over,
                          change: checkSequence(), hasFile: checkTypes())
    }
    for _ in 0..<500 { precondition(!receivesFile(false)) }
    precondition(checks == 0 && types == 0)
    precondition(!receivesFile(true, began: true, over: false))
    precondition(!receivesFile(true) && types == 0)
    sequence += 1
    precondition(!receivesFile(true, over: false))
    precondition(receivesFile(true) && types == 1)
    precondition(!receivesFile(false))
    precondition(!receivesFile(true) && types == 1)
    precondition(!receivesFile(false))
    print("PASS 500 idle polls without pasteboard requests, new file drag and stale file rejection")

    var hover = IslandHover.idle
    let zone = NSRect(x: 612, y: 981, width: 288, height: 2)
    let drag = NSRect(x: 612, y: 946, width: 288, height: 38)
    func reveal(_ y: CGFloat, _ now: TimeInterval, _ buttons: Int = 0) -> Bool {
        hover.shouldOpen(at: NSPoint(x: 750, y: y), in: zone, dragTarget: drag,
                         event: nil, buttons: buttons, now: now, hasFile: buttons == 1)
    }
    precondition(!reveal(973, 0) && !reveal(973, 2))
    precondition(!reveal(982, 3) && !reveal(982, 3.174) && reveal(982, 3.176))
    precondition(!reveal(945, 3.25) && reveal(958, 3.4, 1))
    let center = NSPoint(x: 756, y: 982)
    precondition(IslandHover.inside(NSPoint(x: 756, y: 752), topCenter: center, width: 504, height: 344))
    precondition(!IslandHover.inside(NSPoint(x: 756, y: 590), topCenter: center, width: 504, height: 344))
    print("PASS top edge 175 ms, deliberate file drag, actual page bounds and exit")
}
