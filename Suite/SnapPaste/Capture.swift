import AppKit
import Darwin
import ImageIO
import UniformTypeIdentifiers

// Folder availability drives the same status in SnapPaste and both Notcha views.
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

// The identity follows a rename. The revision also distinguishes edits made
// to the same file while an image is decoding or queued for the main thread.
fileprivate struct CaptureRevision: Equatable {
    let id: CaptureID
    let size: off_t
    let seconds: Int
    let nanoseconds: Int

    init(_ info: stat) {
        id = CaptureID(info)
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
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

    fileprivate var currentRevision: CaptureRevision? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              CaptureID(info) == id else { return nil }
        return CaptureRevision(info)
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
    fileprivate var revision: CaptureRevision?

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
        let revision = CaptureRevision(before)
        var after = stat()
        guard var payload = decode(data), fstat(file, &after) == 0,
              revision == CaptureRevision(after) else { return nil }
        payload.revision = revision
        return payload
    }

    static func decode(_ data: Data) -> Self? {
        if data.starts(with: "%PDF-".utf8) {
            // Screenshots are single-page PDFs. Preserve the file and provide
            // image paste formats for editors that cannot accept a PDF.
            guard let provider = CGDataProvider(data: data as CFData),
                  let document = CGPDFDocument(provider), !document.isEncrypted,
                  document.numberOfPages == 1, let page = document.page(at: 1) else { return nil }
            let bounds = page.getBoxRect(.cropBox)
            guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
                  bounds.width <= 16384, bounds.height <= 16384 else { return nil }
            let rotate = page.rotationAngle % 180 != 0
            let width = Int(ceil(rotate ? bounds.height : bounds.width))
            let height = Int(ceil(rotate ? bounds.width : bounds.height))
            guard width <= 32_000_000 / height,
                  let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(rect)
            ctx.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            ctx.drawPDFPage(page)
            guard let image = ctx.makeImage() else { return nil }
            return encodedImage(image, original: nil, typeID: nil, properties: [:])
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 64_000_000 / height,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }

        return encodedImage(image, original: data, typeID: CGImageSourceGetType(source) as String?, properties: properties)
    }

    private static func encodedImage(_ image: CGImage, original: Data?, typeID: String?,
                                     properties: [CFString: Any]) -> Self? {
        func encoded(_ type: UTType) -> Data? {
            if type.identifier == typeID, let original { return original }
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
        return ImagePayload(png: png, tiff: tiff, width: image.width, height: image.height)
    }

    func write(to board: NSPasteboard, ifUnchanged expected: Int? = nil) -> Int? {
        // A single image in two native formats. Don't put a path or a text
        // fallback on the board — a browser might paste that instead.
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png), item.setData(tiff, forType: .tiff) else { return nil }
        if let expected, expected != board.changeCount { return nil }
        board.clearContents()
        return board.writeObjects([item]) ? board.changeCount : nil
    }
}

/// Only read the pasteboard's sequence number, never other apps' contents.
final class PasteSession {
    enum Outcome { case copied, superseded, expired, failed }
    let board: NSPasteboard
    private var pending: (id: CaptureID, count: Int)?
    private var ownedCount: Int?
    private var candidates: [CaptureID: Int] = [:]

    func discovered(_ shot: Capture) {
        if candidates[shot.id] == nil { candidates[shot.id] = board.changeCount }
    }

    func expire(_ id: CaptureID) {
        candidates[id] = nil
        if pending?.id == id { pending = nil }
    }

    init(board: NSPasteboard) { self.board = board }
    var screenshotIsCurrent: Bool {
        if let count = ownedCount, count == board.changeCount { return true }
        ownedCount = nil
        return false
    }

    func begin(_ shot: Capture) {
        pending = (shot.id, candidates.removeValue(forKey: shot.id) ?? board.changeCount)
    }

    func finish(_ shot: Capture, _ payload: ImagePayload?) -> Outcome {
        guard let pending, pending.id == shot.id else { return .superseded }
        self.pending = nil
        guard pending.count == board.changeCount else { return .superseded }
        // An edit or removal can happen after the watcher enqueues its
        // completion. Manual retries must follow the same rule.
        guard let revision = shot.currentRevision, shot.isScreenshot else { return .expired }
        guard let payload else { return .failed }
        guard payload.revision == revision else { return .expired }
        guard let count = payload.write(to: board, ifUnchanged: pending.count) else {
            return board.changeCount == pending.count ? .failed : .superseded
        }
        // A successful automatic copy must not disqualify a newer file from the same burst.
        for id in candidates.keys.filter({ $0 > shot.id && candidates[$0] == pending.count }) {
            candidates[id] = count
        }
        ownedCount = count
        return .copied
    }

    func cancel() { pending = nil; candidates.removeAll() }
}
