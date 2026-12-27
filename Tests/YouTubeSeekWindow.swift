import AppKit
import WebKit

// Build the actual events in a different process, then deliver them only to
// this test's own window. No Accessibility grant or running player is needed.
@MainActor func runIslandChecks() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let arguments = CommandLine.arguments
    if arguments.count == 7, let window = CGWindowID(arguments[1]), let seconds = Double(arguments[2]),
       let height = Double(arguments[4]), let current = Double(arguments[6]) {
        let output = URL(fileURLWithPath: arguments[3])
        let alternate = arguments[5] == "alternate"
        let bounds = CGRect(x: 80, y: 477 - height, width: 640, height: height)
        let bar = CGRect(x: 80, y: 441, width: 640, height: 10)
        let toolbar = CGRect(x: bounds.minX, y: bar.midY, width: bounds.width, height: 31)
        let reported = seconds > 100 ? bar.insetBy(dx: -16, dy: 0) : nil
        let options = YouTubeTimeline.candidates(seconds: seconds, duration: 240, reported: reported,
                                                   toolbar: toolbar, window: bounds)
        let timeline = YouTubeTimeline.verified(options, current: current, alternate: alternate, hit: bar.contains)!
        let primary = CGDisplayBounds(CGMainDisplayID()).height
        DispatchQueue.global().async {
            guard let pair = timeline.events(windowID: window, primaryHeight: primary),
                  let down = pair.down.data, let up = pair.up.data else { exit(2) }
            try! (down as Data).write(to: output.appendingPathComponent("down"))
            try! (up as Data).write(to: output.appendingPathComponent("up"))
            exit(0)
        }
    } else {
        Task { @MainActor in
            do {
                try await verifyWebTimeline(background: true)
                try await verifyWebTimeline(background: false)
                exit(0)
            } catch { print("Timeline test failed", error); exit(1) }
        }
    }
    RunLoop.main.run()
}

@MainActor private func verifyWebTimeline(background: Bool) async throws {
    let screen = CGDisplayBounds(CGMainDisplayID())
    let content = NSRect(x: 80, y: screen.height - 477, width: 640, height: 102)
    // A nonactivating panel accepts plain clicks even while inactive. Also
    // exercise an ordinary titled WebKit window like the Safari web app.
    let window: NSWindow = background
        ? NSWindow(contentRect: content, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        : NSPanel(contentRect: content, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    window.title = "NotchIsland playback test"
    window.isReleasedWhenClosed = false
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: window.contentView!.bounds, configuration: configuration)
    window.contentView = web
    // A local, silent, paused media element gives us a real playback clock.
    // The test never calls play(), requests a URL or uses system media keys.
    web.loadHTMLString("""
        <!doctype html><title>NotchIsland timeline test</title>
        <body style="margin:0;background:#1d1f24;color:white;font-family:system-ui">
        <div style="height:66px">Test player</div>
        <div role="progressbar" aria-label="Seek slider" id="progress-bar"
             style="height:10px;background:royalblue"></div>
        <script>
        const size = 240 * 8000;
        const wave = new Uint8Array(size + 44);
        const view = new DataView(wave.buffer);
        const tag = (offset, s) => wave.set(new TextEncoder().encode(s), offset);
        const u32 = (offset, n) => view.setUint32(offset, n, true);
        const u16 = (offset, n) => view.setUint16(offset, n, true);
        tag(0, 'RIFF'); u32(4, size + 36); tag(8, 'WAVEfmt '); u32(16, 16);
        u16(20, 1); u16(22, 1); u32(24, 8000); u32(28, 8000); u16(32, 1); u16(34, 8);
        tag(36, 'data'); u32(40, size); wave.fill(128, 44);
        window.media = new Audio();
        media.preload = 'auto'; media.muted = true;
        media.src = URL.createObjectURL(new Blob([wave], {type:'audio/wav'}));
        window.clicks = 0;
        const slider = document.getElementById('progress-bar');
        slider.addEventListener('click', e => {
            // Model a thumb that consumes clicks in its middle.
            const thumb = media.currentTime / media.duration * slider.clientWidth;
            if (Math.abs(e.clientX - thumb) <= 19 && Math.abs(e.offsetY - 5) < 3) return;
            clicks++;
            media.currentTime = e.clientX * media.duration / slider.clientWidth;
        });
        </script>
        """, baseURL: nil)
    window.orderBack(nil)
    defer { window.orderOut(nil); window.close() }
    func ready(_ condition: String) async throws -> Bool {
        for _ in 0..<100 {
            if try await web.evaluateJavaScript(condition) as? Bool == true { return true }
            try await Task.sleep(for: .milliseconds(30))
        }
        return false
    }
    guard try await ready("window.media?.readyState >= 1 && media.duration == 240") else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let output = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let mode = background ? "background" : "nonactivating"
    let activeBefore = NSApp.isActive
    if background { precondition(!activeBefore && !window.isKeyWindow) }
    for (index, target) in [120.0, 30.0, 217.5, 34.85, 38.11, 44.01, 40.85, 38.11].enumerated() {
        let current = try await web.evaluateJavaScript("media.currentTime") as! Double
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = [String(window.windowNumber), String(target), output.path, String(Double(window.frame.height)),
                           index.isMultiple(of: 2) ? "first" : "alternate", String(current)]
        try child.run()
        child.waitUntilExit()
        precondition(child.terminationStatus == 0)
        for file in ["down", "up"] {
            let data = try Data(contentsOf: output.appendingPathComponent(file))
            let event = NSEvent(cgEvent: CGEvent(withDataAllocator: nil, data: data as CFData)!)!
            precondition(event.windowNumber == window.windowNumber)
            precondition(event.modifierFlags.contains(.command))
            NSApp.sendEvent(event)
        }
        let moved = try await ready("clicks == \(index + 1) && media.paused && !media.seeking && Math.abs(media.currentTime - \(target)) <= 0.188")
        guard moved else {
            print("FAIL \(mode) click \(index + 1) did not move the paused media clock")
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        precondition(NSApp.isActive == activeBefore)
        if background { precondition(!window.isKeyWindow) }
    }
    print("PASS \(mode) playback clock moved on four long and four near-thumb jumps with no playback or focus change")
}

