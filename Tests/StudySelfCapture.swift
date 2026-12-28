import AppKit
import Foundation
import ScreenCaptureKit
import WebKit

// Exercise only the test program's self-owned window. Never request permission
// for another window, examine the user's desktop, or save a screenshot.
@main struct SelfCapture {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        guard let screen = NSScreen.screens.first else {
            print("No display")
            exit(2)
        }
        try await checkGestures()
        try await check(screen: screen, web: false)
        try await check(screen: screen, web: true)
    }

    @MainActor private static func check(screen: NSScreen, web: Bool) async throws {
        let box = CGRect(x: 110, y: 126, width: web ? 800 : 570, height: web ? 560 : 288)
        let panel = NSPanel(
            contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hasShadow = false
        panel.backgroundColor = .white
        let area: CGRect
        if web {
            area = CGRect(x: 250, y: 166, width: 300, height: 108)
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.defaultWebpagePreferences.allowsContentJavaScript = false
            let page = WKWebView(frame: CGRect(origin: .zero, size: box.size), configuration: configuration)
            panel.contentView = page
            let fixture = URL(fileURLWithPath: "Tests/StudySample.html")
            page.loadHTMLString(try String(contentsOf: fixture, encoding: .utf8), baseURL: nil)
        } else {
            area = CGRect(x: 132, y: 96, width: 278, height: 112)
            let label = NSTextField(labelWithString: "18 + 6 =")
            label.font = .systemFont(ofSize: 36, weight: .medium)
            label.textColor = .black
            label.alignment = .center
            label.frame = area.insetBy(dx: 10, dy: 30)
            panel.contentView?.addSubview(label)
        }
        panel.orderBack(nil)
        defer {
            panel.orderOut(nil)
            panel.close()
        }
        panel.displayIfNeeded()
        if let page = panel.contentView as? WKWebView {
            for _ in 0..<80 where page.isLoading { try await Task.sleep(for: .milliseconds(75)) }
        }
        try await Task.sleep(for: .milliseconds(web ? 400 : 180))
        let content = try await SCShareableContent.currentProcess
        let identifier = CGWindowID(panel.windowNumber)
        guard
            let window = content.windows.first(where: {
                $0.windowID == identifier && $0.owningApplication?.processID == getpid()
            }),
            window.isOnScreen, window.windowLayer == 0
        else {
            print("Self window not available")
            exit(2)
        }
        let region = panel.convertToScreen(area)
        let quartz = PreviewCaptureGeometry.appKitFrame(for: box, primaryTop: screen.frame.maxY)
        let target = PreviewCaptureTarget(
            frame: box, processID: getpid(), windowFrame: box, quartzFrame: quartz,
            windowID: identifier, applicationID: Bundle.main.bundleIdentifier)
        if CommandLine.arguments.contains("--own-view") {
            // Deterministic OCR test for CI, separate from the live capture API.
            let image: CGImage
            if let webView = panel.contentView as? WKWebView {
                let config = WKSnapshotConfiguration()
                config.rect = NSRect(x: area.minX, y: box.height - area.maxY, width: area.width, height: area.height)
                let bitmap = try await webView.takeSnapshot(configuration: config)
                guard let cgImage = bitmap.cgImage(forProposedRect: nil, context: nil, hints: nil) else { exit(4) }
                image = cgImage
            } else {
                guard let own = panel.contentView, let rep = own.bitmapImageRepForCachingDisplay(in: area) else { exit(4) }
                own.cacheDisplay(in: area, to: rep)
                guard let cgImage = rep.cgImage else { exit(4) }
                image = cgImage
            }
            let crop = try QuestionImage.read(crop: image)
            // Only the local arithmetic path is exercised.
            guard try StudyTutor.capturedArithmeticSolution(to: crop.text)?.value == "24" else { exit(3) }
            let answer = try await PracticeProvider.solve(crop, configuration: PracticeProviderConfiguration())
            precondition(answer.answer == "24" && !answer.explanation.isEmpty)
            print("PASS generated " + (web ? "web" : "native") + " view → OCR → offline arithmetic 24")
            return
        }
        let selection = target.quartzRect(for: region)
        guard let display = content.displays.first(where: { $0.frame.contains(selection) }) else {
            print("Self display unavailable")
            exit(2)
        }
        let scale = CGFloat(SCContentFilter(display: display, including: [window]).pointPixelScale)
        do {
            let image = try await PreviewCapture.captureWithRetry {
                try await PreviewCapture.captureRegion(region, target: target, source: window, content: content) {
                    guard window.owningApplication?.processID == getpid() else {
                        throw PreviewCaptureError.documentNotActive
                    }
                }
            }
            precondition(image.width == Int((area.width * scale).rounded()))
            precondition(image.height == Int((area.height * scale).rounded()))
            let crop = try QuestionImage.read(crop: image)
            guard let result = try StudyTutor.capturedArithmeticSolution(to: crop.text), result.value == "24" else {
                print("No answer to synthetic arithmetic")
                exit(3)
            }
            let answer = try await PracticeProvider.solve(crop, configuration: PracticeProviderConfiguration())
            precondition(answer.answer == "24" && !answer.explanation.isEmpty)
            let source = web ? "local web page" : "native window"
            print("PASS \(source) → selected rectangle → OCR → local math 24, \(image.width)×\(image.height) pixels")
        } catch {
            print("Self window capture status:", (error as NSError).domain, (error as NSError).code)
            exit(2)
        }
    }

    @MainActor private static func checkGestures() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: -4800, y: -4800, width: 480, height: 300)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let bounds = CGRect(origin: .zero, size: frame.size)
        let start = CGPoint(x: 201, y: 130)
        let finish = CGPoint(x: 31, y: 116)
        func event(_ type: NSEvent.EventType, at point: CGPoint, control: Bool = false) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: control ? [.control, .option] : [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        var count = 0
        for _ in 0..<10 {
            for scenario in 0..<8 {
                var results = [CGRect?]()
                let surface = SelectionSurface(frame: bounds) { choice in
                    results.append(choice)
                    panel.orderOut(nil)
                }
                panel.contentView = surface
                panel.orderBack(nil)
                let down = event(.leftMouseDown, at: start)
                let drag = event(.leftMouseDragged, at: finish)
                let up = event(.leftMouseUp, at: finish)
                var expected: CGRect? = CGRect(x: 31, y: 116, width: 170, height: 14)
                switch scenario {
                case 0:
                    panel.sendEvent(down)
                    panel.sendEvent(drag)
                    panel.sendEvent(up)
                case 1:
                    panel.sendEvent(event(.rightMouseDown, at: start, control: true))
                    panel.sendEvent(event(.rightMouseDragged, at: finish, control: true))
                    panel.sendEvent(event(.rightMouseUp, at: finish, control: true))
                case 2:
                    surface.mouseDown(with: down)
                    surface.mouseDragged(with: drag)
                    // Withhold mouseUp, then deliver it late to check exactly-once completion.
                    for _ in 0..<30 where results.isEmpty { try await Task.sleep(for: .milliseconds(8)) }
                case 3:
                    surface.mouseDown(with: down)
                    surface.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 600, y: -80)))
                    expected = CGRect(x: start.x, y: 0, width: 480-start.x, height: start.y)
                case 4:
                    surface.mouseDown(with: down)
                    surface.mouseUp(with: event(.leftMouseUp, at: start))
                    expected = CGRect(origin: start, size: .zero)
                case 5:
                    surface.mouseDown(with: down)
                    surface.cancelOperation(nil)
                    expected = nil
                case 6:
                    surface.mouseUp(with: up)
                    expected = nil
                default:
                    surface.mouseDown(with: down)
                    surface.mouseUp(with: up)
                }
                guard results.count == 1, results[0] == expected, !panel.isVisible else {
                    print("Selection did not finish correctly in scenario", scenario, results)
                    exit(4)
                }
                surface.mouseUp(with: up)
                surface.cancelOperation(nil)
                precondition(results.count == 1)
                count += 1
            }
        }
        print("PASS \(count) single-drag completions including Control, thin lines, reverse, missed release, late release, edge clipping, click and cancellation.")
    }
}
