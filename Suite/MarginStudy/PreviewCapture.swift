import AppKit
import ScreenCaptureKit

struct PreviewCaptureTarget: Sendable {
    /// The part of the document window on the selected display, in AppKit screen points.
    let frame: CGRect
    let processID: pid_t
    let windowFrame: CGRect
    let quartzFrame: CGRect
    let windowID: CGWindowID
    let applicationID: String?

    func quartzRect(for selection: CGRect) -> CGRect {
        let top = quartzFrame.minY + windowFrame.maxY
        return CGRect(x: selection.minX, y: top - selection.maxY,
                      width: selection.width, height: selection.height)
    }
}

enum PreviewCaptureError: LocalizedError, CaseIterable {
    case permissionRequired
    case documentNotActive
    case windowNotAvailable
    case covered
    case moved
    case notShareable
    case invalidRegion
    case emptyCapture
    case captureFailed

    var errorDescription: String? {
        switch self {
        case .permissionRequired:
            "Allow NotchIsland in System Settings → Privacy & Security → Screen & System Audio Recording, then try again."
        case .documentNotActive:
            "Bring the app with the question to the front and try again."
        case .windowNotAvailable:
            "Bring the question window to the front and select the area again."
        case .covered:
            "Another window covers part of the question. Move it aside and select the area again."
        case .moved:
            "The question window moved. Wait for it to stop resizing and select the area again."
        case .notShareable:
            "This window doesn’t allow screen capture. Use a document you can share."
        case .invalidRegion:
            "Drag around the question inside the visible window, then release."
        case .emptyCapture:
            "No readable content appeared in that capture. Check that the worksheet is visible and select the full question."
        case .captureFailed:
            "The window couldn’t be captured. Try selecting the question again."
        }
    }

    var heading: String {
        switch self {
        case .permissionRequired: "Screen Recording permission needed"
        case .documentNotActive, .windowNotAvailable: "Bring the question to the front"
        case .covered: "Uncover the question"
        case .moved: "Window moved · select again"
        case .notShareable: "Window can’t be shared"
        case .invalidRegion: "Select the full question"
        case .emptyCapture: "No readable text in this area"
        case .captureFailed: "Capture failed · select again"
        }
    }
}

enum PreviewCapture {
    @MainActor
    static func supportsApplication(_ application: NSRunningApplication) -> Bool {
        guard application.activationPolicy == .regular, !application.isTerminated,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        let identifier = application.bundleIdentifier?.lowercased() ?? ""
        let name = application.localizedName?.lowercased().replacingOccurrences(of: " ", with: "") ?? ""
        return !StudyLink.restricted(identifier, name)
    }

    @MainActor
    static func targetForSelection(in application: NSRunningApplication,
                                   pointer: CGPoint? = nil) async throws -> PreviewCaptureTarget {
        // Closing the controls may return focus to the source on the next run loop.
        if pointer == nil {
            for _ in 0..<5 where NSWorkspace.shared.frontmostApplication?.processIdentifier != application.processIdentifier {
                try await Task.sleep(for: .milliseconds(60))
            }
        }
        try Task.checkCancellation()
        return try target(in: application, pointer: pointer ?? NSEvent.mouseLocation)
    }

    static func isValidSelection(_ rect: CGRect, in frame: CGRect) -> Bool {
        // A tight drag across one line can be much shorter than 24 points.
        // Accept it as drawn. A click never becomes a capture.
        rect.width >= 8 && rect.height >= 6 && frame.contains(rect)
    }

    static func region(_ rect: CGRect, in target: PreviewCaptureTarget) async throws -> ImportedQuestionImage {
        let selected = rect.standardized
        guard isValidSelection(selected, in: target.frame) else { throw PreviewCaptureError.invalidRegion }
        // Retry only local transient failures before recognition. Each attempt
        // verifies the same window and the exact original area. Never repeat
        // an answer request or fall back to the full window.
        let question = try await captureWithRetry {
            try await captureOnce(target, region: selected)
        }
        return try await processInBackground { try QuestionImage.read(crop: question) }
    }

    static func captureWithRetry(_ attempt: () async throws -> CGImage) async throws -> CGImage {
        let delays = [0, 55, 110, 200]
        for (index, delay) in delays.enumerated() {
            if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
            try Task.checkCancellation()
            do {
                let image = try await attempt()
                try Task.checkCancellation()
                guard hasVisibleContent(image) else { throw PreviewCaptureError.emptyCapture }
                return image
            } catch let error as PreviewCaptureError {
                guard index + 1 < delays.count else { throw error }
                switch error {
                case .covered, .windowNotAvailable, .captureFailed, .emptyCapture: continue
                default: throw error
                }
            }
        }
        throw PreviewCaptureError.captureFailed
    }

    @MainActor
    private static func target(in application: NSRunningApplication, pointer: CGPoint) throws -> PreviewCaptureTarget {
        guard let active = NSWorkspace.shared.frontmostApplication,
              active.processIdentifier == application.processIdentifier,
              active.bundleIdentifier == application.bundleIdentifier,
              supportsApplication(active), StudyLink.allowed else {
            throw PreviewCaptureError.documentNotActive
        }
        guard CGPreflightScreenCaptureAccess() else { throw PreviewCaptureError.permissionRequired }
        let screens = NSScreen.screens
        guard let primaryTop = screens.first?.frame.maxY else { throw PreviewCaptureError.windowNotAvailable }
        let quartzPointer = CGPoint(x: pointer.x, y: primaryTop - pointer.y)
        let windows = displayedWindows()
        let underPointer = windows.first { $0.frame.contains(quartzPointer) }
        let frontWindow = windows.first { $0.owner == active.processIdentifier }
        let ownedWindow = underPointer?.owner == active.processIdentifier ? underPointer : frontWindow
        guard let window = ownedWindow, window.owner == active.processIdentifier else {
            throw PreviewCaptureError.windowNotAvailable
        }
        guard window.isShareable else { throw PreviewCaptureError.notShareable }
        let frame = PreviewCaptureGeometry.appKitFrame(for: window.frame, primaryTop: primaryTop)
        // Prefer the display containing the pointer, then the display showing most of the window.
        let onPointerDisplay = screens.first { $0.frame.contains(pointer) && $0.frame.intersects(frame) }
        let screen = onPointerDisplay ?? screens.max {
            PreviewCaptureGeometry.area($0.frame.intersection(frame)) <
            PreviewCaptureGeometry.area($1.frame.intersection(frame))
        }
        guard let screen else { throw PreviewCaptureError.windowNotAvailable }
        let visible = frame.intersection(screen.frame)
        guard !visible.isNull, visible.width >= 48, visible.height >= 48 else {
            throw PreviewCaptureError.windowNotAvailable
        }
        return PreviewCaptureTarget(frame: visible, processID: window.owner,
                                    windowFrame: frame, quartzFrame: window.frame, windowID: window.id,
                                    applicationID: active.bundleIdentifier)
    }

    @MainActor
    private static func captureOnce(_ target: PreviewCaptureTarget, region: CGRect) async throws -> CGImage {
        try checkAvailability(target, region: region)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            try Task.checkCancellation()
            try checkAvailability(target, region: region)
            // The live WindowServer checks on each side of the capture verify
            // ID, PID, sharing, geometry and foreground app. ScreenCaptureKit
            // can report a different frame or an empty bundle name for Chrome.
            guard let window = content.windows.first(where: { $0.windowID == target.windowID }),
                  window.isOnScreen, window.windowLayer == 0,
                  window.owningApplication.map({ $0.processID == target.processID }) ?? true else {
                throw PreviewCaptureError.windowNotAvailable
            }

            return try await captureRegion(region, target: target, source: window, content: content) {
                try checkAvailability(target, region: region)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as PreviewCaptureError {
            throw error
        } catch {
            if !CGPreflightScreenCaptureAccess() { throw PreviewCaptureError.permissionRequired }
            throw PreviewCaptureError.captureFailed
        }
    }

    // The self-window test uses this same crop path on a synthetic document.
    @MainActor
    static func captureRegion(_ region: CGRect, target: PreviewCaptureTarget, source window: SCWindow,
                              content: SCShareableContent, verify: () throws -> Void) async throws -> CGImage {
        let area = target.quartzRect(for: region)
        guard window.windowID == target.windowID, isValidSelection(region, in: target.frame),
              let display = content.displays.first(where: { $0.frame.contains(area) }) else {
            throw PreviewCaptureError.invalidRegion
        }
        let filter = SCContentFilter(display: display, including: [window])
        let config = SCStreamConfiguration()
        config.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let extent = area.size
        guard extent.width > 0, extent.height > 0 else { throw PreviewCaptureError.captureFailed }
        let scale = min(CGFloat(filter.pointPixelScale), 6144 / max(extent.width, extent.height))
        guard scale > 0 else { throw PreviewCaptureError.captureFailed }
        config.width = max(1, Int((extent.width * scale).rounded()))
        config.height = max(1, Int((extent.height * scale).rounded()))
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        try verify()
        guard image.width == config.width, image.height == config.height else {
            throw PreviewCaptureError.captureFailed
        }
        return image
    }

    @MainActor
    private static func checkAvailability(_ target: PreviewCaptureTarget, region: CGRect) throws {
        guard let active = NSWorkspace.shared.frontmostApplication,
              active.processIdentifier == target.processID,
              active.bundleIdentifier == target.applicationID,
              supportsApplication(active), StudyLink.allowed else {
            throw PreviewCaptureError.documentNotActive
        }
        guard CGPreflightScreenCaptureAccess() else { throw PreviewCaptureError.permissionRequired }
        try verifyWindow(target, windows: displayedWindows(), region: target.quartzRect(for: region))
    }

    static func verifyWindow(_ target: PreviewCaptureTarget, windows: [DisplayedWindow],
                             region: CGRect) throws {
        guard let index = windows.firstIndex(where: { $0.id == target.windowID && $0.owner == target.processID }) else {
            throw PreviewCaptureError.windowNotAvailable
        }
        let window = windows[index]
        guard window.isShareable else { throw PreviewCaptureError.notShareable }
        guard PreviewCaptureGeometry.sameFrame(window.frame, target.quartzFrame) else { throw PreviewCaptureError.moved }
        guard window.frame.contains(region) else { throw PreviewCaptureError.invalidRegion }
        if windows[..<index].contains(where: { $0.frame.intersects(region) }) {
            throw PreviewCaptureError.covered
        }
    }

    struct DisplayedWindow {
        let id: CGWindowID
        let owner: pid_t
        let frame: CGRect
        let isShareable: Bool
    }

    private static func displayedWindows() -> [DisplayedWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let objects = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return objects.compactMap { info in
            if let alpha = info[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue == 0 { return nil }
            guard let layer = info[kCGWindowLayer as String] as? NSNumber, layer.intValue == 0,
                  let id = info[kCGWindowNumber as String] as? NSNumber,
                  let owner = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 48, frame.height >= 48 else { return nil }
            let sharing = (info[kCGWindowSharingState as String] as? NSNumber)?.intValue
            let isShareable = sharing.map { $0 > 0 } ?? false
            return DisplayedWindow(id: id.uint32Value, owner: owner.int32Value, frame: frame, isShareable: isShareable)
        }
    }

    private static func processInBackground<T: Sendable>(
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let result = try work()
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func hasVisibleContent(_ image: CGImage) -> Bool {
        let width = min(320, image.width), height = min(192, image.height)
        let channels = 4
        var rgba = [UInt8](repeating: 0, count: width * height * channels)
        return rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * channels, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let bytes = buffer.bindMemory(to: UInt8.self)
            var minimum = [UInt8](repeating: 255, count: 3)
            var maximum = [UInt8](repeating: 0, count: 3)
            for offset in stride(from: 0, to: bytes.count, by: channels) where bytes[offset + 3] >= 128 {
                for channel in 0..<3 {
                    minimum[channel] = min(minimum[channel], bytes[offset + channel])
                    maximum[channel] = max(maximum[channel], bytes[offset + channel])
                }
            }
            return zip(maximum, minimum).contains { Int($0) - Int($1) >= 8 }
        }
    }
}

enum PreviewCaptureGeometry {
    static func appKitFrame(for quartzFrame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: quartzFrame.minX, y: primaryTop - quartzFrame.maxY,
               width: quartzFrame.width, height: quartzFrame.height)
    }

    static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }

    static func sameFrame(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) <= 1 && abs(first.minY - second.minY) <= 1 &&
        abs(first.width - second.width) <= 1 && abs(first.height - second.height) <= 1
    }
}
