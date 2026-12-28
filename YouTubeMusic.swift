import AppKit
import ApplicationServices
import ImageIO
import OSLog

// Safari assigns a different bundle identifier to every Add to Dock app.
// Verify the web manifest as well as the URL of the live player page.
enum YouTubeMusicApp {
    static func isMusicURL(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https" && url.host?.lowercased() == "music.youtube.com"
            && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
    }

    static func isMusicApp(_ url: URL?) -> Bool {
        guard let url, let bundle = Bundle(url: url),
              bundle.bundleIdentifier?.hasPrefix("com.apple.Safari.WebApp.") == true,
              let manifest = bundle.object(forInfoDictionaryKey: "WKManifestURL") as? String else { return false }
        return isMusicURL(URL(string: manifest))
    }

    static var running: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { app in
            !app.isTerminated && app.bundleIdentifier?.hasPrefix("com.apple.Safari.WebApp.") == true
                && isMusicApp(app.bundleURL)
        }
    }

    static var installed: URL? {
        if let app = running?.bundleURL { return app }
        let fm = FileManager.default
        for folder in [fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
                       URL(fileURLWithPath: "/Applications")] {
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles])) ?? []
            if let url = files.first(where: { $0.pathExtension == "app" && isMusicApp($0) }) { return url }
        }
        return nil
    }

    // On newer systems Accessibility is reserved for designated assistive
    // apps. Use the main privacy pane and name the app-control section.
    static var privacyPane: String {
        if #available(macOS 27.3, *) { return "" }
        return "Accessibility"
    }

    // Only explicit player and setup actions can show the system prompt.
    @MainActor static func requestAccess() {
        guard !AXIsProcessTrusted() else { return }
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        let suffix = privacyPane.isEmpty ? "" : "?Privacy_" + privacyPane
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security" + suffix) {
            NSWorkspace.shared.open(url)
        }
    }
}

// The player links to public album pages. Keep only their IDs, never the
// user's queue, tracking parameters, cookies or browser session.
struct YouTubeCover: Equatable {
    let url: URL
    var isAlbum: Bool { YouTubeMusicApp.isMusicURL(url) }

    init?(link: URL?) {
        guard let link, YouTubeMusicApp.isMusicURL(link),
              let components = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return nil }
        func identifier(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value
        }
        func valid(_ id: String) -> Bool {
            (6...120).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) ||
                    byte == 45 || byte == 95
            }
        }
        let path = components.path
        let id = String(path.dropFirst("/browse/".count))
        let canonical: String
        if path.hasPrefix("/browse/"), id.hasPrefix("MPRE"), valid(id) {
            canonical = "https://music.youtube.com/browse/\(id)"
        } else if path == "/playlist", let list = identifier("list"), list.hasPrefix("OLAK5uy"), valid(list) {
            canonical = "https://music.youtube.com/playlist?list=\(list)"
        } else if path == "/watch", let video = identifier("v"), video.count == 11, valid(video) {
            canonical = "https://i.ytimg.com/vi/\(video)/hqdefault.jpg"
        } else { return nil }
        guard let url = URL(string: canonical) else { return nil }
        self.url = url
    }

    static func isImageURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return ["yt3.googleusercontent.com", "lh3.googleusercontent.com", "yt3.ggpht.com",
                "i.ytimg.com", "i1.ytimg.com", "i2.ytimg.com", "i3.ytimg.com", "i4.ytimg.com"].contains(host)
    }

    static func imageURL(in html: String) -> URL? {
        // Match only the album's own Open Graph image, not a recommendation.
        let tag = #"<meta\b(?=[^>]*\bproperty\s*=\s*["']og:image["'])[^>]*\bcontent\s*=\s*["']([^"']+)["']"#
        guard let re = try? NSRegularExpression(pattern: tag, options: .caseInsensitive),
              let result = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(result.range(at: 1), in: html) else { return nil }
        let value = html[range].replacingOccurrences(of: "&amp;", with: "&")
        guard let url = URL(string: value), isImageURL(url) else { return nil }
        return url
    }
}

// Independent of the player queue so slow artwork can never delay Next.
final class YouTubeCoverLoader: NSObject, URLSessionTaskDelegate {
    static let shared = YouTubeCoverLoader()
    private let images = CoverCache()
    private final class CoverCache: @unchecked Sendable {
        let storage: NSCache<NSURL, CoverAsset> = {
            let cache = NSCache<NSURL, CoverAsset>()
            cache.countLimit = 24
            return cache
        }()
    }
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 8
        return URLSession(configuration: config, delegate: shared, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, let original = task.originalRequest?.url else { completionHandler(nil); return }
        let allowed = YouTubeMusicApp.isMusicURL(original) ? YouTubeMusicApp.isMusicURL(url) : YouTubeCover.isImageURL(url)
        completionHandler(allowed ? request : nil)
    }

    private func data(_ url: URL, image: Bool) async throws -> Data {
        let limit = image ? 5_000_000 : 1_500_000
        let (bytes, response) = try await Self.session.bytes(from: url)
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= limit,
              response.mimeType?.hasPrefix(image ? "image/" : "text/html") == true else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }

    func cached(_ source: YouTubeCover) -> CoverAsset? {
        images.storage.object(forKey: source.url as NSURL)
    }

    func load(_ source: YouTubeCover) async throws -> CoverAsset {
        if let cached = cached(source) { return cached }
        var url = source.url
        if source.isAlbum {
            let page = try await data(url, image: false)
            guard let image = YouTubeCover.imageURL(in: String(decoding: page, as: UTF8.self)) else {
                throw URLError(.cannotParseResponse)
            }
            url = image
        }
        let payload = try await data(url, image: true)
        guard let image = await CoverAsset.prepare(payload, side: 640, minimum: 48) else {
            try Task.checkCancellation()
            throw URLError(.cannotDecodeContentData)
        }
        try Task.checkCancellation()
        images.storage.setObject(image, forKey: source.url as NSURL)
        return image
    }
}

// Keep text parsing independent of AX so it can be exercised without permission.
struct YouTubeSong: Equatable {
    let title: String
    let artist: String
    let playing: Bool
    let position: Double
    let duration: Double
    let album: String
    let cover: YouTubeCover?
    let recording: YouTubeCover?

    static func time(_ text: String) -> Double? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0
        for (i, component) in parts.enumerated() {
            guard !component.isEmpty, component.count <= 4, component.allSatisfy(\.isNumber),
                  let value = Int(component), i == 0 || value < 60 else { return nil }
            seconds = seconds * 60 + value
        }
        return Double(seconds)
    }

    static func times(_ text: String) -> (position: Double, duration: Double)? {
        let fields = text.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard fields.count == 2, let position = time(fields[0]), let duration = time(fields[1]),
              duration > 0, position <= duration else { return nil }
        return (position, duration)
    }

    static func playingState(_ label: String) -> Bool? {
        let name = label.lowercased().components(separatedBy: " (")[0].trimmingCharacters(in: .whitespaces)
        switch name {
        case "pause", "暂停", "暫停", "一時停止", "pausar", "pausa", "mettre en pause", "pausieren", "일시중지", "일시 중지", "pauzeren", "пауза", "duraklat", "wstrzymaj", "إيقاف مؤقت": return true
        case "play", "replay", "播放", "重新播放", "再生", "reproducir", "lecture", "lire", "wiedergabe", "riproduci", "reproduzir", "재생", "afspelen", "воспроизвести", "oynat", "odtwórz", "تشغيل": return false
        default: return nil
        }
    }

    init?(title: String, artist: String, playing: Bool, position: Double, duration: Double,
          album: String = "", cover: YouTubeCover? = nil, recording: YouTubeCover? = nil) {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let byline = artist.components(separatedBy: " • ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prefix = byline + " - "
        if !byline.isEmpty && name.lowercased().hasPrefix(prefix.lowercased()) { name.removeFirst(prefix.count) }
        // WebKit can supply a raw accessibility maximum when the clock is
        // missing. Bound it like the native players before converting to Int.
        guard !name.isEmpty, position.isFinite, duration.isFinite, position >= 0,
              duration > 0, duration <= 86_400_000, position <= duration else { return nil }
        self.title = name
        self.artist = byline
        self.playing = playing
        self.position = position
        self.duration = duration
        self.album = album
        self.cover = cover
        self.recording = recording ?? (cover?.isAlbum == false ? cover : nil)
    }

    func track() -> Track {
        let name = MusicPlayer.youtube.rawValue
        var track = Track(app: name, title: title, artist: artist, playing: playing, pos: position, dur: duration,
                          key: Track.identity(player: name, id: recording?.url.absoluteString ?? "",
                                              title: title, artist: artist, album: album, duration: duration))
        track.album = album
        track.youtubeCover = cover
        return track
    }

    static func sliderValue(seconds: Double, duration: Double, maximum: Double) -> Double? {
        guard seconds.isFinite, duration.isFinite, maximum.isFinite, duration > 0, maximum > 0 else { return nil }
        return min(1, max(0, seconds / duration)) * maximum
    }
}

// WebKit briefly drops the toolbar or shows a zero duration between songs.
// Hold the last complete sample without moving its timestamp or extending the
// grace period on each poll. A quit or revoked permission clears it at once.
struct YouTubeHandoff {
    private var pid: pid_t?
    private var previous: Track?
    private var lastSample: TimeInterval = 0
    private(set) var holding = false

    mutating func resolve(_ sample: Track?, pid: pid_t?, now: TimeInterval) -> Track? {
        if self.pid != pid { previous = nil; self.pid = pid }
        holding = false
        guard pid != nil else { return nil }
        if let sample {
            previous = sample
            lastSample = now
        } else if previous != nil && now - lastSample < 7 {
            holding = true
        } else {
            previous = nil
        }
        return previous
    }
}

// YouTube reports time in whole seconds. A successful Accessibility write
// alone does not mean the media element has actually moved.
struct YouTubeSeek {
    // A jump far outside the buffered part of the song can take several
    // seconds. Give the web player time while keeping short jumps responsive.
    static let loadLimit: TimeInterval = 6.5

    struct Pending {
        let key: String
        let target: Double
        let startedAt: TimeInterval
        func age(at now: TimeInterval) -> TimeInterval { max(0, now - startedAt) }
    }

    enum Delivery {
        case slider, timeline(position: Double, origin: Double? = nil)
        case changed, loading, noTimeline, noBounds, noWindow, blocked, permission

        var status: String {
            // Log only the delivery method, never a song or position.
            if case .timeline = self { return "timeline" }
            return String(describing: self)
        }
    }
    enum Response: Equatable {
        case waiting, confirmed, tryTimeline, retryTimeline, correct(Double), moved, failed, cancelled
    }
    // Keep at most one successful measurement in memory. Never transfer a
    // correction to a different song or extrapolate far from the measured area.
    struct Calibration {
        let key: String
        let at: Double
        let correction: Double

        func adjustment(for seconds: Double, key: String) -> Double {
            guard self.key == key, at > 0, seconds > 0 else { return 0 }
            let scale = seconds / at
            guard (0.5...1.5).contains(scale) else { return 0 }
            return correction * scale
        }
    }
    // A position such as 31.85 can be reported as "0:31" several times
    // before the next second arrives. Don't move the highlight back across
    // the selected line when the counter switches to another whole second.
    struct Anchor {
        let key: String
        let target: Double
        let reported: Double
        let startedAt: Date
        let playing: Bool

        init(request: YouTubeSeek, sample: Track) {
            key = sample.key
            target = min(sample.dur, max(sample.pos, request.target))
            reported = sample.pos
            startedAt = sample.sampledAt
            playing = sample.playing
        }

        func position(for sample: Track, at date: Date) -> Double? {
            guard sample.key == key, sample.playing == playing else { return nil }
            guard playing else { return sample.pos == reported ? target : nil }
            let elapsed = max(0, date.timeIntervalSince(startedAt))
            let projected = target + elapsed
            guard sample.pos >= reported, sample.pos <= projected + 0.3,
                  projected - sample.pos < 1.65,
                  sample.pos != reported || elapsed <= 1.1 else { return nil }
            return min(sample.dur, max(sample.pos, projected))
        }
    }
    let key: String
    let target: Double
    let delivery: Delivery
    let sentAt: TimeInterval
    var adjustment: Double = 0
    var corrected = false
    var lineEnd: Double?
    var retried = false
    var sawBuffering = false
    var sliderOrigin: Double? = nil

    private var longJump: Bool {
        guard case let .timeline(_, origin?) = delivery else { return false }
        return abs(target - origin) >= 20
    }

    func nextPoll(at now: TimeInterval) -> TimeInterval {
        let elapsed = now - sentAt
        if elapsed > 2 { return 0.24 }
        if elapsed > 0.65 { return 0.12 }
        return 0.055
    }

    func response(to sample: Track?, holding: Bool, now: TimeInterval) -> Response {
        guard let sample, sample.key == key else { return .cancelled }
        let elapsed = max(0, now - sentAt)
        // During a seek the web app can temporarily replace the player bar.
        // A cached timestamp is no evidence that the command was ignored.
        if holding { return elapsed < Self.loadLimit ? .waiting : .cancelled }
        let timeout = sawBuffering || longJump ? Self.loadLimit : 2.2
        // WebKit rounds coordinates to CSS pixels. The closest point may
        // land just before a second boundary, especially on a narrow player.
        let advance = sample.playing ? elapsed : 0
        var landed = target
        var origin = sliderOrigin
        if case let .timeline(position, before) = delivery {
            landed = position - adjustment
            origin = before
        }
        let moved = origin.map { sample.pos < $0 || sample.pos > $0 + ceil(advance) } ?? false
        // YouTube reports the integer part of time. A change to the
        // requested second confirms the click even if the fraction is lost.
        // The same rounded reading cannot prove a fractional jump. Preserve
        // the real clock and wait for a changed or precise slider value.
        if let origin, origin == sample.pos, abs(target - origin) > 0.001,
           floor(origin) == floor(target) {
            return elapsed < 0.48 ? .waiting : .failed
        }
        if sample.pos >= floor(min(target, landed)),
           sample.pos <= max(target, landed) + advance + 0.75 { return .confirmed }
        if moved, let lineEnd, sample.pos >= target, sample.pos < lineEnd,
           sample.pos - target <= 2.0 + advance {
            // The requested line is already audible. Let it keep playing.
            return .moved
        }
        if let origin, moved, (target - origin) * (sample.pos - origin) > 0 {
            // Estimate the center of the reported second. Only correct a
            // clear jump toward this target, never a stale or unrelated seek.
            let fraction = sample.pos.rounded(.down) == sample.pos ? 0.5 : 0
            let delta = target - (sample.pos + fraction - min(0.22, advance / 2))
            if abs(delta) <= 0.85 { return .confirmed }
            let limit = min(9, max(2, sample.dur * 0.045))
            let correction = adjustment + delta
            if !corrected, abs(correction) <= limit, abs(delta) <= limit,
               elapsed >= 0.09, elapsed < 1.0,
               target + correction > 0, target + correction < sample.dur {
                return .correct(correction)
            }
            if corrected && abs(delta) <= 1.1 { return .confirmed }
            if elapsed >= 0.45 && abs(delta) <= limit { return .moved }
        }
        // A correction is only attempted after a real jump. The original
        // jump still stands if the thumb ignores a smaller second motion.
        if corrected && elapsed >= 0.45 { return .moved }
        if elapsed >= 1 && moved { return .moved }
        guard elapsed < timeout else { return .failed }
        if case .slider = delivery, elapsed >= 0.22 { return .tryTimeline }
        // A click can be swallowed by the thumb or by a change in focus.
        // Retry only a delivered click with a known starting time and no
        // evidence of a seek, loading, a correction, or another user action.
        if origin != nil, !moved, !corrected, !retried, !sawBuffering,
           elapsed >= (longJump ? 1.15 : 0.45) { return .retryTimeline }
        return .waiting
    }
}

// A web progress indicator is often read-only. Address a click to the
// verified player window only, with the cursor left in place.
struct YouTubeTimeline {
    let point: CGPoint
    let window: CGRect
    let position: Double
    private let track: CGRect
    private let duration: Double

    // The web slider's touch target can extend past the viewport at both
    // ends. The visible track sits between its insets along the toolbar's
    // top edge. These are candidates only. Always hit-test the selected
    // position against the actual seek element before delivering an event.
    static func candidates(seconds: Double, duration: Double, reported: CGRect?,
                           toolbar: CGRect?, window: CGRect, playButton: CGRect? = nil) -> [Self] {
        var targets: [Self] = []
        func add(_ rect: CGRect) {
            guard let timeline = Self(seconds: seconds, duration: duration, bar: rect, window: window),
                  !targets.contains(where: {
                      abs($0.point.x - timeline.point.x) < 0.5 && abs($0.point.y - timeline.point.y) < 0.5
                  }) else { return }
            targets.append(timeline)
        }
        let strip = toolbar?.intersection(window)
        let player = strip.flatMap { !$0.isNull && (24...180).contains($0.height) ? $0 : nil }
        if let reported, !reported.isEmpty, !reported.isInfinite, reported.height <= 80 {
            let clipped = reported.intersection(window)
            // The player row spans the rendered line. AX may expose only
            // part of the slider's transparent margins near a scrollbar.
            if let player, player.width >= window.width * 0.8,
               abs(player.minY - reported.midY) < 48,
               abs(player.width - reported.width) <= 80 {
                add(CGRect(x: player.minX, y: reported.minY, width: player.width, height: reported.height))
            }
            let inset = max(0, window.minX - reported.minX, reported.maxX - window.maxX)
            if inset > 0, inset <= 40 {
                // Preserve the space used by a vertical scrollbar on one side.
                let inner = reported.insetBy(dx: inset, dy: 0)
                if inner.width >= 0.8 * window.width { add(inner) }
            }
            if clipped.width >= 0.8 * reported.width { add(clipped) }
        }
        func edge(_ y: CGFloat, widthOf rect: CGRect) {
            add(CGRect(x: rect.minX, y: y - 0.5, width: rect.width, height: 1))
        }
        if let player { edge(player.minY + 1, widthOf: player) }
        // Some accessibility trees include the slider's touch padding in
        // the toolbar frame. The Play button is centered in the bottom row.
        if let playButton, window.contains(playButton) {
            let bottom = player?.maxY ?? window.maxY
            let rowHeight = 2 * (bottom - playButton.midY)
            if (44...120).contains(rowHeight) {
                edge(bottom - rowHeight + 1, widthOf: player ?? window)
            }
        }
        // The playhead, the thin progress stroke and the contact area can
        // be separate WebKit elements. Try different heights at the same time,
        // including when the toolbar itself is missing from the AX tree.
        if let first = targets.first {
            for offset: CGFloat in [-2, 2, -5, 5, -9, 9, -13, 13] {
                edge(first.point.y + offset, widthOf: first.track)
            }
        }
        if let player {
            for offset: CGFloat in [0, -1, 3, -3, 6, -6, 12, 16] { edge(player.minY + offset, widthOf: player) }
        }
        return targets
    }

    init?(seconds: Double, duration: Double, bar: CGRect, window: CGRect) {
        guard let fraction = YouTubeSong.sliderValue(seconds: seconds, duration: duration, maximum: 1),
              !window.isInfinite, !bar.isInfinite, !window.isEmpty, !bar.isEmpty,
              bar.width >= 64, bar.height > 0, bar.height <= 80,
              bar.minX.isFinite, bar.minY.isFinite, window.width.isFinite, window.height.isFinite,
              window.insetBy(dx: -1, dy: -1).contains(bar) else { return nil }
        // WebKit truncates fractional clientX. Round in window coordinates,
        // including on displays to the left of the main screen.
        let localX = (bar.minX - window.minX + bar.width * fraction).rounded()
        let x = min(bar.maxX - 1, max(bar.minX + 1, window.minX + localX))
        let point = CGPoint(x: x, y: bar.midY)
        guard window.contains(point) else { return nil }
        self.point = point
        self.window = window
        self.position = (point.x - bar.minX) / bar.width * duration
        self.track = bar
        self.duration = duration
    }

    // Limit horizontal retries to the nearest pixel on each side and keep the
    // entire movement within the same small fraction of a second.
    static func verified(_ candidates: [Self], current: Double, alternate: Bool = false,
                         hit: (CGPoint) -> Bool) -> Self? {
        // A press on the slider thumb itself may focus it without changing
        // the value. Prefer an exposed part of the same vertical slice.
        if let first = candidates.first,
           alternate || abs(first.position - current) * first.track.width <= 20 * first.duration {
            let offsets: [CGFloat] = alternate ? [14, -14, 11, -11, 8, -8, 4, -4, 2, -2]
                                               : [-10, 10, -7, 7, -4, 4, -2, 2]
            for offset in offsets {
                let edge = CGRect(x: first.track.minX, y: first.point.y + offset - 0.5,
                                  width: first.track.width, height: 1)
                if let near = Self(seconds: first.position, duration: first.duration, bar: edge,
                                   window: first.window), hit(near.point) { return near }
            }
        }
        if let exact = candidates.first(where: { hit($0.point) }) { return exact }
        for offset in [1.0, -1.0] {
            for choice in candidates.prefix(6) {
                let step = choice.duration / choice.track.width
                guard step <= 0.4 else { continue }
                guard let nearby = Self(seconds: choice.position + offset * step, duration: choice.duration,
                                        bar: choice.track, window: choice.window),
                      nearby.point != choice.point, hit(nearby.point) else { continue }
                return nearby
            }
        }
        return nil
    }

    func events(windowID: CGWindowID, primaryHeight: CGFloat) -> (down: CGEvent, up: CGEvent)? {
        guard windowID > 0, primaryHeight.isFinite, primaryHeight > 0 else { return nil }
        // AppKit can't resolve a different process's NSWindow. The event is
        // encoded in the target window's top-left coordinate system.
        let location = CGPoint(x: point.x - window.minX, y: primaryHeight - (point.y - window.minY))
        // A nonactivating island can take input while WebKit still reports
        // its own window as focused. Use the same nonactivating press in
        // both cases. The modifier is local to these two events only.
        let modifiers: NSEvent.ModifierFlags = [.command]
        let number = Int.random(in: 1...Int(Int16.max))
        func event(_ type: NSEvent.EventType) -> CGEvent? {
            let down = type == .leftMouseDown
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(windowID), context: nil,
                    eventNumber: number, clickCount: 1, pressure: down ? 1 : 0)?.cgEvent else { return nil }
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowID))
            return event
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return nil }
        return (down, up)
    }
}

// The adapter runs on the player's serial work queue. Read only the named
// player toolbar of the verified web app. Never send system-wide media keys.
final class YouTubeMusicBridge {
    private var pid: pid_t?
    private var toolbar: AXUIElement?
    private var page: AXUIElement?
    private var playerWindow: AXUIElement?
    private var retryAfter: TimeInterval = 0
    private var handoff = YouTubeHandoff()
    var holding: Bool { handoff.holding }
    private enum Connection: String { case closed, permission, waitingForPlayer, changingTrack, connected }
    private var connection = Connection.closed
    private let log = Logger(subsystem: "com.local.notchisland", category: "YouTubeMusic")

    private struct Controls {
        let previous: AXUIElement?
        let toggle: AXUIElement
        let next: AXUIElement?
        let seek: AXUIElement?
        let playing: Bool
        let song: YouTubeSong?
    }

    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func string(_ element: AXUIElement, _ key: String) -> String {
        (attribute(element, key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func role(_ element: AXUIElement) -> String { string(element, kAXRoleAttribute) }

    private func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private func label(_ element: AXUIElement) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            let value = string(element, key)
            if value.hasPrefix("https://music.youtube.com/") || value.hasPrefix("music.youtube.com/") { continue }
            if !value.isEmpty { return value }
        }
        // Safari can put heading and artist text one level below the label.
        for child in children(element).prefix(3) where role(child) == "AXStaticText" {
            let value = string(child, kAXValueAttribute)
            if !value.isEmpty { return value }
        }
        return ""
    }

    private func url(_ element: AXUIElement, key: String = kAXURLAttribute) -> URL? {
        let raw = attribute(element, key)
        if let value = raw as? URL { return value }
        guard let text = raw as? String, !text.isEmpty else { return nil }
        return URL(string: text)
    }

    private func linkCover(_ element: AXUIElement) -> YouTubeCover? {
        for key in [kAXURLAttribute, kAXValueAttribute] {
            guard let link = url(element, key: key) else { continue }
            if let source = YouTubeCover(link: link) { return source }
            let text = link.absoluteString
            if text.hasPrefix("music.youtube.com/") { return YouTubeCover(link: URL(string: "https://" + text)) }
            if link.scheme == nil, text.hasPrefix("/") && !text.hasPrefix("//") {
                return YouTubeCover(link: URL(string: "https://music.youtube.com" + text))
            }
        }
        return nil
    }

    private func findBar(in window: AXUIElement) -> (AXUIElement, AXUIElement)? {
        // Skip ordinary Safari windows, menus, search fields, playlists and
        // recommendation rows. The player is a toolbar under AXWebArea.
        var queue = [(window, 0)]
        var index = 0
        let deadline = ProcessInfo.processInfo.systemUptime + 0.40
        while index < min(60, queue.count), ProcessInfo.processInfo.systemUptime < deadline {
            let (node, depth) = queue[index]
            index += 1
            let type = role(node)
            if type == "AXWebArea" {
                guard YouTubeMusicApp.isMusicURL(url(node)) else { continue }
                for candidate in children(node).reversed().prefix(32) where role(candidate) == "AXToolbar" {
                    let name = label(candidate).lowercased()
                    if name == "player bar" || name == "播放器栏" || name == "播放器列"
                        || children(candidate).contains(where: { string($0, "AXDOMIdentifier") == "play-pause-button" }) {
                        return (node, candidate)
                    }
                }
            } else if depth < 8 && ["AXWindow", "AXGroup", "AXSplitGroup", "AXTabGroup", "AXScrollArea",
                                    "AXLayoutArea", "AXLayoutItem", "AXUnknown"].contains(type) {
                queue.append(contentsOf: children(node).prefix(20).map { ($0, depth + 1) })
            }
        }
        return nil
    }

    private func read(_ bar: AXUIElement, on area: AXUIElement) -> Controls? {
        guard let pageURL = url(area), YouTubeMusicApp.isMusicURL(pageURL) else { return nil }
        var previous: AXUIElement?, toggle: AXUIElement?, next: AXUIElement?, seek: AXUIElement?
        var playback: Bool?
        var title = "", artist = "", album = ""
        var cover: YouTubeCover?
        var recording: YouTubeCover?
        var time: (position: Double, duration: Double)?
        var loadingTime = false
        for node in children(bar).prefix(48) {
            switch role(node) {
            case "AXButton":
                let text = label(node)
                let name = text.lowercased().components(separatedBy: " (")[0]
                let id = string(node, "AXDOMIdentifier")
                if id == "previous-button" || id == "previous-song-button" { previous = node }
                else if id == "next-button" || id == "next-song-button" { next = node }
                else if let playing = YouTubeSong.playingState(text) { toggle = node; playback = playing }
                else if id == "play-pause-button", let state = YouTubeSong.playingState(string(node, kAXHelpAttribute)) {
                    toggle = node; playback = state
                }
                else if ["previous", "previous song", "上一首", "上一曲", "前へ", "anterior", "précédent", "zurück", "precedente", "이전", "vorige", "anterior música"].contains(name) { previous = node }
                else if ["next", "next song", "下一首", "下一曲", "次へ", "siguiente", "suivant", "weiter", "successivo", "próxima", "próximo", "다음", "volgende"].contains(name) { next = node }
            case "AXHeading":
                title = label(node)
            case "AXLink":
                if let source = linkCover(node) {
                    if source.isAlbum {
                        album = label(node)
                        cover = source
                    } else { recording = source; if cover == nil { cover = source } }
                } else if artist.isEmpty { artist = label(node) }
            case "AXStaticText":
                let text = string(node, kAXValueAttribute)
                if let values = YouTubeSong.times(text) { time = values }
                else if text.contains(":") && text.contains("/") { loadingTime = true }
                else if title.isEmpty, time != nil, !text.hasPrefix("•") { title = text }
            case "AXProgressIndicator", "AXSlider":
                let name = label(node).lowercased()
                if name.contains("seek") || string(node, "AXDOMIdentifier") == "progress-bar" { seek = node }
            default: break
            }
        }
        guard let toggle, let playback else { return nil }
        if time == nil, !loadingTime, let seek,
           let current = attribute(seek, kAXValueAttribute) as? NSNumber,
           let maximum = attribute(seek, kAXMaxValueAttribute) as? NSNumber {
            time = (current.doubleValue, maximum.doubleValue)
        }
        if let seek, let current = attribute(seek, kAXValueAttribute) as? NSNumber,
           let maximum = attribute(seek, kAXMaxValueAttribute) as? NSNumber,
           let stamp = time, maximum.doubleValue > 0 {
            let position = current.doubleValue / maximum.doubleValue * stamp.duration
            // Only trust a higher-resolution read that agrees with the bar clock.
            if position.isFinite, position >= 0, position <= stamp.duration,
               position.rounded(.down) == stamp.position, abs(position - stamp.position) > 0.001 {
                time = (position, stamp.duration)
            }
        }
        let song = time.flatMap { YouTubeSong(title: title, artist: artist, playing: playback,
                                               position: $0.position, duration: $0.duration, album: album,
                                               cover: cover ?? YouTubeCover(link: pageURL), recording: recording) }
        return Controls(previous: previous, toggle: toggle, next: next, seek: seek, playing: playback, song: song)
    }

    private func current(in application: NSRunningApplication?, immediate: Bool = false) -> Controls? {
        guard let app = application, !app.isTerminated, YouTubeMusicApp.isMusicApp(app.bundleURL),
              AXIsProcessTrusted() else { pid = nil; toolbar = nil; page = nil; playerWindow = nil; return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if pid != app.processIdentifier {
            pid = app.processIdentifier
            toolbar = nil; page = nil; retryAfter = 0
        }
        if let page, let toolbar, let controls = read(toolbar, on: page) { return controls }
        toolbar = nil; page = nil; playerWindow = nil
        guard immediate || now >= retryAfter else { return nil }
        retryAfter = now + 0.12
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.20)
        let windows = (attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        for window in windows.prefix(3) {
            if let (area, bar) = findBar(in: window), let controls = read(bar, on: area) {
                page = area; toolbar = bar; retryAfter = 0
                playerWindow = window
                return controls
            }
        }
        return nil
    }

    func track(in app: NSRunningApplication?) -> Track? {
        let controls = current(in: app)
        let track = handoff.resolve(controls?.song?.track(), pid: pid, now: ProcessInfo.processInfo.systemUptime)
        if holding { toolbar = nil; page = nil }
        let state: Connection = app == nil ? .closed : !AXIsProcessTrusted() ? .permission :
            holding ? .changingTrack : track == nil ? .waitingForPlayer : .connected
        if state != connection {
            connection = state
            log.notice("Web player connection: \(state.rawValue, privacy: .public)")
        }
        return track
    }

    @discardableResult
    func send(_ command: String, in app: NSRunningApplication?) -> Bool {
        guard let controls = current(in: app, immediate: true) else { return false }
        let button: AXUIElement?
        switch command {
        case "play": if controls.playing { return true }; button = controls.toggle
        case "playpause": button = controls.toggle
        case "previous track": button = controls.previous
        case "next track": button = controls.next
        default: return false
        }
        guard let button else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    private func frame(_ element: AXUIElement) -> CGRect? {
        guard let origin = attribute(element, kAXPositionAttribute), CFGetTypeID(origin) == AXValueGetTypeID(),
              let extent = attribute(element, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &point),
              AXValueGetValue(extent as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    private func windowNumber(for pid: pid_t, matching frame: CGRect) -> CGWindowID? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let matches = windows.compactMap { info -> CGWindowID? in
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  abs(rect.minX - frame.minX) <= 1, abs(rect.minY - frame.minY) <= 1,
                  abs(rect.width - frame.width) <= 1, abs(rect.height - frame.height) <= 1 else { return nil }
            return (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value
        }
        return matches.count == 1 ? matches.first : nil
    }

    private func hitsTimeline(_ seek: AXUIElement, at point: CGPoint, pid: pid_t) -> Bool {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.2)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success else { return false }
        for _ in 0..<4 {
            guard let node = hit else { break }
            if CFEqual(node, seek) { return true }
            guard let parent = attribute(node, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            hit = (parent as! AXUIElement)
        }
        return false
    }

    func seek(to seconds: Double, key: String, in app: NSRunningApplication?,
              useTimeline: Bool, alternate: Bool = false) -> YouTubeSeek.Delivery {
        guard let app, !app.isTerminated else { return .changed }
        guard let controls = current(in: app, immediate: true), let song = controls.song else {
            return AXIsProcessTrusted() ? .loading : .permission
        }
        guard song.track().key == key else { return .changed }
        guard let seek = controls.seek else {
            toolbar = nil
            return .noTimeline
        }
        var writable = DarwinBoolean(false)
        // WebKit exposes the ARIA progress indicator as settable even when
        // the site ignores value writes. Go straight to the timeline for it.
        if !useTimeline, role(seek) == "AXSlider",
           AXUIElementIsAttributeSettable(seek, kAXValueAttribute as CFString, &writable) == .success,
           writable.boolValue {
            let max = (attribute(seek, kAXMaxValueAttribute) as? NSNumber)?.doubleValue ?? song.duration
            if let value = YouTubeSong.sliderValue(seconds: seconds, duration: song.duration, maximum: max),
               AXUIElementSetAttributeValue(seek, kAXValueAttribute as CFString, NSNumber(value: value)) == .success {
                return .slider
            }
        }
        guard CGPreflightPostEventAccess() else { return .permission }
        let pid = app.processIdentifier
        guard let playerWindow, let bounds = frame(playerWindow),
              let windowID = windowNumber(for: pid, matching: bounds) else { return .noWindow }
        let bar = frame(seek)
        let player = toolbar.flatMap(frame)
        let options = YouTubeTimeline.candidates(seconds: seconds, duration: song.duration, reported: bar,
                                                toolbar: player, window: bounds, playButton: frame(controls.toggle))
        guard !options.isEmpty else { toolbar = nil; return .noBounds }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.22
        guard let target = YouTubeTimeline.verified(options, current: song.position, alternate: alternate, hit: {
            ProcessInfo.processInfo.systemUptime < deadline && hitsTimeline(seek, at: $0, pid: pid)
        }) else {
            toolbar = nil
            return .blocked
        }
        guard let page, YouTubeMusicApp.isMusicURL(url(page)), !app.isTerminated,
              frame(playerWindow) == bounds, toolbar.flatMap(frame) == player, frame(seek) == bar,
              let toolbar, let latest = read(toolbar, on: page), let latestSong = latest.song,
              latestSong.track().key == key,
              let latestSeek = latest.seek, CFEqual(latestSeek, seek) else {
            self.toolbar = nil
            log.notice("Seek: player changed during click")
            return .blocked
        }
        let focused = app.isActive
        guard let events = target.events(windowID: windowID, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height),
              hitsTimeline(seek, at: target.point, pid: pid), !app.isTerminated,
              frame(playerWindow) == bounds else { self.toolbar = nil; return .blocked }
        events.down.postToPid(pid)
        events.up.postToPid(pid)
        log.notice("Timeline delivery: \(focused ? "foreground" : "background", privacy: .public)")
        return .timeline(position: target.position, origin: latestSong.position)
    }
}
