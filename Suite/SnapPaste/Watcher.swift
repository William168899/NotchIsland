import Foundation
import Darwin

/// The UI owns one watcher per save directory. Directory I/O, retry state,
/// and decoding live off the main thread. Events are delivered in order.
// All scheduling state is isolated to work. The decoder receives value snapshots.
// The callback is installed, consumed and cleared exclusively on the main actor.
final class ScreenshotWatcher: @unchecked Sendable {
    enum Event {
        case watching
        case unavailable(Int32)
        case discovered(Capture)
        case expired(CaptureID)
        case began(Capture)
        case finished(Capture, ImagePayload?)
    }

    let directory: URL
    private let since: Int64
    private let work = DispatchQueue(label: "local.snappaste.watch", qos: .userInitiated)
    private let decoder = DispatchQueue(label: "local.snappaste.decode", qos: .userInitiated)
    @MainActor private var notify: (@MainActor (Event) -> Void)?
    private var source: DispatchSourceFileSystemObject?
    private var watchID = 0
    private var stopped = false
    private var known = Set<CaptureID>()
    private var pending: [CaptureID: Capture] = [:]
    // Keep the newest ID as a watermark even after it leaves pending.
    private var latest: Capture?
    private var lastFailure: Int32?
    private var lastModification: timespec?
    private static let delays = [0.035, 0.080, 0.16, 0.32, 0.65, 1.3, 2.6]

    @MainActor init(directory: URL, since: Date = Date(), notify: @escaping @MainActor (Event) -> Void) {
        self.directory = directory
        self.since = Int64(since.timeIntervalSince1970 * 1_000_000_000)
        self.notify = notify
    }

    func start() { work.async { self.attach() } }

    @MainActor func stop() {
        notify = nil
        work.async {
            self.stopped = true
            self.detach()
        }
    }

    /// Recover from sleep, unmounts and dropped/coalesced directory events
    /// with one stat, not a periodic scan of the user's files.
    func check() {
        work.async {
            guard !self.stopped else { return }
            guard self.source != nil else { return self.attach() }
            var info = stat()
            guard stat(self.directory.path, &info) == 0 else {
                return self.fail(errno)
            }
            let time = info.st_mtimespec
            if time.tv_sec != self.lastModification?.tv_sec || time.tv_nsec != self.lastModification?.tv_nsec {
                self.scan()
            }
        }
    }

    private func emit(_ event: Event) {
        DispatchQueue.main.async { [weak self] in self?.notify?(event) }
    }

    private func detach() {
        watchID += 1
        source?.cancel()
        source = nil
        lastModification = nil
    }

    private func fail(_ code: Int32) {
        detach()
        for id in pending.keys { emit(.expired(id)) }
        pending.removeAll()
        if code != lastFailure { emit(.unavailable(code)) }
        lastFailure = code
    }

    private func attach() {
        guard !stopped, source == nil else { return }
        let fd = open(directory.path, O_EVTONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return fail(errno) }
        let listener = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete, .revoke], queue: work)
        let generation = watchID
        listener.setEventHandler { [weak self] in
            guard let self, self.watchID == generation, let flags = self.source?.data else { return }
            if !flags.intersection([.delete, .rename, .revoke]).isEmpty {
                self.detach()
                self.attach()
            } else {
                self.scan()
            }
        }
        listener.setCancelHandler { close(fd) }
        source = listener
        listener.resume()
        scan(first: true)
    }

    private func scan(first: Bool = false) {
        var info = stat()
        guard stat(directory.path, &info) == 0 else { return fail(errno) }
        lastModification = info.st_mtimespec
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [], options: [.skipsHiddenFiles])
        } catch {
            return fail((error as? CocoaError)?.code == .fileReadNoPermission ? EACCES : EIO)
        }
        if first {
            lastFailure = nil
            emit(.watching)
        }
        var present = Set<CaptureID>()
        var added: [Capture] = []
        // Ignore old screenshots synced, moved, or renamed into this directory.
        let limit = max(since, Int64((Date().timeIntervalSince1970 - 30) * 1_000_000_000))
        for url in files {
            guard let shot = Capture(url: url) else { continue }
            present.insert(shot.id)
            if let previous = pending[shot.id], previous.url != shot.url {
                // Follow an in-flight save by file identity, keeping its original clipboard checkpoint.
                pending[shot.id] = shot
                if latest?.id == shot.id {
                    latest = shot
                    decode(shot)
                } else { added.append(shot) }
            } else if !known.contains(shot.id), shot.id.created >= limit,
                      latest.map({ shot.id > $0.id }) ?? true {
                pending[shot.id] = shot
                emit(.discovered(shot))
                added.append(shot)
            }
        }
        for id in pending.keys.filter({ !present.contains($0) }) {
            pending[id] = nil
            emit(.expired(id))
        }
        known = present
        for item in added.sorted(by: { $0.id > $1.id }) { inspect(item) }
    }

    private func inspect(_ shot: Capture, attempt: Int = 0) {
        guard !stopped, pending[shot.id] == shot else { return }
        guard latest.map({ shot.id > $0.id }) ?? true else {
            pending[shot.id] = nil
            emit(.expired(shot.id))
            return
        }
        guard Capture(url: shot.url) == shot else { scan(); return }
        // macOS can add the metadata a few milliseconds after file creation.
        guard shot.isScreenshot else {
            if attempt < Self.delays.count {
                work.asyncAfter(deadline: .now() + Self.delays[attempt]) { [weak self] in
                    self?.inspect(shot, attempt: attempt + 1)
                }
            } else {
                pending[shot.id] = nil
                emit(.expired(shot.id))
            }
            return
        }
        if let old = latest, pending.removeValue(forKey: old.id) != nil {
            emit(.expired(old.id))
        }
        latest = shot
        emit(.began(shot))
        decode(shot)
    }

    private func decode(_ shot: Capture, attempt: Int = 0) {
        guard !stopped, latest == shot, pending[shot.id] == shot else { return }
        decoder.async { [weak self] in
            let payload = autoreleasepool { ImagePayload.read(shot) }
            guard let self else { return }
            self.work.async { [self] in
                guard !self.stopped, self.latest == shot, self.pending[shot.id] == shot else { return }
                if Capture(url: shot.url) != shot {
                    // A rename starts a new decode in scan(). A deleted or
                    // replaced file must never publish the old decoder's result.
                    self.scan()
                    if self.pending[shot.id] == shot {
                        self.pending[shot.id] = nil
                        self.emit(.expired(shot.id))
                    }
                    return
                }
                if payload == nil, attempt < Self.delays.count {
                    self.work.asyncAfter(deadline: .now() + Self.delays[attempt]) { [weak self] in
                        self?.decode(shot, attempt: attempt + 1)
                    }
                } else {
                    self.pending[shot.id] = nil
                    self.emit(.finished(shot, payload))
                }
            }
        }
    }

    deinit { source?.cancel() }
}
