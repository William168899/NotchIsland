import AppKit
import Darwin
import ImageIO
import UniformTypeIdentifiers

// The save destination is independent of optional keystroke permission.
// Use this same state for the helper window and its two NotchIsland views.
enum ScreenshotSetup: String {
    case paused, destination, folder, starting, ready

    init(paused: Bool, target: String, folderError: Int32?, watching: Bool) {
        if paused { self = .paused }
        else if target != "file" { self = .destination }
        else if folderError != nil { self = .folder }
        else { self = watching ? .ready : .starting }
    }
}

/// Read the same destination as the Mac Screenshot app. New releases keep
/// separate destinations for stills and recordings.
struct CaptureSettings: Equatable {
    let directory: URL
    let target: String

    static func current() -> CaptureSettings {
        let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.screencapture") ?? [:]
        return CaptureSettings(preferences: domain)
    }

    init(preferences: [String: Any]) {
        func value(_ names: String...) -> String? {
            for name in names {
                if let value = preferences[name] as? String, !value.isEmpty { return value }
            }
            return nil
        }
        let path = value("location-screenshot", "location") ?? "~/Desktop"
        if let url = URL(string: path), url.isFileURL {
            directory = url.standardizedFileURL
        } else {
            directory = URL(fileURLWithPath: (path as NSString).expandingTildeInPath,
                            isDirectory: true).standardizedFileURL
        }
        target = value("target-screenshot", "target") ?? "file"
    }
}

/// An inode and its birth time identify a newly created file across renames,
/// thumbnail/Spotlight metadata updates and iCloud directory notifications.
struct CaptureID: Hashable, Comparable {
    let device: dev_t
    let inode: ino_t
    let created: Int64

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        created = Int64(info.st_birthtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_birthtimespec.tv_nsec)
    }

    static func < (lhs: CaptureID, rhs: CaptureID) -> Bool {
        (lhs.created, lhs.inode, lhs.device) < (rhs.created, rhs.inode, rhs.device)
    }
}

struct Capture: Equatable {
    static let marker = "com.apple.metadata:kMDItemIsScreenCapture"
    static let extensions: Set<String> = ["png", "tiff", "tif", "jpg", "jpeg", "heic", "heif", "gif", "bmp", "pdf", "jp2"]
    let url: URL
    let id: CaptureID

    init?(url: URL) {
        guard Self.extensions.contains(url.pathExtension.lowercased()) else { return nil }
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        id = CaptureID(info)
        self.url = url
    }

    var isScreenshot: Bool {
        var data = Data(count: 512)
        let count = data.withUnsafeMutableBytes {
            getxattr(url.path, Self.marker, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        guard count > 0 else { return false }
        data.count = count
        guard let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? Bool else {
            return false
        }
        return value
    }
}

struct ImagePayload {
    let png: Data
    let tiff: Data
    let width: Int
    let height: Int

    static func read(_ shot: Capture) -> Self? {
        // Never follow a symlink, fetch a remote URL, or trust a filename.
        let file = open(shot.url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer { try? handle.close() }
        var before = stat()
        guard fstat(file, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              CaptureID(before) == shot.id, before.st_size > 0, before.st_size <= 128 * 1024 * 1024,
              let data = try? handle.read(upToCount: Int(before.st_size)), data.count == before.st_size
        else { return nil }
        var after = stat()
        guard fstat(file, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> Self? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 64_000_000 / height,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }

        func encoded(_ type: UTType) -> Data? {
            if CGImageSourceGetType(source) as String? == type.identifier { return data }
            let bytes = NSMutableData()
            guard let output = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil)
            else { return nil }
            var metadata = [CFString: Any]()
            for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
                metadata[key] = properties[key]
            }
            CGImageDestinationAddImage(output, image, metadata as CFDictionary)
            guard CGImageDestinationFinalize(output) else { return nil }
            return bytes as Data
        }

        guard let png = encoded(.png), let tiff = encoded(.tiff) else { return nil }
        return ImagePayload(png: png, tiff: tiff, width: width, height: height)
    }

    func write(to board: NSPasteboard) -> Int? {
        // A single image in two native formats. Don't put a path or a text
        // fallback on the board — a browser might paste that instead.
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png), item.setData(tiff, forType: .tiff) else { return nil }
        board.clearContents()
        return board.writeObjects([item]) ? board.changeCount : nil
    }
}

/// Only read the pasteboard's sequence number, never other apps' contents.
final class PasteSession {
    enum Outcome { case copied, superseded, failed }
    let board: NSPasteboard
    private var pending: (id: CaptureID, count: Int)?
    private var ownedCount: Int?

    init(board: NSPasteboard) { self.board = board }
    var screenshotIsCurrent: Bool {
        if let count = ownedCount, count == board.changeCount { return true }
        ownedCount = nil
        return false
    }

    func begin(_ shot: Capture) {
        pending = (shot.id, board.changeCount)
    }

    func finish(_ shot: Capture, _ payload: ImagePayload?) -> Outcome {
        guard let pending, pending.id == shot.id else { return .superseded }
        self.pending = nil
        guard pending.count == board.changeCount else { return .superseded }
        guard let payload, let count = payload.write(to: board) else { return .failed }
        ownedCount = count
        return .copied
    }

    func cancel() { pending = nil }
}
