import AppKit
import ImageIO

// All player scripting, AX reads and transport actions are serialized here.
// The main actor owns the displayed state. No UI state is mutated by this queue.
final class PlayerReader: @unchecked Sendable {
    let youtube = YouTubeMusicBridge()
    // Keep authorized players live while the setup window is open.
    private let requiresMusicConsent = InstallGuide.pending() ||
        UserDefaults.standard.string(forKey: "completedInstallGuide") != nil
    // Only used on the music queue. A skipped player must not open a consent
    // dialog immediately after the user finishes the guide. Recheck periodically
    // so later changes in System Settings and the guide take effect automatically.
    private var automationChecks: [MusicPlayer: (pid: pid_t, until: TimeInterval, allowed: Bool)] = [:]
    let queue = DispatchQueue(label: "notchisland.music")

    func fetchTrack(webApp: NSRunningApplication?, preferred: MusicPlayer,
                            current: MusicPlayer?, previousKey: String,
                            checkingJump: Bool, retryArtwork: Bool) -> Track? {
        dispatchPrecondition(condition: .onQueue(queue))
        if checkingJump, current == .youtube, let web = youtube.track(in: webApp) {
            if web.key == previousKey { return web }
        }
        guard var t = Track.select(preferred: preferred, current: current, read: { player in
            if player == .youtube { return self.youtube.track(in: webApp) }
            return self.nativeTrack(player)
        }) else { return nil }
        if t.key != previousKey {
            if t.app == "Music" {
                let script = """
                with timeout of 2 seconds
                    tell application "Music"
                        set t to current track
                        set wordsText to lyrics of t
                        if wordsText is missing value then return ""
                        set trackIdentifier to ""
                        try
                            set trackIdentifier to persistent ID of t as text
                        end try
                        return {trackIdentifier, name of t, artist of t, wordsText}
                    end tell
                end timeout
                """
                let result = NSAppleScript(source: script)?.executeAndReturnError(nil)
                if let text = Self.musicPayload(result, for: t)?.stringValue {
                    t.musicLyrics = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        if t.key != previousKey || (retryArtwork && t.app != MusicPlayer.youtube.rawValue) {
            t.artFetched = true
            switch MusicPlayer(rawValue: t.app) {
            case .spotify: break
            case .music: t.art = musicArt(for: t)
            case .youtube: t.art = webApp?.icon
            case nil: break
            }
            if let art = t.art { t.palette = .sample(art) }
        }
        return t
    }

    private func nativeTrack(_ player: MusicPlayer) -> Track? {
        let name = player.rawValue
        guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID)
            .first(where: { !$0.isTerminated }) else { return nil }
        if requiresMusicConsent {
            let now = ProcessInfo.processInfo.systemUptime
            if let cached = automationChecks[player], cached.pid == process.processIdentifier, cached.until > now {
                guard cached.allowed else { return nil }
            } else {
                let allowed = MusicAuthorization.check(player, prompt: false) == .granted
                automationChecks[player] = (process.processIdentifier, now + (allowed ? 30 : 2), allowed)
                guard allowed else { return nil }
            }
        }
        let script: String
        if name == "Spotify" {
            script = """
            tell application "Spotify"
            set t to current track
            set d to (ASCII character 31)
            set albumName to ""
            try
                set albumName to album of t as text
            end try
            set trackIdentifier to ""
            try
                set trackIdentifier to id of t as text
            end try
            return (name of t) & d & (artist of t) & d & (player state as string) & d & ((player position * 100) as integer) & d & ((duration of t / 1000) as integer) & d & (artwork url of t) & d & trackIdentifier & d & albumName
            end tell
            """
        } else {
            script = """
            tell application "Music"
            set t to current track
            set d to (ASCII character 31)
            set albumName to ""
            try
                set albumName to album of t as text
            end try
            set trackIdentifier to ""
            try
                set trackIdentifier to persistent ID of t as text
            end try
            return (name of t) & d & (artist of t) & d & (player state as string) & d & ((player position * 100) as integer) & d & ((duration of t) as integer) & d & "" & d & trackIdentifier & d & albumName
            end tell
            """
        }
        var err: NSDictionary?
        guard let out = NSAppleScript(source: "with timeout of 1 second\n\(script)\nend timeout")?.executeAndReturnError(&err).stringValue else { return nil }
        let p = out.components(separatedBy: "\u{1F}")
        guard p.count >= 5 else { return nil }
        var t = Track(app: name, title: p[0], artist: p[1], playing: p[2] == "playing",
                      pos: (Double(p[3]) ?? 0) / 100, dur: Double(p[4]) ?? 0, key: "\(name)|\(p[0])|\(p[1])")
        if p.count > 6 { t.resumeID = p[6] }
        if p.count > 7 { t.album = p[7] }
        guard t.pos.isFinite, t.dur.isFinite, (0...86_400_000).contains(t.dur) else { return nil }
        t.key = Track.identity(player: name, id: t.resumeID, title: t.title, artist: t.artist,
                               album: t.album, duration: t.dur)
        if p.count > 5 { t.artworkURL = p[5] }
        return t
    }

    // Metadata, embedded lyrics and artwork arrive in separate requests.
    // Two different recordings can share the same name and artist.
    static func musicPayload(_ result: NSAppleEventDescriptor?, for track: Track) -> NSAppleEventDescriptor? {
        guard let result, result.numberOfItems == 4,
              track.resumeID.isEmpty || result.atIndex(1)?.stringValue == track.resumeID,
              result.atIndex(2)?.stringValue == track.title,
              result.atIndex(3)?.stringValue == track.artist else { return nil }
        return result.atIndex(4)
    }

    private func musicArt(for track: Track) -> NSImage? {
        let script = """
        with timeout of 2 seconds
            tell application "Music"
                set t to current track
                set trackIdentifier to ""
                try
                    set trackIdentifier to persistent ID of t as text
                end try
                return {trackIdentifier, name of t, artist of t, data of artwork 1 of t}
            end tell
        end timeout
        """
        let result = NSAppleScript(source: script)?.executeAndReturnError(nil)
        guard let data = Self.musicPayload(result, for: track)?.data else { return nil }
        return CoverAsset.thumbnail(data)
    }

}

struct NativeReadGrace {
    private var track: String?
    private var start: TimeInterval = 0
    mutating func shouldHold(key: String, at now: TimeInterval) -> Bool {
        if track != key { track = key; start = now }
        return !key.isEmpty && now - start < 2.5
    }
}

struct ArtworkRetry {
    private var attempt = 0
    private var next: TimeInterval?
    mutating func failed(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let delays = [1.0, 3, 8, 20, 45]
        next = attempt < delays.count ? now + delays[attempt] : nil
        attempt += 1
    }
    func due(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        next.map { $0 <= now } ?? false
    }
}

// ImageIO bounds the decoded allocation and forces decompression on the worker.
final class CoverAsset: @unchecked Sendable {
    let image: NSImage
    let palette: AlbumPalette

    init(_ image: NSImage) {
        self.image = image
        palette = .sample(image)
    }

    static func prepare(_ data: Data, side: Int = 840, minimum: Int = 1) async -> CoverAsset? {
        guard !Task.isCancelled else { return nil }
        let decode = Task.detached(priority: .userInitiated) { () -> CoverAsset? in
            guard !Task.isCancelled, let image = thumbnail(data, side: side, minimum: minimum),
                  !Task.isCancelled else { return nil }
            return CoverAsset(image)
        }
        return await withTaskCancellationHandler(operation: {
            let prepared = await decode.value
            return Task.isCancelled ? nil : prepared
        }, onCancel: { decode.cancel() })
    }

    static func thumbnail(_ data: Data, side: Int = 840, minimum: Int = 1) -> NSImage? {
        guard !data.isEmpty, data.count <= 16 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: side,
                                       kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceShouldCacheImmediately: true]
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              min(frame.width, frame.height) >= minimum else { return nil }
        return NSImage(cgImage: frame, size: .zero)
    }
}
