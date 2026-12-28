import AppKit
import CoreGraphics
import Carbon.HIToolbox
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct TestFailure: Error, CustomStringConvertible { let description: String }
func expect(_ value: @autoclosure () -> Bool, _ description: String, line: Int = #line) throws {
    if !value() { throw TestFailure(description: "line \(line) — \(description)") }
}

func waitFor(_ detail: String, seconds: Double = 4, until condition: () -> Bool) throws {
    let end = Date().addingTimeInterval(seconds)
    while !condition(), end > Date() {
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    try expect(condition(), detail)
}

func spin(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
}

func fixture(_ width: Int, _ height: Int, format: UTType = .png) throws -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0.08, green: 0.45, blue: 0.95, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 0.25, green: 0.96, blue: 0.65, alpha: 1)
    context.fillEllipse(in: CGRect(x: 0, y: 0, width: width, height: height))
    let buffer = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(buffer, format.identifier as CFString, 1, nil)
    else { throw TestFailure(description: "No encoder for \(format)") }
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    try expect(CGImageDestinationFinalize(destination), "Could not write test fixture")
    return buffer as Data
}

func mark(_ url: URL, enabled: Bool = true) throws {
    let marker = try PropertyListSerialization.data(fromPropertyList: enabled, format: .binary, options: 0)
    let result = marker.withUnsafeBytes {
        setxattr(url.path, Capture.marker, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
    }
    try expect(result == 0, "Could not write screenshot metadata, errno \(errno)")
}

func hotkeyTest() throws {
    var hits = 0
    let key = PasteKey { hits += 1 }
    try expect(key.error == noErr, "InstallEventHandler \(key.error)")
    key.setEnabled(true)
    defer { key.setEnabled(false) }
    try expect(key.registered && key.error == noErr, "RegisterEventHotKey \(key.error)")
    func dispatch(_ kind: Int) throws {
        var event: EventRef?
        let status = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(),
                                 EventAttributes(kEventAttributeUserEvent), &event)
        try expect(status == noErr, "Creating test event")
        guard let event else { throw TestFailure(description: "Missing test event") }
        defer { ReleaseEvent(event) }
        var id = PasteKey.identifier
        let configured = SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        try expect(configured == noErr, "Setting test event identifier")
        try expect(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr, "Dispatching event")
    }
    try dispatch(kEventHotKeyPressed)
    try dispatch(kEventHotKeyPressed)
    try dispatch(kEventHotKeyReleased)
    try dispatch(kEventHotKeyPressed)
    try dispatch(kEventHotKeyReleased)
    key.setEnabled(false)
    try expect(!key.registered && hits == 2, "Key repeats or registration lifecycle")
    let pair = PasteKey.commandV()!
    try expect(pair.down.type == .keyDown && pair.up.type == .keyUp, "Paste event types")
    for event in [pair.down, pair.up] {
        try expect(event.flags == .maskCommand && event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_V),
                   "Command-V translation must strip Control")
    }
    try expect(PasteScope.screenshots.wantsShortcut(current: true) && !PasteScope.screenshots.wantsShortcut(current: false)
               && !PasteScope.off.wantsShortcut(current: true) && PasteScope.everything.wantsShortcut(current: false),
               "Shortcut modes")
    print("PASS  Control-V registered and released, Carbon dispatch, repeat suppression, Command-V key pair, three modes")
}

@MainActor func runTests() throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("SnapPaste-Tests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    try expect(board.setString("older clipboard", forType: .string), "A private pasteboard requires the desktop session")
    let sample = try fixture(180, 92)
    let old = folder.appendingPathComponent("Screenshot existing.png")
    try sample.write(to: old)
    try mark(old)
    let session = PasteSession(board: board)
    let settings = CaptureSettings(preferences: ["location": "~/test", "location-screenshot": folder.path,
                                                  "location-screenrecording": "/not/here", "target-screenshot": "file"])
    try expect(settings.directory.path == folder.path, "Use separate still capture folder")
    try expect(ScreenshotSetup(paused: true, target: "file", folderError: nil, watching: true) == .paused,
               "Paused remains paused")
    for target in ["clipboard", "mail", "preview"] {
        try expect(ScreenshotSetup(paused: false, target: target, folderError: EPERM, watching: true) == .destination,
                   "Direct destination needs a folder, never Control-V")
    }
    try expect(ScreenshotSetup(paused: false, target: "file", folderError: EPERM, watching: false) == .folder,
               "Ask for the selected folder before offering Control-V")
    try expect(ScreenshotSetup(paused: false, target: "file", folderError: nil, watching: false) == .starting,
               "Wait for the actual watcher")
    try expect(ScreenshotSetup(paused: false, target: "file", folderError: nil, watching: true) == .ready,
               "Command-V is ready without a control permission")
    try expect(CaptureSettings(preferences: [:]).directory.path == NSHomeDirectory()+"/Desktop", "Default Desktop")
    try expect(CaptureSettings(preferences: ["location": "~/Shots"]).directory.path == NSHomeDirectory()+"/Shots",
               "Expand tilde")
    try expect(Capture(url: old)?.isScreenshot == true, "Real-style screenshot flag")
    try expect(ImagePayload.decode(Data("damaged".utf8)) == nil, "Corrupt data must never clear the clipboard")
    for type in [UTType.png, .jpeg, .tiff, .heic] {
        let data = try fixture(96, 80, format: type)
        let output = ImagePayload.decode(data)
        try expect(output?.width == 96 && output?.height == 80, "ImageIO \(type.identifier) input")
    }
    print("PASS  Screenshot preferences, marker, corrupt data, PNG, JPEG, TIFF and HEIC decoding")

    var isWatching = false
    var errors: [Int32] = []
    var began = [Capture]()
    var received = [Capture]()
    var outcomes: [PasteSession.Outcome] = []
    let watcher = ScreenshotWatcher(directory: folder) { event in
        if ProcessInfo.processInfo.environment["SNAPPASTE_TRACE"] != nil { print("test event", event) }
        switch event {
        case .watching: isWatching = true
        case .unavailable(let code): errors.append(code)
        case .discovered(let shot): session.discovered(shot)
        case .expired(let id): session.expire(id)
        case .began(let shot): session.begin(shot); began.append(shot)
        case .finished(let shot, let data):
            outcomes.append(session.finish(shot, data))
            received.append(shot)
        }
    }
    defer { watcher.stop() }
    watcher.start()
    try waitFor("Watch started") { isWatching }
    let lookalike = folder.appendingPathComponent("Screenshot 2026-11-01 at 1.21.23 PM.png")
    try sample.write(to: lookalike)
    let flagFalse = folder.appendingPathComponent("False.png")
    try sample.write(to: flagFalse)
    try mark(flagFalse, enabled: false)
    let video = folder.appendingPathComponent("Screen Recording.mov")
    try sample.write(to: video)
    try mark(video)
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.png"), withDestinationURL: old)
    try FileManager.default.moveItem(at: old, to: folder.appendingPathComponent("Renamed.png"))
    spin(0.2)
    try expect(began.isEmpty && received.isEmpty && board.string(forType: .string) == "older clipboard",
               "Ignored initial files, renames, lookalikes, false flags, videos, and symlinks")
    print("PASS  Old files, renames, ordinary images, false markers, videos and symlinks ignored")

    let first = folder.appendingPathComponent("Captura de pantalla 01.png")
    let start = Date()
    try sample.write(to: first, options: .atomic)
    try mark(first)
    let firstID = Capture(url: first)!.id
    if ProcessInfo.processInfo.environment["SNAPPASTE_TRACE"] != nil { print("expected", Capture(url:first) as Any, first.absoluteString) }
    try waitFor("Copy newly saved screenshot") { received.last?.id == firstID }
    let elapsed = Int(-start.timeIntervalSinceNow * 1000)
    try expect(outcomes == [.copied] && session.screenshotIsCurrent, "Auto-copy")
    try expect(board.data(forType: .png) == sample, "Original PNG bytes preserved")
    try expect(NSBitmapImageRep(data: board.data(forType: .tiff)!)?.pixelsWide == 180, "TIFF compatibility")
    try expect(NSImage(pasteboard: board)?.representations.first?.pixelsHigh == 92, "Native AppKit image")
    try expect(board.string(forType: .string) == nil && board.string(forType: .fileURL) == nil, "No file path leaked")
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 150))
    textView.isRichText = true
    textView.importsGraphics = true
    try expect(textView.readSelection(from: board) && textView.textStorage?.containsAttachments == true,
               "Rich text editor accepted a paste as an inline attachment")
    let saved = try Data(contentsOf: first)
    try expect(saved == sample, "Original intact")
    print("PASS  New image → private clipboard → native rich text attachment (\(elapsed) ms), saved PNG unchanged")

    let second = folder.appendingPathComponent("Delayed.png")
    try sample.prefix(12).write(to: second)
    spin(0.12)
    try mark(second)
    let secondID = Capture(url: second)!.id
    try waitFor("Delayed marker detected") { began.last?.id == secondID }
    spin(0.08)
    try expect(received.count == 1, "Partial PNG held back")
    let file = try FileHandle(forWritingTo: second)
    try file.seekToEnd()
    try file.write(contentsOf: sample.dropFirst(12))
    try file.close()
    try waitFor("Complete PNG after partial file") { received.last?.id == secondID }
    try expect(outcomes.last == .copied && board.data(forType: .png) == sample, "Retried image")
    watcher.check()
    try mark(second)
    spin(0.12)
    try expect(received.count == 2, "No duplicate metadata recapture")

    let third = folder.appendingPathComponent("User copy wins.png")
    try sample.write(to: third)
    let synthetic = Capture(url: third)!
    session.begin(synthetic)
    board.clearContents()
    board.setString("newer clipboard", forType: .string)
    try expect(session.finish(synthetic, ImagePayload.decode(sample)) == .superseded, "Newer copy respected")
    try expect(board.string(forType: .string) == "newer clipboard" && !session.screenshotIsCurrent, "Release Control-V")
    session.begin(synthetic)
    session.cancel()
    try expect(session.finish(synthetic, ImagePayload.decode(sample)) == .superseded, "Cancel pending work")
    print("PASS  Delayed metadata and partial writes retried, no duplicates, newer copies and cancellation respected")

    let pending = folder.appendingPathComponent("Awaiting metadata.png")
    try sample.write(to: pending)
    let pendingID = Capture(url: pending)!.id
    spin(0.14)
    board.clearContents()
    board.setString("after capture", forType: .string)
    try mark(pending)
    try waitFor("late marker") { received.last?.id == pendingID }
    try expect(outcomes.last == .superseded && board.string(forType: .string) == "after capture",
               "A delayed marker cannot replace a newer copy")
    let before = folder.appendingPathComponent("In flight.png")
    let after = folder.appendingPathComponent("Saved.png")
    try sample.write(to: before)
    spin(0.12)
    try FileManager.default.moveItem(at: before, to: after)
    try mark(after)
    try waitFor("renamed pending image") { received.last?.url.lastPathComponent == after.lastPathComponent }
    try expect(outcomes.last == .copied, "Follow the renamed screenshot")
    let pdf = NSMutableData()
    var rect = CGRect(x: 0, y: 0, width: 120, height: 90)
    let pdfContext = CGContext(consumer: CGDataConsumer(data: pdf)!, mediaBox: &rect, nil)!
    pdfContext.beginPDFPage(nil); pdfContext.fill(rect); pdfContext.endPDFPage(); pdfContext.closePDF()
    try expect(ImagePayload.decode(pdf as Data)?.width == 120, "Rasterize a single-page PDF")
    print("PASS  Newer text before a late marker, in-flight rename and PDF rasterization")
    let burst = try fixture(212, 100)
    for i in 0..<5 {
        let quick = folder.appendingPathComponent("burst\(i).PNG")
        try (i == 4 ? burst : sample).write(to: quick, options: .atomic)
        try mark(quick)
    }
    try waitFor("Newest burst screenshot") { received.last?.url.lastPathComponent == "burst4.PNG" }
    spin(0.12)
    try expect(board.data(forType: .png) == burst && errors.isEmpty, "No late stale overwrite")
    watcher.stop()
    let n = received.count
    let late = folder.appendingPathComponent("After pause.png")
    try sample.write(to: late)
    try mark(late)
    spin(0.1)
    try expect(received.count == n, "Stopped watcher ignored new file")
    print("PASS  Burst ends on newest image, pause cancels watching")
    let missing = folder.appendingPathComponent("Missing")
    var recovered = false
    let recovery = ScreenshotWatcher(directory: missing) { event in
        if case .unavailable(let code) = event { errors.append(code) }
        if case .watching = event { recovered = true }
    }
    defer { recovery.stop() }
    recovery.start()
    try waitFor("Missing folder reported") { errors.last == ENOENT }
    try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: false)
    recovery.check()
    try waitFor("Folder recovered") { recovered }
    print("PASS  Unavailable folder and automatic recovery")
    let full = try fixture(3024, 1964)
    let beganFull = Date()
    let fullPayload = ImagePayload.decode(full)
    try expect(fullPayload?.write(to: board) != nil && board.data(forType: .png) == full, "Full resolution screenshot")
    print("PASS  3024 × 1964 image decoded and written in \(Int(-beganFull.timeIntervalSinceNow * 1000)) ms")
    try hotkeyTest()
}

_ = NSApplication.shared
do {
    try MainActor.assumeIsolated { try runTests() }
    print("PASS  All SnapPaste tests passed. General clipboard untouched.")
} catch {
    fputs("FAIL  \(error)\n", stderr)
    exit(1)
}
