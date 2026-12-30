import AppKit
import EventKit

// MARK: - Local calendar

struct IslandAppointment: Equatable {
    let id: String
    let title: String
    let start: Date

    func activity(at date: Date) -> IslandActivity? {
        let interval = start.timeIntervalSince(date)
        guard interval > -15, interval <= 600 else { return nil }
        let remaining = Int(ceil(interval / 60))
        let reading = remaining < 1 ? "Now" : "In \(remaining)m"
        return IslandActivity(kind: .calendar, id: id, title: title, reading: reading,
                              trailing: start.formatted(date: .omitted, time: .shortened), action: .calendar)
    }
}

struct AgendaHighlights {
    private var seen = [String: Date]()

    mutating func update(_ appointments: [IslandAppointment], at now: Date, board: inout ActivityBoard) {
        seen = seen.filter { $0.value > now }
        let eligible = appointments.compactMap { item in item.activity(at: now).map { (item, $0) } }
        board.retainCalendar(Set(eligible.map { $0.0.id }))
        for (next, activity) in eligible {
            let delta = next.start.timeIntervalSince(now)
            let stage = delta <= 0 ? "now" : delta <= 60 ? "soon" : "upcoming"
            let key = next.id + "|" + stage
            if seen[key] == nil {
                board.put(activity, now: now)
                seen[key] = next.start.addingTimeInterval(60)
            } else {
                board.refresh(activity)
            }
        }
    }
}

// A single serial queue owns the store. Only the title, start time and an
// occurrence identifier leave this queue. No calendar data is sent or saved.
// Only the private serial queue accesses the EventKit store.
final class IslandCalendar: @unchecked Sendable {
    private let queue = DispatchQueue(label: "notchisland.events", qos: .utility)
    private lazy var store = EKEventStore()

    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func request(_ completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async { [self] in
            store.requestFullAccessToEvents { granted, _ in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    func fetch(now: Date, completion: @escaping @MainActor @Sendable ([IslandAppointment]) -> Void) {
        queue.async { [self] in
            guard Self.allowed else { DispatchQueue.main.async { completion([]) }; return }
            let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-15),
                                                      end: now.addingTimeInterval(12 * 60), calendars: nil)
            let upcoming = store.events(matching: predicate).compactMap { event -> IslandAppointment? in
                guard !event.isAllDay, event.status != .canceled, let start = event.startDate,
                      start > now.addingTimeInterval(-15),
                      !((event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined })
                else { return nil }
                let name = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return IslandAppointment(id: event.calendarItemIdentifier + "-" + String(start.timeIntervalSince1970),
                                         title: name.isEmpty ? "Calendar event" : name, start: start)
            }.sorted { $0.start < $1.start }
            DispatchQueue.main.async { completion(upcoming) }
        }
    }
}

// MARK: - Download tracking

struct DownloadSample: Equatable {
    let path: URL
    let bytes: Int64
    let total: Int64?
    let inode: UInt64

    static let suffixes: Set<String> = ["crdownload", "download", "part", "opdownload", "partial"]
    var destination: URL { path.deletingPathExtension() }
    static func read(_ url: URL) -> Self? {
        let manager = FileManager.default
        guard let attrs = try? manager.attributesOfItem(atPath: url.path),
              let type = attrs[.type] as? FileAttributeType else { return nil }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        if type == .typeRegular {
            return Self(path: url, bytes: (attrs[.size] as? NSNumber)?.int64Value ?? 0, total: nil, inode: inode)
        }
        // Safari uses a package with a partial payload and, on some versions,
        // a progress plist. Never read download payloads or follow symlinks.
        guard type == .typeDirectory, url.pathExtension.lowercased() == "download" else { return nil }
        let metadata = url.appendingPathComponent("Info.plist")
        var received: Int64 = 0
        var total: Int64?
        if let info = try? manager.attributesOfItem(atPath: metadata.path),
           info[.type] as? FileAttributeType == .typeRegular,
           let size = info[.size] as? NSNumber, size.intValue <= 512 * 1024,
           let data = try? Data(contentsOf: metadata),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            func count(_ key: String) -> Int64? {
                let n = (dict[key] as? NSNumber)?.int64Value ?? (dict[key] as? String).flatMap { Int64($0) }
                return n.flatMap { $0 > 0 ? $0 : nil }
            }
            received = count("DownloadEntryProgressBytesSoFar") ?? 0
            total = count("DownloadEntryProgressTotalToLoad")
        }
        var payloadID = inode
        let payload = url.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
        if let file = try? manager.attributesOfItem(atPath: payload.path),
           file[.type] as? FileAttributeType == .typeRegular {
            // A growing payload can be ahead of Safari's last plist flush.
            // Do not mistake a preallocated file for a completed transfer.
            let length = (file[.size] as? NSNumber)?.int64Value ?? 0
            if length < (total ?? Int64.max) { received = max(length, received) }
            payloadID = (file[.systemFileNumber] as? NSNumber)?.uint64Value ?? inode
        }
        return Self(path: url, bytes: received, total: total, inode: payloadID)
    }
}

// Browsers can publish download progress to Finder even when the temporary
// file itself has no total size. Treat the proxy as read-only. Match only
// downloads in the selected directory, never copies, uploads or unrelated jobs.
struct PublishedDownload: Equatable {
    let name: String
    let bytes: Int64
    let total: Int64

    init?(_ item: Progress, in folder: URL) {
        // Foundation populates fileURL and fileOperationKind lazily for a
        // remote proxy. Read the published metadata as one snapshot first.
        let info = item.userInfo
        let operation = info[.fileOperationKindKey] as? String ?? item.fileOperationKind?.rawValue
        guard item.kind == .file, operation == Progress.FileOperationKind.downloading.rawValue,
              !item.isCancelled, let url = info[.fileURLKey] as? URL ?? item.fileURL, url.isFileURL,
              url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
        else { return nil }
        let count = item.totalUnitCount
        let completed = item.completedUnitCount
        guard count > 0, completed >= 0, completed <= count else { return nil }
        name = url.lastPathComponent
        bytes = completed
        total = count
    }
}

// One snapshot describes the entire watch folder. Completion of one file
// cannot orphan a rail or clear the progress of another download.
struct DownloadSnapshot: Equatable {
    var active: [DownloadSample] = []
    var completion: IslandActivity?
    var quiet = false

    var card: IslandActivity? {
        guard let first = active.first else { return nil }
        let bytes = active.reduce(0.0) { $0 + Double(max(0, $1.bytes)) }
        // When even one size is unknown, a numeric aggregate would be misleading.
        let sizes = active.compactMap(\.total)
        let known = sizes.count == active.count && sizes.allSatisfy { $0 > 0 }
        let total = sizes.reduce(0.0) { $0 + Double($1) }
        let progress = known ? min(0.99, bytes / total) : nil
        let amount = bytes == 0 ? "Starting" : ByteCountFormatter.string(
            fromByteCount: Int64(min(bytes, Double(Int64.max).nextDown)), countStyle: .file)
        let title = active.count == 1 ? first.destination.lastPathComponent : "\(active.count) downloads"
        return IslandActivity(kind: .download, id: "transfers", title: title,
                              reading: progress.map { "\(Int($0 * 100 + 1e-9))%" } ?? amount,
                              progress: progress, quietTransfer: quiet)
    }
}

struct DownloadTracker {
    private var names: Set<String>?
    private var previous: [String: DownloadSample] = [:]
    private var tracked: Set<String> = []
    private var originals: [String: Destination] = [:]
    private var lastActivity = Date.distantPast

    private struct Destination: Equatable {
        let inode: UInt64
        let bytes: Int64
        init?(_ path: URL) {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
                  attrs[.type] as? FileAttributeType == .typeRegular else { return nil }
            inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
            bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        }
    }

    // Establish a baseline on activation. Old, abandoned partials stay silent
    // until they actually grow. A disappearing partial alone is a cancellation.
    mutating func scan(_ folder: URL, now: Date, namesChanged: Bool = true,
                       published: [String: PublishedDownload] = [:]) throws -> DownloadSnapshot {
        let current: Set<String>
        let partials: [String]
        if !namesChanged, let names {
            current = names
            partials = Array(previous.keys)
        } else {
            current = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            partials = current.filter { DownloadSample.suffixes.contains(($0 as NSString).pathExtension.lowercased()) }
        }
        let added = namesChanged ? current.subtracting(names ?? current) : []
        var samples: [String: DownloadSample] = [:]
        for name in partials {
            guard let sample = DownloadSample.read(folder.appendingPathComponent(name)) else {
                // Recover a rename even if the directory notification was coalesced.
                if !namesChanged { return try scan(folder, now: now, published: published) }
                continue
            }
            let live = published[name] ?? published[sample.destination.lastPathComponent]
            var reading = sample
            if let live {
                reading = DownloadSample(path: sample.path, bytes: live.bytes, total: live.total, inode: sample.inode)
            } else if sample.total == nil, let old = previous[name], old.inode == sample.inode, let total = old.total {
                // Some browsers withdraw progress before the final rename. A
                // file already allocated to its total size is not progress.
                let bytes = sample.bytes < total ? max(old.bytes, sample.bytes) : old.bytes
                reading = DownloadSample(path: sample.path, bytes: bytes,
                                         total: total, inode: sample.inode)
            }
            samples[name] = reading
            if (names != nil && previous[name] != reading) || (live != nil && !tracked.contains(name)) {
                lastActivity = now
                // A new transfer can replace the partial between directory events.
                // The previous transfer's destination is now part of the baseline.
                if tracked.insert(name).inserted || previous[name]?.inode != sample.inode {
                    originals[name] = Destination(sample.destination)
                }
            }
        }
        var completed = Set<String>()
        let destinations = Set(samples.values.map { $0.destination.lastPathComponent })
        var disappeared = Set<String>()
        for (key, old) in previous where samples[key] == nil {
            let original = originals.removeValue(forKey: key)
            guard tracked.remove(key) != nil else { continue }
            let expected = old.destination.lastPathComponent
            disappeared.insert(expected)
            let candidates = [expected] + added.filter { $0 != expected && samples[$0] == nil }.sorted()
            var copied = false
            let renamed = candidates.first { name in
                guard current.contains(name), !name.hasPrefix("."), !destinations.contains(name),
                      let final = Destination(folder.appendingPathComponent(name)) else { return false }
                if old.inode != 0 && final.inode == old.inode { return true }
                // A browser may copy into a placeholder instead of renaming.
                // An empty or truncated placeholder also survives cancellation.
                if name == expected && final != original && final.bytes > 0 && final.bytes >= old.bytes {
                    copied = true
                }
                return false
            }
            if let renamed { completed.insert(renamed) }
            else if copied { completed.insert(expected) }
        }
        // A small file may be finished by the first directory notification.
        // Check only for the presence of browser metadata, never the source URL.
        for name in added where !name.hasPrefix(".") && samples[name] == nil && !completed.contains(name) {
            guard !destinations.contains(name), !disappeared.contains(name) else { continue }
            let url = folder.appendingPathComponent(name)
            if getxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, XATTR_NOFOLLOW) > 0,
               Destination(url) != nil {
                completed.insert(name)
            }
        }
        var result = DownloadSnapshot(active: tracked.sorted().compactMap { samples[$0] })
        // Stalled or paused downloads keep their bar, without endless motion.
        result.quiet = !result.active.isEmpty && now.timeIntervalSince(lastActivity) >= 25
        if let name = completed.sorted().first {
            let title = completed.count > 1 ? "\(completed.count) downloads finished" : name
            result.completion = IslandActivity(kind: .downloaded, id: "finished-" + name, title: title,
                                               reading: "100%", progress: 1,
                                               action: .reveal(folder.appendingPathComponent(name)))
        }
        names = current
        previous = samples
        return result
    }

    var hasPartials: Bool { !previous.isEmpty }
    var hasActive: Bool { !tracked.isEmpty }
}

// Queue-confined state. The observer owns its directory descriptor and retries.
final class DownloadFolderObserver: @unchecked Sendable {
    private let folder: URL
    private let queue = DispatchQueue(label: "notchisland.downloads", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var tracker = DownloadTracker()
    private var lastActive: [DownloadSample] = []
    private var wasQuiet = false
    private var subscription: Any?
    private var subscriptionID: UUID?
    private var publishers: [UUID: Progress] = [:]
    private var pending: DispatchWorkItem?
    private var poll: DispatchWorkItem?
    private var unchangedPolls = 0
    private var paused = false
    private var retry: DispatchWorkItem?
    private var unavailable = false
    private var failureCount = 0
    private let deliver: @MainActor @Sendable (DownloadSnapshot?) -> Void

    init(folder: URL, deliver: @escaping @MainActor @Sendable (DownloadSnapshot?) -> Void) {
        self.folder = folder
        self.deliver = deliver
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.source == nil, !self.paused else { return }
            self.retry?.cancel()
            self.retry = nil
            let fd = open(self.folder.path, O_EVTONLY | O_DIRECTORY | O_CLOEXEC)
            guard fd >= 0 else { self.failed(); return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .revoke], queue: self.queue)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in
                guard let self, let flags = self.source?.data else { return }
                if !flags.isDisjoint(with: [.rename, .delete, .revoke]) { self.failed(); return }
                self.scheduleScan()
            }
            self.source = source
            self.observePublishedProgress()
            source.resume()
            self.scan()
        }
    }

    private func scheduleScan() {
        guard !paused, pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.scan()
        }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func observePublishedProgress() {
        guard subscription == nil else { return }
        let generation = UUID()
        subscriptionID = generation
        subscription = Progress.addSubscriber(forFileURL: folder) { [weak self] proxy in
            let id = UUID()
            // The file URL can arrive just after this callback. Sample it
            // with directory changes, never guess from the last filename.
            self?.queue.async { [weak self] in
                guard self?.subscriptionID == generation else { return }
                self?.publishers[id] = proxy
                self?.scheduleScan()
            }
            return { [weak self] in
                self?.queue.async { [weak self] in
                    guard self?.subscriptionID == generation else { return }
                    self?.publishers[id] = nil
                    self?.scheduleScan()
                }
            }
        }
    }

    func setPaused(_ pause: Bool) {
        queue.async { [weak self] in
            guard let self, self.paused != pause else { return }
            self.paused = pause
            if pause { self.retry?.cancel(); self.poll?.cancel() }
            else if self.source == nil { self.start() }
            else { self.scan() }
        }
    }

    private func scan(namesChanged: Bool = true) {
        guard !paused, source != nil else { return }
        do {
            let items = publishers.values.compactMap { PublishedDownload($0, in: folder) }
            // Duplicate publishers for the same URL are ambiguous. Fall back
            // to the file size until there is a unique owner.
            let readings = Dictionary(grouping: items, by: \.name).compactMapValues { $0.count == 1 ? $0[0] : nil }
            let snapshot = try tracker.scan(folder, now: Date(), namesChanged: namesChanged, published: readings)
            let changed = unavailable || snapshot.completion != nil || snapshot.active != lastActive ||
                snapshot.quiet != wasQuiet
            unchangedPolls = (namesChanged || changed) ? 0 : min(30, unchangedPolls + 1)
            if changed {
                lastActive = snapshot.active
                wasQuiet = snapshot.quiet
                DispatchQueue.main.async { [deliver] in deliver(snapshot) }
            }
            unavailable = false
            failureCount = 0
        } catch { failed(); return }
        poll?.cancel()
        // Directory events cover starts and renames. While partials exist,
        // refresh just their metadata for progress, including Safari packages.
        if tracker.hasPartials {
            let item = DispatchWorkItem { [weak self] in self?.scan(namesChanged: false) }
            poll = item
            // Old, abandoned partials can back off to 30 s. A paused live
            // transfer should pick up within three seconds when it resumes.
            let delay: TimeInterval = unchangedPolls < 8 ? 1 : tracker.hasActive ? 3 : unchangedPolls >= 30 ? 30 : 5
            queue.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    private func failed() {
        source?.cancel()
        source = nil
        subscriptionID = nil
        if let subscription { Progress.removeSubscriber(subscription) }
        subscription = nil
        publishers.removeAll()
        pending?.cancel()
        pending = nil
        poll?.cancel()
        tracker = DownloadTracker()
        lastActive = []
        wasQuiet = false
        unchangedPolls = 0
        if !unavailable { DispatchQueue.main.async { [deliver] in deliver(nil) } }
        unavailable = true
        retry?.cancel()
        guard !paused else { return }
        let item = DispatchWorkItem { [weak self] in self?.start() }
        retry = item
        let delays = [2, 5, 15, 30, 60]
        queue.asyncAfter(deadline: .now() + .seconds(delays[failureCount]), execute: item)
        failureCount = min(failureCount + 1, delays.count - 1)
    }

    deinit {
        if let subscription { Progress.removeSubscriber(subscription) }
        retry?.cancel()
        source?.cancel()
        pending?.cancel()
        poll?.cancel()
    }
}
