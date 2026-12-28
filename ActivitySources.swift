import AppKit
import EventKit

// MARK: - Stable GitHub releases

struct IslandVersion: Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ text: String) {
        let value = text.hasPrefix("v") ? text.dropFirst() : text[...]
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({
            !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } &&
                ($0.count == 1 || $0.first != "0")
        }), let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]) else { return nil }
        major = a; minor = b; patch = c
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

struct IslandRelease: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    static let endpoint = URL(string: "https://api.github.com/repos/William168899/NotchIsland/releases/latest")!
    static let page = URL(string: "https://github.com/William168899/NotchIsland/releases/latest")!

    static func newer(_ tag: String, than installed: String) -> Bool {
        guard let version = IslandVersion(tag), let local = IslandVersion(installed) else { return false }
        return version > local
    }

    static func check(installed: String, session: URLSession) async throws -> String? {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Notcha", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == endpoint.host, data.count <= 2_000_000 else { throw URLError(.badServerResponse) }
        let release = try JSONDecoder().decode(Self.self, from: data)
        guard !release.draft, !release.prerelease, IslandVersion(release.tag_name) != nil,
              IslandVersion(installed) != nil else { throw URLError(.cannotParseResponse) }
        return newer(release.tag_name, than: installed) ? release.tag_name : nil
    }
}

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
    var progress: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, max(0, Double(bytes) / Double(total)))
    }

    var card: IslandActivity {
        let amount = bytes == 0 ? "Starting" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let reading = progress.map { "\(min(99, Int($0 * 100)))%" } ?? amount
        return IslandActivity(kind: .download, id: path.lastPathComponent,
                              title: destination.lastPathComponent, reading: reading,
                              progress: progress, trailing: progress == nil ? "Downloading" : nil)
    }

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
            received = max(0, (dict["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value ?? 0)
            total = (dict["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
        }
        var payloadID = inode
        let payload = url.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
        if let file = try? manager.attributesOfItem(atPath: payload.path),
           file[.type] as? FileAttributeType == .typeRegular {
            if received == 0 { received = (file[.size] as? NSNumber)?.int64Value ?? 0 }
            payloadID = (file[.systemFileNumber] as? NSNumber)?.uint64Value ?? inode
        }
        return Self(path: url, bytes: received, total: total, inode: payloadID)
    }
}

struct DownloadTracker {
    enum Change: Equatable {
        case showing(IslandActivity)
        case refreshing(IslandActivity)
        case cancelled(String)
    }
    private var names: Set<String>?
    private var previous: [String: DownloadSample] = [:]
    private var lastShown: [String: Date] = [:]
    private var tracked: Set<String> = []

    // Establish a baseline on activation. Old, abandoned partials stay silent
    // until they actually grow. A disappearing partial alone is a cancellation.
    mutating func scan(_ folder: URL, now: Date, namesChanged: Bool = true) throws -> [Change] {
        let current: Set<String>
        let partials: [String]
        if !namesChanged, let names {
            current = names
            partials = Array(previous.keys)
        } else {
            current = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            partials = current.filter { DownloadSample.suffixes.contains(($0 as NSString).pathExtension.lowercased()) }
                .sorted()
        }
        let added = namesChanged ? current.subtracting(names ?? current) : []
        var samples: [String: DownloadSample] = [:]
        var changes = [Change]()
        for name in partials.sorted() {
            guard let sample = DownloadSample.read(folder.appendingPathComponent(name)) else {
                samples[name] = previous[name]
                continue
            }
            samples[name] = sample
            guard names != nil, previous[name] != sample else { continue }
            tracked.insert(name)
            if now.timeIntervalSince(lastShown[name] ?? .distantPast) >= 45 {
                changes.append(.showing(sample.card))
                lastShown[name] = now
            } else {
                changes.append(.refreshing(sample.card))
            }
        }
        var completed = Set<String>()
        for (key, old) in previous where !current.contains(key) {
            lastShown[key] = nil
            guard tracked.remove(key) != nil else { continue }
            let expected = old.destination.lastPathComponent
            let candidates = [expected] + added.filter { $0 != expected && samples[$0] == nil }.sorted()
            if let match = candidates.first(where: { name in
                guard current.contains(name), !name.hasPrefix("."),
                      let attrs = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path),
                      attrs[.type] as? FileAttributeType == .typeRegular else { return false }
                if name == expected && added.contains(name) { return true }
                return old.inode != 0 && (attrs[.systemFileNumber] as? NSNumber)?.uint64Value == old.inode
            }) {
                completed.insert(match)
            } else {
                changes.append(.cancelled(key))
            }
        }
        // A small file may be finished by the first directory notification.
        // Check only for the presence of browser metadata, never the source URL.
        for name in added where !name.hasPrefix(".") && samples[name] == nil && !completed.contains(name) {
            // Firefox can create an empty destination before its .part has finished.
            guard !samples.values.contains(where: { $0.destination.lastPathComponent == name }) else { continue }
            let url = folder.appendingPathComponent(name)
            if getxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, XATTR_NOFOLLOW) > 0,
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               attrs[.type] as? FileAttributeType == .typeRegular {
                completed.insert(name)
            }
        }
        if let name = completed.sorted().first {
            let title = completed.count > 1 ? "\(completed.count) downloads finished" : name
            changes.append(.showing(IslandActivity(kind: .downloaded, id: "finished-" + name, title: title,
                                                   reading: "Done", action: .reveal(folder.appendingPathComponent(name)))))
        }
        names = current
        previous = samples
        return changes
    }

    var hasPartials: Bool { !previous.isEmpty }
}

// Queue-confined state. The observer owns its directory descriptor and retries.
final class DownloadFolderObserver: @unchecked Sendable {
    private let folder: URL
    private let queue = DispatchQueue(label: "notchisland.downloads", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var tracker = DownloadTracker()
    private var pending: DispatchWorkItem?
    private var poll: DispatchWorkItem?
    private var unchangedPolls = 0
    private var paused = false
    private var retry: DispatchWorkItem?
    private var unavailable = false
    private var failureCount = 0
    private let deliver: @MainActor @Sendable ([DownloadTracker.Change]?) -> Void

    init(folder: URL, deliver: @escaping @MainActor @Sendable ([DownloadTracker.Change]?) -> Void) {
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
                guard !self.paused, self.pending == nil else { return }
                let work = DispatchWorkItem { [weak self] in
                    self?.pending = nil
                    self?.scan()
                }
                self.pending = work
                self.queue.asyncAfter(deadline: .now() + 0.15, execute: work)
            }
            self.source = source
            source.resume()
            self.scan()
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
            let changes = try tracker.scan(folder, now: Date(), namesChanged: namesChanged)
            unchangedPolls = (namesChanged || !changes.isEmpty) ? 0 : min(30, unchangedPolls + 1)
            if unavailable || !changes.isEmpty { DispatchQueue.main.async { [deliver] in deliver(changes) } }
            unavailable = false
            failureCount = 0
        } catch { failed(); return }
        poll?.cancel()
        // Directory events cover starts and renames. While partials exist,
        // refresh just their metadata for progress, including Safari packages.
        if tracker.hasPartials {
            let item = DispatchWorkItem { [weak self] in self?.scan(namesChanged: false) }
            poll = item
            let delay: TimeInterval = unchangedPolls >= 30 ? 30 : unchangedPolls >= 8 ? 5 : 1
            queue.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    private func failed() {
        source?.cancel()
        source = nil
        pending?.cancel()
        pending = nil
        poll?.cancel()
        tracker = DownloadTracker()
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
        retry?.cancel()
        source?.cancel()
        pending?.cancel()
        poll?.cancel()
    }
}
