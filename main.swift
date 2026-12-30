// Notcha v2: a free "Dynamic Island" for the MacBook notch.
// Build and register the local study reader: bash install.sh
import SwiftUI
import AppKit
import Combine
import CryptoKit
import CoreAudio
import AudioToolbox
import IOKit.ps
import OSLog
import UniformTypeIdentifiers

// MARK: - Geometry
struct Geo: Equatable {
    let notchH: CGFloat
    let notchW: CGFloat
    var centerOffset: CGFloat = 0
    let side: CGFloat = 49
    var cw: CGFloat { notchW + side * 2 }
    var coverSide: CGFloat { min(27, notchH - 4) }
    var coverRadius: CGFloat { min(7, coverSide / 3) }

    // NSScreen areas are already expressed in the user's scaled points.
    // Round outward once at the backing pixel boundary so controls never
    // encroach on a half-point edge of the camera housing.
    static func measured(frame: CGRect, top: CGFloat, left: CGRect?, right: CGRect?, scale: CGFloat) -> Self {
        let pixels = scale.isFinite && scale >= 1 ? scale : 1
        func up(_ n: CGFloat) -> CGFloat { ceil(n * pixels) / pixels }
        let hasInset = top.isFinite && top > 0 && top <= 96
        if hasInset, let left, let right, !left.isEmpty, !right.isEmpty {
            let x1 = floor(left.width * pixels) / pixels
            let x2 = up(frame.width - right.width)
            let width = x2 - x1
            let shift = (x1 + x2 - frame.width) / 2
            if width >= 64, width <= min(480, frame.width * 0.5), abs(shift) < frame.width * 0.1 {
                return Self(notchH: max(24, up(top)), notchW: width, centerOffset: shift)
            }
        }
        // Displays without a cutout have no auxiliary areas. Keep a stable
        // compact size across menu-bar auto-hide and full-screen changes.
        let fallback = hasInset ? 190 : min(190, max(152, (frame.width * 0.12).rounded()))
        return Self(notchH: hasInset ? max(24, up(top)) : 32, notchW: fallback)
    }

    func center(on screen: CGRect) -> CGFloat { screen.midX + centerOffset }
    func collapsedCover(on screen: CGRect) -> Path {
        let rect = CGRect(x: center(on: screen) - cw / 2 + (side - coverSide) / 2,
                          y: screen.maxY - (notchH + coverSide) / 2, width: coverSide, height: coverSide)
        return RoundedRectangle(cornerRadius: coverRadius, style: .continuous).path(in: rect)
    }
    // An even panel width keeps idle Play centered on odd-width camera cutouts.
    var ow: CGFloat { max(504, ceil(notchW / 2) * 2 + 272) }
    var oh: CGFloat { notchH + 180 }
    var idleWidth: CGFloat { max(350, ceil(notchW / 2) * 2 + 180) }
    var idleHeight: CGFloat { notchH + 46 }
    let shelfHeight: CGFloat = 40
    var pageHeight: CGFloat { notchH + 312 }

}

// MARK: - Helpers
struct AlbumPalette: Equatable {
    let wash: Color
    let edge: Color
    let accent: Color
    // Compact bars sit directly on the menu bar, where the bright text
    // accent and a white highlight used to wash out almost all album color.
    var meter: Color = Color(white: 0.71)

    static let graphite = Self(wash: Color(red: 0.30, green: 0.35, blue: 0.43),
                               edge: Color(red: 0.29, green: 0.33, blue: 0.41),
                               accent: Color(red: 0.87, green: 0.92, blue: 1),
                               meter: Color(red: 0.45, green: 0.59, blue: 0.76))
    static let silver = Self(wash: Color(white: 0.37), edge: Color(white: 0.48), accent: .white)

    // Keep distinct artwork colors separate. Averaging opposite hues can give
    // a gray wash even on a very colorful cover. Sample once on the music queue.
    static func sample(_ image: NSImage) -> Self {
        let side = 24
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return .graphite }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        defer { withExtendedLifetime(context) {} }
        var hues = [Swatch](repeating: Swatch(), count: 12)
        for i in stride(from: 0, to: side * side * 4, by: 4) where pixels[i + 3] >= 128 {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i+1]) / 255, b = Double(pixels[i+2]) / 255
            let chroma = max(r, g, b) - min(r, g, b)
            guard chroma > 0.07 else { continue }
            let hue = NSColor(srgbRed: r, green: g, blue: b, alpha: 1).hueComponent
            let index = Int((hue * CGFloat(hues.count)).rounded()) % hues.count
            hues[index].weight += chroma
            hues[index].rgb += SIMD3(r, g, b) * chroma
        }
        guard let primary = hues.max(by: { $0.weight < $1.weight }), primary.weight >= 4 else { return .silver }
        let secondary = hues.filter {
            guard $0.weight >= primary.weight * 0.16 else { return false }
            let distance = abs($0.color.hueComponent - primary.color.hueComponent)
            return min(distance, 1 - distance) > 0.12
        }.max(by: { $0.weight < $1.weight })
        let color = primary.color
        let accent = Color(hue: color.hueComponent, saturation: color.saturationComponent * 0.38, brightness: 1)
        let lightness = 0.21 * color.redComponent + 0.72 * color.greenComponent + 0.07 * color.blueComponent
        let meter = Color(hue: color.hueComponent,
                          saturation: min(0.74, max(0.36, color.saturationComponent * 0.88)),
                          brightness: 0.91 - 0.22 * lightness / max(0.01, color.brightnessComponent))
        return Self(wash: primary.tint, edge: (secondary ?? primary).tint, accent: accent, meter: meter)
    }

    private struct Swatch {
        var weight: Double = 0
        var rgb = SIMD3<Double>.zero
        var color: NSColor {
            let v = rgb / weight
            return NSColor(srgbRed: v.x, green: v.y, blue: v.z, alpha: 1)
        }
        var tint: Color {
            let c = color
            // Keep yellow and green covers from washing out white type.
            let lightness = 0.21 * c.redComponent + 0.72 * c.greenComponent + 0.07 * c.blueComponent
            return Color(hue: c.hueComponent, saturation: min(0.94, c.saturationComponent * 1.12),
                         brightness: 0.91 - 0.32 * lightness / c.brightnessComponent)
        }
    }
}

func fmt(_ s: Int) -> String { String(format: "%d:%02d", max(s, 0) / 60, max(s, 0) % 60) }

func musicPlayerIsOpen() -> Bool {
    ["com.spotify.client", "com.apple.Music"].contains {
        !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
    }
}

// MARK: - Model
struct LyricLine: Equatable {
    struct Cue: Equatable {
        let time: Double
        let text: String
    }
    let time: Double
    let text: String
    let cues: [Cue]

    // Keep every supplied boundary. A single cue can contain a whole
    // phrase, so estimate only the words inside that particular interval.
    func timed(until end: Double, pace: Double? = nil) -> LyricLine {
        guard !text.isEmpty else { return self }
        var groups: [Cue] = []
        for cue in cues {
            if let last = groups.last, last.time == cue.time, !cue.text.isEmpty {
                groups[groups.count - 1] = Cue(time: last.time, text: last.text + cue.text)
            } else {
                groups.append(cue)
            }
        }
        if groups.isEmpty { groups.append(Cue(time: time, text: text)) }
        var result: [Cue] = []
        for index in groups.indices {
            let cue = groups[index]
            let limit = index + 1 < groups.count ? groups[index + 1].time : end
            let words = Self.tokens(cue.text)
            guard words.count > 1, limit > cue.time else {
                result.append(cue)
                continue
            }
            // Allocate spare time to sustained vowels and phrase endings.
            // Anchor every estimate to its own line so errors cannot accumulate.
            let stretch = words.map { word -> Double in
                // Repeated vowels, ellipses and dashes can mark a sustained note.
                let token = word.trimmingCharacters(in: .whitespaces).lowercased()
                var previous: Character?
                var run = 0, longest = 0
                for letter in token {
                    run = letter == previous ? run + 1 : 1
                    if "aeiouy".contains(letter) { longest = max(longest, run) }
                    previous = letter
                }
                let trail = ["…", "...", "—", "~", "～"].contains { token.hasSuffix($0) }
                return max(trail ? 1 : 0, Double(max(0, longest - 2)))
            }
            let weights = words.enumerated().map { index, word -> Double in
                let token = word.trimmingCharacters(in: .whitespaces)
                let vowels = token.lowercased().filter { "aeiouy".contains($0) }.count
                let ending = index == words.count - 1 || token.last.map { ",.!?…".contains($0) } == true
                return (1 + sqrt(Double(token.count)) + 0.25 * Double(vowels)) * (ending ? 1.45 : 1)
            }
            let total = weights.reduce(0, +)
            let interval = limit - cue.time
            // Silence and a sustained last syllable belong after the final onset.
            // Use the song's denser lines to bound estimates, never explicit cues.
            let marked = stretch.reduce(0, +)
            var span = interval
            if cues.isEmpty {
                let count = Double(words.count)
                let normal = pace.map { $0 * max(4, count) } ?? max(12, count * 2)
                let budget = marked > 0 ? max(8, normal * 1.6) : normal
                span = min(interval, budget)
            }
            let extra = marked > 0 ? max(0, span - total * 0.19) : 0
            var elapsed = 0.0
            for i in words.indices {
                result.append(Cue(time: cue.time + elapsed, text: words[i]))
                elapsed += (span - extra) * weights[i] / total
                if marked > 0 { elapsed += extra * stretch[i] / marked }
            }
        }
        if let last = result.last, !last.text.isEmpty {
            result.append(Cue(time: max(end, last.time), text: ""))
        }
        return LyricLine(time: time, text: text, cues: result)
    }

    fileprivate static func tokens(_ text: String) -> [String] {
        var words: [String] = []
        var start = text.startIndex
        // Keep spaces and punctuation attached to the preceding cue. A
        // space between two Chinese phrases mustn't turn each into one word.
        var hasWord = false
        var afterIdeograph = false
        for i in text.indices where !text[i].isWhitespace {
            let character = text[i]
            let ideograph = character.unicodeScalars.contains { $0.properties.isIdeographic }
            if hasWord && (text[text.index(before: i)].isWhitespace ||
                           (ideograph || afterIdeograph) && !character.isPunctuation) {
                words.append(String(text[start..<i]))
                start = i
            }
            if !character.isPunctuation { afterIdeograph = ideograph }
            hasWord = true
        }
        if start < text.endIndex { words.append(String(text[start...])) }
        return words
    }

    func activeCue(at position: Double) -> Int? {
        cues.lastIndex { $0.time <= position }
    }
}

// Optional corrections use real playback seconds. Store times only, tied to
// a particular recording and lyric revision so other versions stay untouched.
struct LyricTiming {
    let original: [LyricLine]
    let key: String
    private let preferences: UserDefaults
    private(set) var saved: [Int: [Double]]

    init(track: String, lines: [LyricLine], preferences: UserDefaults) {
        original = lines
        self.preferences = preferences
        let revision = lines.map { "\($0.time)|\($0.text)" }.joined(separator: "\n")
        let digest = SHA256.hash(data: Data((track + "\n" + revision).utf8))
        key = "wordTimes." + Data(digest).base64EncodedString()
        saved = preferences.data(forKey: key).flatMap {
            try? JSONDecoder().decode([Int: [Double]].self, from: $0)
        } ?? [:]
    }

    func corrected(_ index: Int, times: [Double]) -> LyricLine? {
        guard original.indices.contains(index) else { return nil }
        let line = original[index]
        let words = LyricLine.tokens(line.text)
        guard words.count > 1, times.count == words.count,
              let end = line.cues.last?.time, times.allSatisfy({ $0 >= line.time && $0 < end }),
              zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        var cues = zip(times, words).map { LyricLine.Cue(time: $0, text: $1) }
        cues.append(.init(time: end, text: ""))
        return LyricLine(time: line.time, text: line.text, cues: cues)
    }

    func restored() -> [LyricLine] {
        var lines = original
        for (index, times) in saved {
            if let line = corrected(index, times: times) { lines[index] = line }
        }
        return lines
    }

    mutating func update(_ index: Int, times: [Double]?) -> LyricLine? {
        guard original.indices.contains(index) else { return nil }
        let line: LyricLine
        if let times {
            guard let edited = corrected(index, times: times) else { return nil }
            line = edited
        } else {
            line = original[index]
        }
        saved[index] = times
        if saved.isEmpty { preferences.removeObject(forKey: key) }
        else if let data = try? JSONEncoder().encode(saved) { preferences.set(data, forKey: key) }
        return line
    }
}

enum MusicPlayer: String, CaseIterable {
    case music = "Music", spotify = "Spotify", youtube = "YouTube Music"

    var label: String { self == .music ? "Apple Music" : rawValue }
    var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .youtube: YouTubeMusicApp.running?.bundleIdentifier ?? ""
        }
    }
    var applicationURL: URL? {
        if self == .youtube { return YouTubeMusicApp.installed }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
    // The packaged executable already uses this domain as its standard defaults.
    static var preferences: UserDefaults {
        let domain = "com.local.notchisland"
        if Bundle.main.bundleIdentifier == domain { return .standard }
        return UserDefaults(suiteName: domain) ?? .standard
    }
    static var preferred: MusicPlayer {
        get { MusicPlayer(rawValue: preferences.string(forKey: "defaultPlayer") ?? "") ?? .music }
        set { preferences.set(newValue.rawValue, forKey: "defaultPlayer") }
    }

    private var checkpoint: String { "resume." + rawValue }

    func remember(_ track: Track) {
        // The web app owns its queue and resume position.
        guard self != .youtube, track.dur > 0, track.pos.isFinite, track.pos >= 0 else { return }
        // A player may report a stopped track at zero just before quitting.
        guard track.playing || track.pos > 0 else { return }
        let position = track.pos >= track.dur - 1 ? 0 : Int(track.pos)

        let entry: [String: Any] = ["id": track.resumeID, "position": position]
        if let old = Self.preferences.dictionary(forKey: checkpoint), NSDictionary(dictionary: old).isEqual(to: entry) { return }
        Self.preferences.set(entry, forKey: checkpoint)
    }

    // Prefer the player's queue. Only reopen a saved item if it has no current track.
    func resumeScript() -> String {
        guard self != .youtube else { return "" }
        let entry = Self.preferences.dictionary(forKey: checkpoint)
        let id = entry?["id"] as? String ?? ""
        let position = max(0, entry?["position"] as? Int ?? 0)
        let identifier = self == .music ? "persistent ID" : "id"
        let valid = id.range(of: self == .music ? #"^[A-Fa-f0-9]{16}$"# : #"^spotify:track:[a-zA-Z0-9]{22}$"#, options: .regularExpression) != nil
        guard valid else { return "tell application \"\(rawValue)\" to play" }
        let restore = self == .music
            ? "play (first track of library playlist 1 whose persistent ID is \"\(id)\")"
            : "play track \"\(id)\""
        return """
        tell application "\(rawValue)"
            if player state is playing then return "playing"
            set priorID to ""
            try
                set priorID to \(identifier) of current track
            end try
            if priorID is "" or priorID is missing value then
                try
                    \(restore)
                on error
                    play
                end try
            else
                play
            end if
            repeat 20 times
                delay 0.15
                if player state is playing then
                    try
                        if (\(identifier) of current track is "\(id)") and (player position < 2) and (\(position) > 2) then
                            set player position to \(position)
                        end if
                    end try
                    return "playing"
                end if
            end repeat
            error "Playback did not start"
        end tell
        """
    }
}

struct Track {
    var app: String, title: String, artist: String
    var playing: Bool
    var pos: Double, dur: Double
    var key: String
    let sampledAt = Date()
    var album = ""
    var resumeID = ""
    var musicLyrics = ""
    var artFetched = false
    var art: NSImage?
    var palette = AlbumPalette.graphite
    var youtubeCover: YouTubeCover?

    var artworkURL = ""

    static func identity(player: String, id: String, title: String, artist: String,
                         album: String, duration: Double) -> String {
        let fields = id.isEmpty ? [player, title, artist, album, String(Int(duration))] : [player, "id", id]
        return fields.map { "\($0.utf8.count):" + $0 }.joined(separator: "|")
    }

    // A playing default wins even when another app was already active. Read
    // the previous player next so a song change doesn't reshuffle fallbacks.
    static func select(preferred: MusicPlayer, current: MusicPlayer?,
                       read: (MusicPlayer) -> Track?) -> Track? {
        var order = [preferred]
        if let current, current != preferred { order.append(current) }
        order += MusicPlayer.allCases.filter { !order.contains($0) }
        var paused: Track?
        for player in order {
            guard let track = read(player) else { continue }
            if track.playing { return track }
            if paused == nil { paused = track }
        }
        return paused
    }
}

@MainActor final class Model: ObservableObject {
    @Published var defaultPlayer = MusicPlayer.preferred {
        didSet { MusicPlayer.preferred = defaultPlayer }
    }
    @Published var startingPlayer = false
    let clock = PlaybackClock()
    // Home borrows the player's existing colors without starting audio analysis.
    func glassPalette(studyOpen: Bool) -> AlbumPalette {
        let playingOnHome = page == .home && !studyOpen && playing && hasTrack
        return showsNowPlaying || playingOnHome ? palette : .graphite
    }

    // Only the expanded island player needs live audio for its background.
    fileprivate let beatMeter = BeatMeter()
    var lastAudioSignal: Date { beatMeter.lastSignal }
    let chat = IslandChat()
    func beatSource(studyOpen: Bool, reduceMotion: Bool) -> MusicPlayer? {
        guard playing, hasTrack, !reduceMotion,
              expanded && showsNowPlaying && page == .home && !studyOpen
        else { return nil }
        return MusicPlayer(rawValue: activeApp)
    }
    @Published var expanded = false
    @Published var page: IslandPage = .home
    @Published var fileDrag = false
    @Published var airDropOn = false
    var visiblePageHeight: CGFloat = 0
    var visiblePageWidth: CGFloat = 0
    var visiblePreviewSize: CGSize = .zero
    var onPageChange: ((IslandPage) -> Void)?
    @Published var clipboardPinned = UserDefaults.standard.object(forKey: "pinClipboard") as? Bool ?? true {
        didSet { UserDefaults.standard.set(clipboardPinned, forKey: "pinClipboard") }
    }
    var onClipboardCopy: (() -> Void)?
    var onScreenshot: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onShowMenu: (() -> Void)?
    var receivingFiles: Bool { dropOn || fileDrag || airDropOn }
    func endFileDrag() {
        if fileDrag { fileDrag = false }
        if dropOn { dropOn = false }
        if airDropOn { airDropOn = false }
    }
    @Published var title = ""
    @Published var artist = ""
    @Published var playing = false
    @Published var pos: Double = 0
    @Published var dur: Double = 0
    @Published private var scrub: (owner: UUID, progress: Double)?
    var scrubProgress: Double? { scrub?.progress }
    func ownsScrub(_ owner: UUID) -> Bool { scrub?.owner == owner }

    func displayedPosition(at date: Date) -> Double {
        // Round the preview to milliseconds before formatting whole seconds.
        // For example, (55 / 150) * 150 would otherwise display as 0:54.
        if let scrubProgress { return min(dur, (scrubProgress * dur * 1000).rounded() / 1000) }
        if let pendingPosition { return max(0, min(dur, pendingPosition.target)) }
        return livePos(at: date)
    }
    @Published var art: NSImage?
    @Published var palette = AlbumPalette.graphite
    @Published private(set) var power: IslandPower?
    var onShowTimer: (() -> Void)?
    // Activity deadlines need a one-second signal. The clock text only
    // changes once a minute and shouldn't invalidate the entire island.
    let tickDates = CurrentValueSubject<Date, Never>(Date())
    @Published var shelf: [URL] = []
    @Published var dropOn = false
    @Published var fullScreen = false
    @Published var otherAppFullScreen = false
    var hidesIndicators: Bool { fullScreen || otherAppFullScreen }
    var overlayHidden: Bool { hidesIndicators && !expanded }
    // Choosing Home only changes the expanded view. Keep tracking the player
    // for the compact artwork, countdown and a seamless return to Now Playing.
    @Published var musicAppOpen = musicPlayerIsOpen() {
        didSet { if oldValue && !musicAppOpen { playerSelection = nil } }
    }
    // Until a view is chosen, follow player launches. A user can also open
    // the transport when no player is running, without launching anything.
    @Published private var playerSelection: Bool?
    var showsNowPlaying: Bool { playerSelection ?? musicAppOpen }
    @Published private(set) var youtubeNeedsAccess = false
    @Published private(set) var pendingPosition: YouTubeSeek.Pending?
    @Published private(set) var confirmedYouTubeSeek = 0
    private var youtubeApp: NSRunningApplication?
    private var youtubeRefresh: DispatchWorkItem?
    private var youtubeSkip: (from: String, until: TimeInterval)?
    private var youtubeSeek: YouTubeSeek?
    private var youtubeSeekWork: DispatchWorkItem?
    private var youtubeCalibration: YouTubeSeek.Calibration?
    private var youtubeReconnectUntil: TimeInterval = 0
    private var youtubeAnchor: YouTubeSeek.Anchor?
    private var spotifyCoverTask: Task<Void, Never>?
    private var coverTask: Task<Void, Never>?
    private var coverTimeout: DispatchWorkItem?
    private var coverSource: YouTubeCover?
    private var coverRetry: TimeInterval?
    private var loadCover: @MainActor (YouTubeCover) async throws -> CoverAsset = YouTubeCoverLoader.shared.load
    private let youtubeLog = Logger(subsystem: "com.local.notchisland", category: "YouTubeMusic")
    var onFullscreen: (() -> Void)?
    @Published var lyrics: [LyricLine] = []
    @Published var plainLyrics = ""
    @Published var lyricsStatus = ""
    private(set) var lyricsKey = ""
    private var timing: LyricTiming?
    struct Take {
        let index: Int
        let words: [String]
        var times: [Double]
    }
    @Published private(set) var take: Take?

    private func setLyrics(_ lines: [LyricLine]) {
        take = nil
        timing = lines.isEmpty ? nil : LyricTiming(track: lyricsKey, lines: lines, preferences: MusicPlayer.preferences)
        lyrics = timing?.restored() ?? []
    }

    func hasCorrection(_ index: Int) -> Bool { timing?.saved[index] != nil }

    // A menu or click can outlive the recording or an import on the same track.
    func stillShowing(_ line: LyricLine, at index: Int, track: String) -> Bool {
        track == lyricsKey && lyrics.indices.contains(index) && lyrics[index] == line
    }

    func resetTiming(_ index: Int) {
        take = nil
        if let original = timing?.update(index, times: nil) { lyrics[index] = original }
    }

    func cancelTaps() { take = nil }

    func tapWord(at date: Date) {
        let index = lineIndex(at: date)
        guard playing, lyrics.indices.contains(index) else { return }
        let line = lyrics[index]
        let words = LyricLine.tokens(line.text)
        guard words.count > 1 else { return }
        let time = max(line.time, livePos(at: date))
        guard let end = line.cues.last?.time, time < end else { return }
        var times = take.flatMap { $0.index == index ? $0.times : nil } ?? []
        if let previous = times.last, time <= previous { return }
        times.append(time)
        if times.count == words.count {
            if let result = timing?.update(index, times: times) { lyrics[index] = result }
            take = nil
        } else {
            take = Take(index: index, words: words, times: times)
        }
    }

    private var posStamp = Date()
    private var pausedLyricPosition: Double?
    private var nativeGap = NativeReadGrace()
    private var artworkRetries = ArtworkRetry()
    // Keep only the fields that affect a paused view. A late cover or explicit
    // seek still gets processed, even when the previous position is unchanged.
    private struct PausedSample: Equatable {
        let player: String, key: String, title: String, artist: String, album: String, id: String
        let position: Double, duration: Double
        init(_ t: Track) {
            player = t.app; key = t.key; title = t.title; artist = t.artist
            album = t.album; id = t.resumeID; position = t.pos; duration = t.dur
        }
    }
    private var pausedSample: PausedSample?

    private var seekGeneration = 0

    var hasTrack: Bool { !title.isEmpty }
    @Published private(set) var activeApp = ""
    private var ticks = 0
    private var playerObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var ticker: Timer?
    private var powerSource: CFRunLoopSource?
    private var busy = false
    var settingUp = InstallGuide.pending()
    private let reader = PlayerReader()
    private nonisolated var queue: DispatchQueue { reader.queue }

    init() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        ticker = t
        RunLoop.main.add(t, forMode: .common)
        readBattery()
        // React to cable changes immediately. The periodic read below also
        // recovers if an event is coalesced while the Mac is asleep.
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let model = Unmanaged<Model>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { model.readBattery() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        refreshMusicAppState()
        readMusic()
        // The notification is a wake-up signal only. Always read state from
        // the player itself and keep polling for apps that don't send events.
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            let token = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.readMusic() }
            }
            playerObservers.append(token)
        }
        // The player keeps running independently while the screen is locked. Refresh
        // immediately when the session or display returns instead of showing stale art.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let id = app.bundleIdentifier,
                      id == "com.spotify.client" || id == "com.apple.Music" ||
                      id.hasPrefix("com.apple.Safari.WebApp.") else { return }
                guard let self = self else { return }
                if id.hasPrefix("com.apple.Safari.WebApp."), !YouTubeMusicApp.isMusicApp(app.bundleURL) { return }
                MainActor.assumeIsolated { self.refreshMusicAppState(); self.readMusic() }
            }
            workspaceObservers.append(token)
        }
        for name in [NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.didWakeNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.readBattery(); self?.readMusic() }
            }
            workspaceObservers.append(token)
        }
    }

    isolated deinit {
        ticker?.invalidate()
        for token in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        for token in playerObservers { DistributedNotificationCenter.default().removeObserver(token) }
        lyricsTask?.cancel()
        spotifyCoverTask?.cancel()
        coverTask?.cancel()
        coverTimeout?.cancel()
        youtubeRefresh?.cancel()
        youtubeSeekWork?.cancel()
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
    }

    func tick() {
        ticks += 1
        refreshMusicAppState()
        // IOKit notifications are primary. Tighten the fallback near either
        // warning so a coalesced event doesn't cost a full 15 seconds.
        let nearAlert = power.map {
            !$0.connected && ((1...2).contains($0.percent - PowerAlerts.lowLevel) ||
                              (1...2).contains($0.percent - PowerAlerts.criticalLevel))
        } ?? false
        if powerSource == nil || ticks % (nearAlert ? 3 : 15) == 0 { readBattery() }
        tickDates.send(Date())
        if expanded || fullScreen || musicAppOpen || (youtubeApp != nil && !youtubeNeedsAccess)
            || activeApp == MusicPlayer.youtube.rawValue || ticks % 3 == 0 { readMusic() }
    }

    func refreshMusicAppState() {
        let app = YouTubeMusicApp.running
        let appChanged = youtubeApp?.processIdentifier != app?.processIdentifier
        if appChanged {
            youtubeSeekWork?.cancel()
            youtubeSeekWork = nil
            youtubeApp = app
            pendingPosition = nil
            youtubeSkip = nil
            youtubeSeek = nil
            youtubeAnchor = nil
            youtubeCalibration = nil
            youtubeReconnectUntil = 0
        }
        let needsAccess = (app != nil || defaultPlayer == .youtube) && !AXIsProcessTrusted()
        if app != nil, !needsAccess, appChanged || youtubeNeedsAccess {
            // WebKit often publishes the player after the launch notification.
            // Reconnect on launch or a permission change without pressing Play.
            youtubeReconnectUntil = ProcessInfo.processInfo.systemUptime + 5
        }
        if youtubeNeedsAccess != needsAccess { youtubeNeedsAccess = needsAccess }
        let open = app != nil || musicPlayerIsOpen()
        if musicAppOpen != open { musicAppOpen = open }
    }

    func showNormalNotch() {
        playerSelection = musicAppOpen ? false : nil
    }

    func openNowPlaying() {
        playerSelection = true
    }

    func readBattery() {
        if let reading = IslandPower.read(), power != reading { power = reading }
    }

    // Music runs on a background queue so animations never stutter.
    private func scheduleYouTubeRefresh(after delay: TimeInterval) {
        youtubeRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.readMusic(confirmingPosition: true) }
        youtubeRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func readMusic(confirmingPosition: Bool = false) {
        if busy { return }
        youtubeRefresh?.cancel()
        youtubeRefresh = nil
        busy = true
        let generation = seekGeneration
        let webApp = youtubeApp
        let preferred = defaultPlayer
        let current = MusicPlayer(rawValue: activeApp)
        let previousKey = lyricsKey
        let retryArtwork = art == nil && spotifyCoverTask == nil && artworkRetries.due()
        let checkingJump = confirmingPosition && (youtubeSeek != nil || youtubeSeekWork != nil)
        queue.async { [weak self] in
            guard let self = self else { return }
            // Fast confirmation polls only need the player that received the click.
            // Regular polls continue to evaluate the default player first.
            let t = self.reader.fetchTrack(webApp: webApp, preferred: preferred, current: current,
                                    previousKey: previousKey, checkingJump: checkingJump, retryArtwork: retryArtwork)
            let holding = t?.app == MusicPlayer.youtube.rawValue && self.reader.youtube.holding
            DispatchQueue.main.async {
                self.busy = false
                guard generation == self.seekGeneration, preferred == self.defaultPlayer,
                      webApp?.processIdentifier == self.youtubeApp?.processIdentifier else {
                    self.readMusic()
                    return
                }
                var track = t
                if holding { self.youtubeSeek?.sawBuffering = true }
                if let request = self.youtubeSeek {
                    let now = ProcessInfo.processInfo.systemUptime
                    let expired = (self.pendingPosition?.age(at: now) ?? 0) >= YouTubeSeek.loadLimit
                    let response = request.response(to: t, holding: holding, now: now)
                    switch response {
                    case .waiting where expired, .tryTimeline where expired, .retryTimeline where expired, .correct where expired:
                        self.youtubeLog.notice("Seek: ended loading")
                    case .waiting:
                        self.scheduleYouTubeRefresh(after: request.nextPoll(at: now))
                        return
                    case .tryTimeline:
                        self.startYouTubeSeek(request.target, useTimeline: true)
                        return
                    case .retryTimeline:
                        self.youtubeLog.notice("Seek: retrying unchanged timeline")
                        self.startYouTubeSeek(request.target, useTimeline: true, retry: true)
                        return
                    case .correct(let adjustment):
                        self.youtubeLog.notice("Seek: correcting \(adjustment > request.adjustment ? "early" : "late", privacy: .public)")
                        self.startYouTubeSeek(request.target, useTimeline: true, correction: adjustment)
                        return
                    case .confirmed:
                        self.youtubeLog.notice("Seek: confirmed")
                        self.confirmedYouTubeSeek &+= 1
                        if request.corrected {
                            self.youtubeCalibration = .init(key: request.key, at: request.target,
                                                           correction: request.adjustment)
                        }
                        if let t { self.youtubeAnchor = .init(request: request, sample: t) }
                    case .moved:
                        self.youtubeLog.notice("Seek: followed player")
                        self.youtubeCalibration = nil
                        self.confirmedYouTubeSeek &+= 1
                    case .failed:
                        self.youtubeCalibration = nil
                        self.youtubeLog.notice("Seek: unchanged")
                    case .cancelled: break
                    }
                    self.endYouTubeSeek()
                }
                if let t, let anchored = self.youtubeAnchor?.position(for: t, at: t.sampledAt) {
                    track?.pos = anchored
                } else { self.youtubeAnchor = nil }
                if !holding || self.lyricsKey != track?.key { self.apply(track) }
                if let skip = self.youtubeSkip,
                   t?.key != skip.from || ProcessInfo.processInfo.systemUptime >= skip.until {
                    self.youtubeSkip = nil
                }
                if t?.app == MusicPlayer.youtube.rawValue { self.youtubeReconnectUntil = 0 }
                if holding || self.youtubeSkip != nil { self.scheduleYouTubeRefresh(after: 0.14) }
                else if !self.youtubeNeedsAccess && ProcessInfo.processInfo.systemUptime < self.youtubeReconnectUntil {
                    self.scheduleYouTubeRefresh(after: 0.25)
                }
            }
        }
    }

    #if ISLAND_CHECKS
    init(forLyricsCheck: Void, lyricSession: URLSession = LyricSearch.session) { self.lyricSession = lyricSession }
    init(coverLoader: @escaping @MainActor (YouTubeCover) async throws -> NSImage) { loadCover = { CoverAsset(try await coverLoader($0)) } }
    func applyForLyricsCheck(_ track: Track?) { apply(track) }
    #endif

    private func apply(_ t: Track?) {
        if t == nil, activeApp.isEmpty, lyricsKey.isEmpty, !hasTrack { return }
        if let t, !t.playing, !t.artFetched, let pausedSample, pausedSample == PausedSample(t) {
            nativeGap = NativeReadGrace()
            if t.app == MusicPlayer.youtube.rawValue { updateYouTubeCover(t, newTrack: false) }
            return
        }
        if let current = MusicPlayer(rawValue: activeApp), current != .youtube, t?.app != activeApp,
           t?.playing != true && (t == nil || playing), musicAppOpen {
            let now = ProcessInfo.processInfo.systemUptime
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: current.bundleID).contains { !$0.isTerminated }
            if running && nativeGap.shouldHold(key: lyricsKey, at: now) { return }
        } else { nativeGap = NativeReadGrace() }
        pausedSample = t.flatMap { $0.playing || startingPlayer ? nil : PausedSample($0) }
        if t?.app != MusicPlayer.youtube.rawValue && activeApp == MusicPlayer.youtube.rawValue { resetYouTubeCover() }
        if t?.key != lyricsKey {
            artworkRetries = ArtworkRetry()
            pausedLyricPosition = nil
            if scrub != nil { scrub = nil }
            if pendingPosition != nil { endYouTubeSeek() }
            spotifyCoverTask?.cancel()
            spotifyCoverTask = nil
        }
        guard let t = t else {
            clock.stop()
            title = ""; artist = ""; playing = false; pos = 0; dur = 0; art = nil; activeApp = ""
            if palette != .graphite { palette = .graphite }
            lyricsTask?.cancel()
            plainLyrics = ""; setLyrics([]); lyricsStatus = ""; lyricsKey = ""
            return
        }
        if !startingPlayer { MusicPlayer(rawValue: t.app)?.remember(t) }
        // Keep the display lead on pause, but follow even a short external
        // seek as soon as the paused player reports a different position.
        if t.playing || t.pos != pos { pausedLyricPosition = nil }
        if playing && !t.playing && t.key == lyricsKey && abs(t.pos - livePos(at: t.sampledAt)) <= 1.5 {
            pausedLyricPosition = min(t.dur, max(t.pos, lyricPosition(at: t.sampledAt)))
        }
        let updatedMetadata = t.artist != artist || t.title != title || (t.album != lyricAlbum && !t.album.isEmpty)
        if title != t.title { title = t.title }
        if artist != t.artist { artist = t.artist }
        if playing != t.playing { playing = t.playing }
        if pos != t.pos { pos = t.pos }
        let receivedDuration = dur <= 0 && t.dur > 0
        if dur != t.dur { dur = t.dur }
        if activeApp != t.app { activeApp = t.app }
        posStamp = t.sampledAt
        if let take, !isCurrentTake(take, at: .now) { self.take = nil }
        clock.sync(remaining: dur - livePos(at: posStamp), at: posStamp, playing: playing, force: t.key != lyricsKey)
        let newTrack = t.key != lyricsKey
        if newTrack {
            youtubeCalibration = nil
            lyricsKey = t.key
            lyricAlbum = t.album
            if t.musicLyrics.isEmpty || !useLocalLyrics(t.musicLyrics) {
                setLyrics([])
                plainLyrics = t.musicLyrics
                fetchLyrics(title: t.title, artist: t.artist, album: t.album, dur: t.dur, key: t.key)
            }
        } else if (receivedDuration || updatedMetadata) && lyrics.isEmpty {
            // Some players provide the artist, release or duration only after buffering.
            if !t.album.isEmpty { lyricAlbum = t.album }
            fetchLyrics(title: t.title, artist: t.artist, album: lyricAlbum, dur: t.dur, key: t.key)
        }
        if t.app == MusicPlayer.youtube.rawValue {
            updateYouTubeCover(t, newTrack: newTrack)
        } else if t.artFetched {
            if newTrack || t.art != nil { art = t.art; palette = t.palette }
            if t.app == MusicPlayer.spotify.rawValue { loadSpotifyCover(t.artworkURL, key: t.key) }
            else if t.art == nil { artworkRetries.failed() }
            else { artworkRetries = ArtworkRetry() }
        }
    }

    // Artwork must never block a transport command or a change of source.
    private func loadSpotifyCover(_ address: String, key: String) {
        guard let url = URL(string: address), url.scheme == "https" else { artworkRetries.failed(); return }
        spotifyCoverTask = Task { @MainActor [weak self] in
            let request = URLRequest(url: url, timeoutInterval: 8)
            var prepared: CoverAsset?
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200, !Task.isCancelled {
                prepared = await CoverAsset.prepare(data)
            }
            guard !Task.isCancelled, let self, self.lyricsKey == key else { return }
            self.spotifyCoverTask = nil
            guard let prepared else { self.artworkRetries.failed(); return }
            self.artworkRetries = ArtworkRetry()
            self.art = prepared.image
            self.palette = prepared.palette
        }
    }

    private func resetYouTubeCover() {
        coverTask?.cancel()
        coverTask = nil
        coverTimeout?.cancel()
        coverTimeout = nil
        coverSource = nil
        coverRetry = nil
    }

    private func updateYouTubeCover(_ track: Track, newTrack: Bool) {
        guard let source = track.youtubeCover else {
            if newTrack {
                resetYouTubeCover()
                art = track.art ?? youtubeApp?.icon
                palette = track.palette
                youtubeLog.notice("Artwork: no album or video link")
            }
            return
        }
        if source == coverSource {
            guard let retry = coverRetry, ProcessInfo.processInfo.systemUptime >= retry else { return }
        }
        let replacingCover = coverSource != nil
        resetYouTubeCover()
        coverSource = source
        if let cached = YouTubeCoverLoader.shared.cached(source) {
            art = cached.image
            palette = cached.palette
            return
        }
        // Use the app icon only on first load. Keep the thumbnail in place
        // across skips so the existing cover transition can crossfade once.
        let fallback = track.art ?? youtubeApp?.icon
        if art == nil || !replacingCover {
            art = fallback
            palette = track.palette
        } else {
            // Don't leave the old song's art on screen through a network stall.
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.coverSource == source else { return }
                self.art = fallback
                self.palette = track.palette
            }
            coverTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: timeout)
        }
        coverTask = Task { @MainActor [weak self, loadCover] in
            let loaded = try? await loadCover(source)
            guard !Task.isCancelled, let self, self.coverSource == source,
                  self.activeApp == MusicPlayer.youtube.rawValue else { return }
            self.coverTask = nil
            self.coverTimeout?.cancel()
            self.coverTimeout = nil
            self.art = loaded?.image ?? fallback
            self.palette = loaded?.palette ?? track.palette
            if loaded != nil {
                self.youtubeLog.notice("Artwork: loaded")
            } else {
                self.coverRetry = ProcessInfo.processInfo.systemUptime + 30
                self.youtubeLog.notice("Artwork: unavailable")
            }
        }
    }

    // Some album entries omit breaks. Insert a silent marker only when multiple
    // same-length versions agree on the surrounding lines and the break.
    nonisolated static func includeBreaks(_ lines: [LyricLine], alternatives: [[String: Any]], duration: Double) -> [LyricLine] {
        let gaps = lines.indices.dropLast().filter { i in
            !lines[i].text.isEmpty && !lines[i+1].text.isEmpty && lines[i+1].time - lines[i].time > 15
        }
        guard !gaps.isEmpty else { return lines }
        var votes: [Int: [Double]] = [:]
        var seen = Set<String>()
        for row in alternatives {
            guard let length = row["duration"] as? Double, abs(length - duration) <= 2,
                  let raw = row["syncedLyrics"] as? String, seen.insert(raw).inserted else { continue }
            let other = parseLRC(raw, duration: duration)
            for i in gaps {
                guard let j = other.firstIndex(where: { abs($0.time - lines[i].time) < 0.7 && !$0.text.isEmpty }),
                      j + 2 < other.count, other[j+1].text.isEmpty,
                      abs(other[j+2].time - lines[i+1].time) < 0.7, !other[j+2].text.isEmpty,
                      let last = lines[i].cues.dropLast().last, other[j+1].time > last.time,
                      other[j+1].time < lines[i+1].time - 2 else { continue }
                votes[i, default: []].append(other[j+1].time)
            }
        }
        var result = lines
        for i in gaps.reversed() {
            guard let starts = votes[i]?.sorted(), starts.count >= 2 else { continue }
            let median = starts[starts.count / 2]
            guard starts.filter({ abs($0 - median) < 0.6 }).count > starts.count / 2 else { continue }
            let line = lines[i]
            let cues = Array(line.cues.dropLast()) + [LyricLine.Cue(time: median, text: "")]
            result[i] = LyricLine(time: line.time, text: line.text, cues: cues)
            result.insert(LyricLine(time: median, text: "", cues: []), at: i + 1)
        }
        return result
    }

    private var lyricAlbum = ""
    private var lyricSession = LyricSearch.session
    private var lyricsTask: Task<Void, Never>?

    nonisolated static func lyricQueries(title: String, artist: String) -> [[URLQueryItem]] {
        let rawTitle = LyricMatch.tidy(title), rawArtist = LyricMatch.tidy(artist)
        guard !rawTitle.isEmpty, !rawArtist.isEmpty else { return [] }
        let original = "\(rawArtist) \(rawTitle)"
        let lead = LyricMatch.artists(rawArtist).first ?? rawArtist
        let alternate = "\(lead) \(LyricMatch.titleBase(rawTitle))"
        var queries = [[URLQueryItem(name: "track_name", value: rawTitle),
                        URLQueryItem(name: "artist_name", value: rawArtist)],
                       [URLQueryItem(name: "q", value: original)]]
        if alternate != original { queries.append([URLQueryItem(name: "q", value: alternate)]) }
        return queries
    }

    nonisolated static func broadLyricQuery(title: String, artist: String) -> [URLQueryItem]? {
        let lone = LyricMatch.titleBase(title)
        guard !lone.isEmpty, !LyricMatch.tidy(artist).isEmpty else { return nil }
        return [URLQueryItem(name: "track_name", value: lone)]
    }

    nonisolated static func confidentLyricsMatch(_ row: [String: Any], title: String, artist: String, duration: Double) -> Bool {
        LyricMatch.matches(row, title: title, artist: artist, duration: duration)
    }

    nonisolated static func confidentPlainLyrics(_ row: [String: Any], title: String, artist: String, duration: Double) -> String? {
        guard confidentLyricsMatch(row, title: title, artist: artist, duration: duration),
              let plain = row["plainLyrics"] as? String, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return plain
    }

    nonisolated static func rankedLyrics(_ rows: [[String: Any]], title: String, artist: String,
                             album: String, duration: Double) -> [[String: Any]] {
        func matches(_ field: Any?, _ expected: String) -> Bool {
            guard !expected.isEmpty, let value = field as? String else { return false }
            return value.localizedCaseInsensitiveCompare(expected) == .orderedSame
        }
        func rank(_ row: [String: Any]) -> (Int, Int, Int, Int, Double) {
            let gap = abs((row["duration"] as? Double ?? 0) - duration)
            let exact = matches(row["trackName"], title) && matches(row["artistName"], artist)
            let sameAlbum = matches(row["albumName"], album)
            let words = (row["syncedLyrics"] as? String)?.range(
                of: #"<\d+:\d+(?:\.\d+)?>[^<>\n]+<\d+:\d+(?:\.\d+)?>[^<>\s]"#,
                options: .regularExpression) != nil
            // A near duration alone cannot distinguish an album from a compilation.
            return (gap <= 2 ? 0 : 1, gap <= 2 && exact ? 0 : 1,
                    gap <= 2 && words ? 0 : 1, gap <= 2 && sameAlbum ? 0 : 1, gap)
        }
        return rows.filter { confidentLyricsMatch($0, title: title, artist: artist, duration: duration) }
            .map { (rank($0), $0) }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    private func fetchLyrics(title: String, artist: String, album: String, dur: Double, key: String) {
        lyricsTask?.cancel()
        lyricsStatus = "Searching lyrics…"
        let search = LyricSearch(title: title, artist: artist, album: album, duration: dur)
        let hasLocalText = !plainLyrics.isEmpty
        lyricsTask = Task { @MainActor [weak self, lyricSession] in
            let result = await search.lookup(using: lyricSession, hasLocalText: hasLocalText)
            guard !Task.isCancelled, let self, self.lyricsKey == key, self.lyrics.isEmpty else { return }
            self.lyricsStatus = ""
            switch result {
            case .timed(let lines):
                self.plainLyrics = ""
                self.setLyrics(lines)
            case .plain(let text):
                if !hasLocalText { self.plainLyrics = text }
            case .missing:
                if !hasLocalText { self.lyricsStatus = "No lyrics found" }
            case .unavailable:
                if !hasLocalText { self.lyricsStatus = "Lyrics unavailable right now" }
            }
        }
    }

    nonisolated static func parseLRC(_ s: String, duration: Double) -> [LyricLine] {
        let tag = try! NSRegularExpression(pattern: #"<(\d+):(\d+(?:\.\d+)?)>"#)
        var out: [LyricLine] = []
        var offset = 0.0
        let source = s.hasPrefix("\u{feff}") ? String(s.dropFirst()) : s
        for raw in source.components(separatedBy: .newlines) {
            if raw.lowercased().hasPrefix("[offset:"), let end = raw.firstIndex(of: "]") {
                if let value = Double(raw[raw.index(raw.startIndex, offsetBy: 8)..<end]), value.isFinite, abs(value) <= 86_400_000 {
                    offset = value / 1000
                }
                continue
            }
            var rest = raw[...]
            var positions: [Double] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]"), positions.count < 128 {
                let ts = rest[rest.index(after: rest.startIndex)..<close].split(separator: ":", omittingEmptySubsequences: false)
                guard ts.count == 2, let mm = Int(ts[0]), (0...14400).contains(mm),
                      let ss = Double(ts[1]), ss.isFinite, ss >= 0, ss < 60 else { break }
                positions.append(Double(mm * 60) + ss)
                rest = rest[rest.index(after: close)...]
            }
            guard let start = positions.first else { continue }
            let body = rest.trimmingCharacters(in: .whitespaces) as NSString
            let matches = tag.matches(in: body as String, range: NSRange(location: 0, length: body.length))
            var cues: [LyricLine.Cue] = []
            var cursor = 0
            var time = start
            for match in matches {
                if match.range.location > cursor {
                    cues.append(.init(time: time, text: body.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
                }
                time = (Double(body.substring(with: match.range(at: 1))) ?? 0) * 60
                    + (Double(body.substring(with: match.range(at: 2))) ?? 0)
                cursor = NSMaxRange(match.range)
            }
            if !matches.isEmpty { cues.append(.init(time: time, text: body.substring(from: cursor))) }
            let text = cues.isEmpty ? body as String : cues.map(\.text).joined()
            for position in positions {
                let shifted = cues.compactMap { cue -> LyricLine.Cue? in
                    let value = cue.time + (position - start)
                    guard value.isFinite && value < 864_060 else { return nil }
                    return .init(time: value, text: cue.text)
                }
                out.append(.init(time: position, text: text, cues: shifted.count == cues.count ? shifted : []))
            }
        }
        var lines: [LyricLine] = []
        for line in out.sorted(by: { $0.time < $1.time }) {
            let time = line.time - offset
            if let previous = lines.last, previous.time == time {
                guard !line.text.isEmpty, line.text != previous.text else { continue }
                if !previous.text.isEmpty {
                    // Simultaneous lines share the same active position.
                    lines[lines.count - 1] = LyricLine(time: time, text: previous.text + " / " + line.text, cues: [])
                    continue
                }
                lines.removeLast()
            }
            lines.append(LyricLine(time: time, text: line.text,
                            cues: line.cues.map { .init(time: $0.time - offset, text: $0.text) }))
        }
        func interval(_ i: Int) -> Double {
            let end = i + 1 < lines.count ? lines[i + 1].time : duration
            return end > lines[i].time ? end - lines[i].time : 4
        }
        // A lower quartile resists pauses, intros, long notes and instrumental breaks.
        let rates = lines.indices.compactMap { i -> Double? in
            let count = LyricLine.tokens(lines[i].text).count
            guard count >= 4, interval(i) > 0.5 else { return nil }
            return interval(i) / Double(count)
        }.sorted()
        let pace = rates.count >= 4 ? min(0.95, max(0.22, rates[(rates.count - 1) / 4] * 0.9)) : nil
        // Only use unmodified source cues as examples. Never copy estimates.
        let examples = Dictionary(grouping: lines.indices.filter { i in
            let line = lines[i]
            let onsets = line.cues.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            return onsets.count >= 2 && onsets.first!.time >= line.time
                && onsets.last!.time < line.time + interval(i)
                && zip(onsets, onsets.dropFirst()).allSatisfy { $0.time < $1.time }
        }, by: { lines[$0].text })
        return lines.indices.map { i in
            let line = lines[i]
            let span = interval(i)
            let end = line.time + span
            if line.cues.isEmpty, let matches = examples[line.text],
               let j = matches.min(by: { abs(interval($0) - span) < abs(interval($1) - span) }),
               abs(interval(j) - span) <= span * 0.08 {
                let source = lines[j]
                let scale = span / interval(j)
                let cues = source.cues.map {
                    LyricLine.Cue(time: line.time + ($0.time - source.time) * scale, text: $0.text)
                }
                return LyricLine(time: line.time, text: line.text, cues: cues).timed(until: end)
            }
            return line.timed(until: end, pace: pace)
        }
    }

    func useLocalLyrics(_ source: String) -> Bool {
        let lines = Self.parseLRC(source, duration: dur)
        guard lines.contains(where: { !$0.text.isEmpty }) else { return false }
        lyricsTask?.cancel()
        lyricsTask = nil
        plainLyrics = ""
        lyricsStatus = ""
        setLyrics(lines)
        return true
    }

    func importLyrics() {
        let key = lyricsKey
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText]
        picker.begin { [weak self] result in
            guard let self, result == .OK, key == self.lyricsKey, let url = picker.url,
                  let source = try? String(contentsOf: url, encoding: .utf8) else { return }
            if !self.useLocalLyrics(source) { NSSound.beep() }
        }
    }

    func livePos(at date: Date) -> Double {
        let elapsed = playing ? max(0, date.timeIntervalSince(posStamp)) : 0
        return max(0, min(dur, pos + elapsed))
    }

    private func isCurrentTake(_ take: Take, at date: Date) -> Bool {
        // An external seek can move to another line, or back before a tap.
        // Allow small player sampling differences at a word boundary.
        lineIndex(at: date) == take.index && (take.times.last ?? 0) <= livePos(at: date) + 1.5
    }

    // The full player and island can both have a seek bar on screen.
    // Canceling one gesture must not clear the other bar's preview.
    func previewScrub(_ progress: Double?, owner: UUID, track: String) {
        guard let progress else {
            if scrub?.owner == owner { scrub = nil }
            return
        }
        guard track == lyricsKey, dur > 0, progress.isFinite else { return }
        scrub = (owner, max(0, min(1, progress)))
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, dur > 0, !activeApp.isEmpty else { return }
        let target = max(0, min(seconds, dur))
        pausedSample = nil
        pausedLyricPosition = nil
        let app = activeApp
        take = nil
        // Repeated taps on the same line shouldn't restart the timeout or
        // keep moving playback back while the web player is catching up.
        if app == MusicPlayer.youtube.rawValue, let pending = pendingPosition,
           pending.key == lyricsKey, pending.target == target,
           pending.age(at: ProcessInfo.processInfo.systemUptime) < YouTubeSeek.loadLimit { return }
        seekGeneration += 1
        if app == MusicPlayer.youtube.rawValue {
            youtubeSkip = nil
            youtubeAnchor = nil
            pendingPosition = .init(key: lyricsKey, target: target, startedAt: ProcessInfo.processInfo.systemUptime)
            startYouTubeSeek(target, useTimeline: false)
            return
        }
        pos = target
        posStamp = Date()
        clock.sync(remaining: dur - target, at: posStamp, playing: playing, force: true)

        queue.async {
            var err: NSDictionary?
            let position = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), target)
            NSAppleScript(source: "tell application \"\(app)\" to set player position to \(position)")?
                .executeAndReturnError(&err)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.readMusic() }
    }

    // A constant display lead keeps words and scrolling together without drift.
    nonisolated static func lyricTime(_ elapsed: Double, playing: Bool) -> Double {
        elapsed + (playing ? 0.25 : 0)
    }

    func lyricPosition(at date: Date) -> Double {
        min(dur, pausedLyricPosition ?? Self.lyricTime(livePos(at: date), playing: playing))
    }

    func lineIndex(at date: Date) -> Int {
        let position = lyricPosition(at: date)
        var low = 0, high = lyrics.count
        while low < high {
            let mid = (low + high) / 2
            if lyrics[mid].time <= position { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }

    private func resumeDefault() {
        guard !startingPlayer else { return }
        let player = defaultPlayer
        guard let url = player.applicationURL else {
            NSSound.beep()
            return
        }
        if player == .youtube {
            if let app = YouTubeMusicApp.running {
                youtubeApp = app
                sendYouTubeCommand("play")
                return
            }
            startingPlayer = true
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] app, error in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.startingPlayer = false
                    self.refreshMusicAppState()
                    guard error == nil, app != nil else { return }
                    // Let the web app restore its own player. Never queue a
                    // delayed Play that could fire after a user pauses it.
                    if !self.youtubeNeedsAccess { self.sendYouTubeCommand("play") }
                }
            }
            return
        }
        startingPlayer = true
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
            guard let self else { return }
            self.queue.async {
                var failure: NSDictionary?
                if error == nil {
                    let script = NSAppleScript(source: player.resumeScript())
                    script?.executeAndReturnError(&failure)
                }
                let failed = error != nil || failure != nil
                DispatchQueue.main.async {
                    self.startingPlayer = false
                    self.refreshMusicAppState()
                    self.readMusic()
                    if failed {
                        // An empty library or expired sign-in needs the player's own UI.
                        NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first?.activate()
                    }
                }
            }
        }
    }

    private func endYouTubeSeek() {
        youtubeSeekWork?.cancel()
        youtubeSeekWork = nil
        youtubeSeek = nil
        if pendingPosition != nil { pendingPosition = nil }
    }

    private func startYouTubeSeek(_ seconds: Double, useTimeline: Bool, correction: Double? = nil,
                                  retry: Bool = false, waitingForBar: Bool = false) {
        // Drop superseded clicks still queued behind a slow player read.
        youtubeSeekWork?.cancel()
        youtubeSeekWork = nil
        youtubeSeek = nil
        guard let pending = pendingPosition, pending.key == lyricsKey,
              pending.age(at: ProcessInfo.processInfo.systemUptime) < YouTubeSeek.loadLimit,
              AXIsProcessTrusted() else {
            endYouTubeSeek()
            return
        }
        let app = youtubeApp
        let key = lyricsKey
        let lineEnd = lyrics.firstIndex(where: { $0.time == seconds }).map { index in
            index + 1 < lyrics.count ? lyrics[index + 1].time : dur
        }
        let estimate = correction ?? youtubeCalibration?.adjustment(for: seconds, key: key) ?? 0
        let adjustment = seconds + estimate < dur && seconds + estimate > 0 ? estimate : 0
        let ticket = seekGeneration
        let sliderOrigin = pos
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let delivery = self.reader.youtube.seek(to: seconds + adjustment, key: key, in: app,
                                             useTimeline: useTimeline || adjustment != 0,
                                             alternate: retry || correction != nil)
            DispatchQueue.main.async {
                guard ticket == self.seekGeneration, key == self.lyricsKey,
                      self.pendingPosition?.startedAt == pending.startedAt,
                      app?.processIdentifier == self.youtubeApp?.processIdentifier else { return }
                self.youtubeSeekWork = nil
                switch delivery {
                case .timeline, .slider:
                    self.youtubeLog.notice("Seek: \(delivery.status, privacy: .public)")
                    self.youtubeSeek = YouTubeSeek(key: key, target: seconds, delivery: delivery,
                                                  sentAt: ProcessInfo.processInfo.systemUptime,
                                                  adjustment: adjustment, corrected: correction != nil,
                                                  lineEnd: lineEnd, retried: retry, sliderOrigin: sliderOrigin)
                case .loading where correction == nil:
                    // A web app can briefly lose the entire toolbar. Every attempt
                    // revalidates the player, song, window and hit before clicking.
                    self.startYouTubeSeek(seconds, useTimeline: true, retry: true, waitingForBar: true)
                    return
                case .blocked, .noTimeline, .noBounds, .loading:
                    if correction != nil {
                        self.youtubeCalibration = nil
                        self.youtubeLog.notice("Seek: kept first jump")
                        self.confirmedYouTubeSeek &+= 1
                    } else if !retry {
                        self.youtubeLog.notice("Seek: rechecking timeline")
                        self.startYouTubeSeek(seconds, useTimeline: true, retry: true)
                        return
                    } else { self.youtubeLog.notice("Seek: \(delivery.status, privacy: .public)") }
                    self.endYouTubeSeek()
                default:
                    self.youtubeLog.notice("Seek: \(delivery.status, privacy: .public)")
                    self.endYouTubeSeek()
                }
                self.scheduleYouTubeRefresh(after: 0.025)
            }
        }
        youtubeSeekWork = work
        if retry { queue.asyncAfter(deadline: .now() + (waitingForBar ? 0.25 : 0.095), execute: work) }
        else { queue.async(execute: work) }
    }

    private func sendYouTubeCommand(_ command: String) {
        let app = youtubeApp
        let from = lyricsKey
        seekGeneration += 1
        endYouTubeSeek()
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.async { YouTubeMusicApp.requestAccess() }
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            let sent = self.reader.youtube.send(command, in: app)
            DispatchQueue.main.async {
                guard app?.processIdentifier == self.youtubeApp?.processIdentifier else { return }
                if sent, command == "next track" || command == "previous track" {
                    self.youtubeSkip = (from, ProcessInfo.processInfo.systemUptime + 3.5)
                }
                self.scheduleYouTubeRefresh(after: 0.08)
            }
        }
    }

    func control(_ cmd: String) {
        if activeApp == MusicPlayer.youtube.rawValue, musicAppOpen {
            sendYouTubeCommand(cmd)
            return
        }
        if cmd == "playpause" {
            guard !startingPlayer else { return }
            if activeApp.isEmpty || !musicAppOpen || (!playing && pos == 0 && activeApp == defaultPlayer.rawValue) {
                resumeDefault()
                return
            }
        }
        guard !activeApp.isEmpty, activeApp != MusicPlayer.youtube.rawValue else { return }
        let app = activeApp
        queue.async {
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"\(app)\" to \(cmd)")?.executeAndReturnError(&err)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.readMusic() }
    }


}

// MARK: - Small views
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Feedback(label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Feedback: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var enabled
        @LyricState private var hovered = false

        var body: some View {
            let lit = enabled && hovered && !pressed
            label
                .opacity(!enabled ? 0.40 : pressed ? 0.78 : 1)
                .shadow(color: lit ? .white.opacity(0.30) : .black.opacity(pressed ? 0 : 0.30),
                        radius: lit ? 4 : 1, y: lit ? 0 : 0.75)
                .scaleEffect(reduceMotion ? 1 : pressed ? 0.92 : lit ? 1.055 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: lit)
                .animation(reduceMotion ? nil : pressed ? .easeOut(duration: 0.065)
                           : .spring(response: 0.26, dampingFraction: 0.78), value: pressed)
                .onHover { hovered = $0 }
        }
    }
}

struct SeekBar: View {
    @ObservedObject var model: Model
    var height: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LyricState private var hovered = false
    @LyricState private var owner = UUID()
    @GestureState private var dragFraction: Double?

    var body: some View {
        let track = model.lyricsKey
        rail(track: track)
            .onChange(of: dragFraction) { _, value in
                model.previewScrub(value, owner: owner, track: track)
            }
            .onDisappear { model.previewScrub(nil, owner: owner, track: track) }
            .frame(height: max(20, height + 8))
            .background { PlaybackRegion().allowsHitTesting(false).accessibilityHidden(true) }
            .accessibilityHint("Swipe left or right with two fingers, click, or drag to seek")
            .accessibilityLabel("Song position")
            .accessibilityValue(fmt(Int(model.displayedPosition(at: .now))) + " of " + fmt(Int(model.dur)))
            .accessibilityAdjustableAction { direction in
                adjustPosition(direction)
            }
    }

    private func adjustPosition(_ direction: AccessibilityAdjustmentDirection) {
        let position = model.displayedPosition(at: Date.now)
        let offset: Double = direction == .increment ? 5 : -5
        model.seek(to: position + offset)
    }

    private func rail(track: String) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: !model.playing && model.scrubProgress == nil && model.pendingPosition == nil)) { timeline in
            GeometryReader { geo in
                let progress = model.dur > 0 ? model.displayedPosition(at: timeline.date) / model.dur : 0
                let fraction = CGFloat(max(0, min(1, progress)))
                let engaged = hovered || model.scrubProgress != nil
                let pending = model.pendingPosition != nil && model.scrubProgress == nil
                let accent = model.palette.accent

                // Clip the whole rail once. A square leading edge at the
                // playhead stays precise even in the first second of a song.
                ZStack(alignment: .leading) {
                    Color.white.opacity(engaged ? 0.26 : 0.18)
                    LinearGradient(colors: [accent.opacity(engaged ? 1 : 0.86), .white.opacity(engaged ? 1 : 0.91)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * fraction)
                        .opacity(pending ? 0.64 : 1)
                }
                .frame(width: geo.size.width, height: height + (engaged ? 2 : 0))
                .clipShape(Capsule())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: engaged)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: accent)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovered = $0 && model.dur > 0 }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($dragFraction) { value, fraction, _ in
                            guard model.dur > 0, geo.size.width > 0 else { return }
                            fraction = Double(value.location.x / geo.size.width)
                        }
                        .onEnded { value in
                            guard model.lyricsKey == track, model.dur > 0, geo.size.width > 0 else { return }
                            let fraction = Double(max(0, min(1, value.location.x / geo.size.width)))
                            model.seek(to: fraction * model.dur)
                        }
                )
                .id(track)
            }
        }
    }
}

struct EQ: View {
    let tint: Color
    var compact = false
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        MeterBars(tint: tint, compact: compact, contrast: contrast == .increased,
                  animating: active && !reduceMotion)
            .frame(width: 12.5, height: 16)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

// Four independent height animations run in the compositor. No 30 Hz
// SwiftUI clock, layout or drawing callback while the notch is closed.
struct MeterBars: NSViewRepresentable {
    let tint: Color
    let compact: Bool
    let contrast: Bool
    let animating: Bool

    final class Meter: NSView {
        let bars = (0..<4).map { _ in CAGradientLayer() }
        private var lastTint: Color?
        private var wasCompact = false
        private var highContrast = false
        private var moving = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for (index, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: 2, height: [7, 14, 10, 6][index])
                bar.position = CGPoint(x: 1 + 3.5 * Double(index), y: 8)
                bar.cornerRadius = 1
                bar.startPoint = CGPoint(x: 0.5, y: 1)
                bar.endPoint = CGPoint(x: 0.5, y: 0)
                layer?.addSublayer(bar)
            }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(_ style: MeterBars) {
            if lastTint != style.tint || wasCompact != style.compact || highContrast != style.contrast {
                let color = NSColor(style.tint).usingColorSpace(.sRGB) ?? .lightGray
                let amount = style.contrast ? 0.44 : 0.14
                let highlight = style.compact ? (color.blended(withFraction: amount, of: .white) ?? color) : .white
                let base = style.compact ? (color.blended(withFraction: 0.10, of: .black) ?? color) : color
                CATransaction.begin()
                CATransaction.setDisableActions(lastTint == nil || !style.animating)
                CATransaction.setAnimationDuration(0.28)
                for bar in bars { bar.colors = [highlight.cgColor, base.cgColor] }
                CATransaction.commit()
                lastTint = style.tint
                wasCompact = style.compact
                highContrast = style.contrast
            }
            guard moving != style.animating else { return }
            moving = style.animating
            for (index, bar) in bars.enumerated() {
                guard moving else { bar.removeAnimation(forKey: "meter"); continue }
                let cycle = CAKeyframeAnimation(keyPath: "bounds.size.height")
                let levels = [[7, 12, 5, 9, 4, 13, 7], [14, 6, 11, 5, 15, 9, 14],
                              [10, 4, 13, 8, 11, 6, 10], [6, 10, 4, 12, 5, 8, 6]]
                cycle.values = levels[index]
                cycle.duration = [1.54, 1.39, 1.68, 1.46][index]
                cycle.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 6)
                cycle.repeatCount = .infinity
                bar.add(cycle, forKey: "meter")
            }
        }
    }

    func makeNSView(context: Context) -> Meter { Meter(frame: NSRect(x: 0, y: 0, width: 12.5, height: 16)) }
    func updateNSView(_ view: Meter, context: Context) { view.update(self) }
}

struct KaraokeText: View, Equatable {
    let line: LyricLine
    let active: Int?
    var unsungOpacity = 0.46
    var sungOpacity = 1.0
    var reduceMotion = false

    // The sung prefix stays bright until the scroller switches lines.
    var highlighted: AttributedString {
        var result = AttributedString()
        for (index, cue) in line.cues.enumerated() where !cue.text.isEmpty {
            var part = AttributedString(cue.text)
            let current = active ?? -1
            let opacity = index == current ? 1 : index < current ? sungOpacity : unsungOpacity
            part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.white.opacity(opacity)
            result.append(part)
        }
        return result
    }

    var body: some View {
        Group {
            if line.cues.isEmpty {
                Text(line.text.isEmpty ? "♪" : line.text).foregroundColor(.white)
            } else {
                Text(highlighted)
            }
        }
        .contentTransition(reduceMotion ? .identity : .interpolate)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.085), value: active)
        .shadow(color: .white.opacity(0.12), radius: 2)
    }
}

typealias LyricState<Value> = SwiftUI.State<Value>

struct LyricsView: View {
    // Part of the full-screen top margin is reserved for the return button.
    static let header: CGFloat = 42
    @ObservedObject var m: Model
    var full = false

    var body: some View {
        Group {
            if m.lyrics.isEmpty && !m.plainLyrics.isEmpty {
                ScrollView(.vertical) {
                    Text(verbatim: m.plainLyrics)
                        .font(.system(size: full ? 30 : 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.91))
                        .lineSpacing(full ? 10 : 3)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: full ? .leading : .center)
                }
                .id(m.lyricsKey)
            } else if m.lyrics.isEmpty {
                if full {
                    VStack(spacing: 16) {
                        Image(systemName: "quote.bubble")
                            .font(.system(size: 38, weight: .medium))
                        Text(m.hasTrack ? m.lyricsStatus : "Ready to listen")
                            .font(.system(size: 23, weight: .semibold, design: .rounded))
                            .multilineTextAlignment(.center)
                        if !m.hasTrack {
                            Button { m.control("playpause") } label: {
                                Label("Resume in " + m.defaultPlayer.label, systemImage: "play.fill")
                                    .padding(.horizontal, 18).padding(.vertical, 10)
                                    .modifier(LyricGlass(palette: m.palette))
                            }
                            .buttonStyle(PressStyle())
                            .keyboardShortcut(.space, modifiers: [])
                            .disabled(m.startingPlayer)
                        }
                    }
                    .foregroundStyle(.white.opacity(0.74))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text(m.hasTrack ? m.lyricsStatus : "")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                LyricScroller(m: m, full: full)
                    .id(m.lyricsKey)
            }
        }
        .padding(.top, full && m.lyrics.isEmpty ? Self.header : 0)
        .frame(height: full ? nil : 42)
    }
}

// A focused row never changes the layout of adjacent text. In reading
// mode every row stays sharp, including during inertial scrolling.
struct LyricFocus: Equatable {
    let blur: CGFloat
    let opacity: Double

    init(distance: Int, following: Bool, full: Bool, size: CGFloat, clear: Bool) {
        if distance == 0 {
            blur = 0
            opacity = 1
        } else if !following || clear {
            blur = 0
            opacity = clear ? 0.92 : 0.85
        } else if full {
            let depth = CGFloat(min(distance - 1, 3))
            blur = min(4.6, size * (0.042 + depth * 0.026))
            opacity = 0.68 - Double(depth) * 0.085
        } else {
            blur = 0.55
            opacity = 0.58
        }
    }
}

private struct LyricScroller: View {
    @ObservedObject var m: Model
    let full: Bool
    enum Mode { case following, scrolling, reading }
    @LyricState private var mode = Mode.following
    @LyricState private var active = -1
    @LyricState private var hovered: Int?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var clearText: Bool { contrast == .increased || opaque }
    private var anchor: UnitPoint { full ? .center : .top }
    private var following: Bool { mode == .following && active >= 0 }
    private var focusAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: following ? (full ? 0.27 : 0.17) : 0.09)
    }

    var body: some View {
        GeometryReader { bounds in
            let header = full ? LyricsView.header : 0
            let height = max(0, bounds.size.height - header)
            let fontSize = full ? min(54, max(21, min(bounds.size.width / 15.8, height / 15))) : 17
            let padding = full ? height / 2 : 0
            let lines = m.lyrics
            let track = m.lyricsKey
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(lines.indices, id: \.self) { i in
                            line(lines[i], index: i, size: fontSize, track: track).id(i)
                        }
                    }
                    .padding(.top, padding)
                    .padding(.bottom, full ? padding : 21)
                }
                .mask {
                    if full {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .white, location: 0.20),
                                               .init(color: .white, location: 0.80),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .background(Color.white.opacity(following && !clearText ? 0 : 1))
                            .animation(focusAnimation, value: following)
                    } else { Color.white }
                }
                .overlay(alignment: .bottom) {
                    if full, let take = m.take, take.index == active {
                        Text("Tap T on “\(take.words[take.times.count].trimmingCharacters(in: .whitespaces))”  ·  \(take.times.count)/\(take.words.count)  ·  Esc to cancel")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .modifier(LyricGlass(palette: m.palette))
                            .allowsHitTesting(false)
                    }
                }
                // Keep the return control in the header, outside the rows.
                // Reserve the same hit area in both modes so nothing shifts.
                .padding(.top, header)
                .overlay(alignment: .topLeading) {
                    if full && mode != .following && m.take == nil {
                        Button { mode = .following } label: {
                            Label("Follow lyrics", systemImage: "waveform")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 15).frame(height: 32)
                                .modifier(LyricGlass(palette: m.palette))
                        }
                        .buttonStyle(PressStyle())
                        .padding(.leading, fontSize * 0.36)
                        .transition(.opacity)
                    }
                }
                .onScrollPhaseChange { _, phase in
                    switch phase {
                    case .interacting, .decelerating: mode = .scrolling
                    case .idle where mode == .scrolling: mode = .reading
                    default: break
                    }
                }
                .onAppear {
                    active = m.lineIndex(at: .now)
                    // Wait for the scroll view to measure the rows and their top padding.
                    DispatchQueue.main.async {
                        if mode == .following { proxy.scrollTo(max(0, active), anchor: anchor) }
                    }
                }
                .onChange(of: mode == .following ? max(0, active) : nil) { _, target in
                    guard let target else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: full ? 0.40 : 0.235, dampingFraction: 0.94)) {
                        proxy.scrollTo(target, anchor: anchor)
                    }
                }
                .onChange(of: bounds.size) { _, _ in
                    if mode == .following { proxy.scrollTo(max(0, active), anchor: anchor) }
                }
            }
        }
        // Only the current lyric needs to redraw with each playback frame.
        .background {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !m.playing)) { tl in
                Color.clear.onChange(of: m.lineIndex(at: tl.date), initial: true) { _, index in
                    active = index
                }
            }
        }
        .onChange(of: active) { _, index in
            if full, let take = m.take, take.index != index { m.cancelTaps() }
        }
        .onChange(of: m.confirmedYouTubeSeek) { _, _ in
            active = m.lineIndex(at: .now)
            mode = .following
        }
        .onChange(of: m.take?.index) { _, index in
            if full && index != nil { mode = .following }
        }
        .task(id: mode) {
            guard mode == .reading else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            mode = .following
        }
    }

    private func line(_ lyric: LyricLine, index i: Int, size: CGFloat, track: String) -> some View {
        let text = lyric.text.isEmpty ? "♪" : lyric.text
        let focus = LyricFocus(distance: abs(i - active), following: following, full: full, size: size, clear: clearText)
        let unsung = clearText || !following ? 0.78 : full ? 0.49 : 0.47
        return Button {
            guard m.stillShowing(lyric, at: i, track: track) else { return }
            m.seek(to: lyric.time)
            if m.activeApp != MusicPlayer.youtube.rawValue { mode = .following }
        } label: {
            Group {
                if let take = m.take, take.index == i {
                    let sung = Text(verbatim: take.words.prefix(take.times.count).joined()).foregroundColor(.white)
                    let remaining = Text(verbatim: take.words.dropFirst(take.times.count).joined()).foregroundColor(.white.opacity(unsung))
                    Text("\(sung)\(remaining)")
                } else if i == active {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !m.playing)) { tl in
                        KaraokeText(line: lyric, active: lyric.activeCue(at: m.lyricPosition(at: tl.date)),
                                    unsungOpacity: unsung, sungOpacity: clearText ? 1 : 0.92, reduceMotion: reduceMotion)
                            .equatable()
                    }
                } else {
                    Text(verbatim: text)
                        .foregroundColor(.white)
                }
            }
            .font(.system(size: full || i == active ? size : 13,
                          weight: full || i == active ? .bold : .medium, design: full ? .rounded : .default))
            .lineLimit(full ? nil : 1)
            .minimumScaleFactor(full ? 0.7 : 0.65)
            .multilineTextAlignment(full ? .leading : .center)
            .fixedSize(horizontal: false, vertical: full)
            .frame(maxWidth: .infinity, alignment: full ? .leading : .center)
            .frame(height: full ? nil : 21)
            .padding(.vertical, full ? size * 0.42 : 0)
            .padding(.horizontal, full ? size * 0.36 : 0)
            .opacity(hovered == i && !following ? 1 : focus.opacity)
            .blur(radius: focus.blur)
            .animation(focusAnimation, value: focus)
            .background {
                if full && !following && hovered == i {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(m.palette.accent.opacity(0.095))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered == i)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if full {
                if inside { hovered = i } else if hovered == i { hovered = nil }
            }
        }
        .contextMenu {
            if m.hasCorrection(i) {
                Button("Reset Word Timing") {
                    guard m.stillShowing(lyric, at: i, track: track) else { return }
                    m.resetTiming(i)
                }
            } else if full {
                Text("Tap T on each word as it starts to save timing.")
            }
        }
        .help(full ? "Play from " + fmt(Int(lyric.time)) + " · Tap T on each word to save timing" : "Play from this lyric")
        .accessibilityLabel("Play from lyric: " + text)
    }
}

// Each countdown has its own deadline so several timers stay accurate across sleep.
struct IslandCountdown: Identifiable, Equatable {
    let id = UUID()
    var label: String
    var remaining: Int
    var deadline: Date?
    var completed = false
    var pausedDuration: TimeInterval? = nil
    var running: Bool { deadline != nil }
    var previewTime: String { completed ? "Done" : fmt(remaining) }
    var previewLabel: String { completed ? "Done" : running ? "\(previewTime) left" : "Paused at \(previewTime)" }
}

@MainActor final class IslandTimer: ObservableObject {
    @Published private(set) var timers: [IslandCountdown] = []
    @Published private(set) var selected = 0
    @Published var hovered = false
    @Published var pinned = false
    @Published var adding = true
    @Published var customMinutes = 0
    @Published var customSeconds = 0
    private var ticker: Timer?

    // A finished timer takes priority in the collapsed island until dismissed.
    var displayTimer: IslandCountdown? { timers.first(where: { $0.completed }) ?? current }
    var current: IslandCountdown? { timers.indices.contains(selected) ? timers[selected] : nil }
    var remaining: Int { displayTimer?.remaining ?? 0 }
    var running: Bool { current?.running ?? false }
    var completed: Bool { timers.contains { $0.completed } }

    private func updateTicker() {
        guard timers.contains(where: \.running) else {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    isolated deinit { ticker?.invalidate() }

    #if ISLAND_CHECKS
    var ticking: Bool { ticker?.isValid == true }
    #endif

    func start(seconds: Int, label: String = "Timer") {
        guard seconds > 0 else { return }
        timers.append(IslandCountdown(label: label, remaining: seconds,
                                     deadline: Date().addingTimeInterval(Double(seconds))))
        selected = timers.count - 1
        adding = false
        resetDuration()
        updateTicker()
    }

    func scrollMinutes(_ change: Int, now: Date = Date()) {
        if adding {
            customMinutes = min(180, max(0, customMinutes + change))
            return
        }
        guard let item = current, !item.completed else { return }
        let old = item.deadline?.timeIntervalSince(now) ?? item.pausedDuration ?? Double(item.remaining)
        guard old > 0 else { return }
        let adjusted = min(180 * 60 + 59, max(1, old + Double(change * 60)))
        timers[selected].remaining = Int(ceil(adjusted))
        if item.running { timers[selected].deadline = now.addingTimeInterval(adjusted) }
        else { timers[selected].pausedDuration = adjusted }
    }

    func dismissEditor() {
        resetDuration()
        adding = timers.isEmpty
    }

    func resetDuration() {
        customMinutes = 0
        customSeconds = 0
    }

    func toggle(at now: Date = Date()) {
        guard let item = current, !item.completed else { return }
        if let end = item.deadline {
            let left = end.timeIntervalSince(now)
            guard left > 0 else { update(at: now); return }
            timers[selected].pausedDuration = left
            timers[selected].remaining = Int(ceil(left))
            timers[selected].deadline = nil
        } else {
            let left = item.pausedDuration ?? Double(item.remaining)
            guard left > 0 else { return }
            timers[selected].pausedDuration = nil
            timers[selected].deadline = now.addingTimeInterval(left)
        }
        updateTicker()
    }

    func removeCurrent() {
        guard timers.indices.contains(selected) else { return }
        remove(at: selected)
    }

    func dismissFinished(_ id: UUID) {
        guard let index = timers.firstIndex(where: { $0.id == id && $0.completed }) else { return }
        remove(at: index)
    }

    private func remove(at index: Int) {
        timers.remove(at: index)
        selected = max(0, min(index < selected ? selected - 1 : selected, timers.count - 1))
        if timers.isEmpty && !adding { adding = true; resetDuration() }
        updateTicker()
    }

    func select(_ delta: Int) {
        guard !timers.isEmpty else { return }
        selected = (selected + delta + timers.count) % timers.count
    }

    func focus(_ id: UUID) -> Bool {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return false }
        selected = index
        adding = false
        return true
    }

    func update(at now: Date = Date(), notify: () -> Void = { NSSound.beep() }) {
        var finished = false
        for index in timers.indices {
            guard let deadline = timers[index].deadline else { continue }
            let remaining = max(0, Int(ceil(deadline.timeIntervalSince(now))))
            if timers[index].remaining != remaining { timers[index].remaining = remaining }
            if remaining == 0 {
                timers[index].deadline = nil
                timers[index].completed = true
                finished = true
            }
        }
        if finished {
            // Don't interrupt a new duration being composed for a different timer.
            if !adding { selected = timers.firstIndex(where: \.completed) ?? selected }
            updateTicker()
            notify()
        }
    }
}

// Only handle a gesture that starts on the intended control. Never carry
// momentum or unused movement from the lyrics, timer, or an earlier gesture.
struct ControlScroll {
    private var tracking = false
    private var remainder: CGFloat = 0

    mutating func change(inside: Bool, phase: NSEvent.Phase, momentum: Bool,
                         precise: Bool, x: CGFloat, y: CGFloat) -> Int {
        guard inside, !momentum, x.isFinite, y.isFinite, phase.isDisjoint(with: [.mayBegin, .ended, .cancelled]) else {
            self = ControlScroll()
            return 0
        }
        if phase.contains(.began) {
            tracking = true
            remainder = 0
        }
        guard tracking || phase.isEmpty, abs(y) > abs(x) else { return 0 }
        guard precise else { return y > 0 ? 2 : -2 }
        if remainder * y < 0 { remainder = 0 }
        remainder += y
        let steps = Int(max(-2, min(2, remainder / 8)))
        remainder.formTruncatingRemainder(dividingBy: 8)
        return steps
    }
}

// A passive marker gives the exact button bounds without taking its clicks.
struct ControlScrollInput: NSViewRepresentable {
    var wheelStep = 2
    let onChange: (Int) -> Void

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.onChange = onChange; view.wheelStep = wheelStep }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.stop() }

    final class Marker: NSView {
        var onChange: ((Int) -> Void)?
        private var monitor: Any?
        var wheelStep = 2
        private var scroll = ControlScroll()

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func containsControl(_ locationInWindow: NSPoint) -> Bool {
            // AppKit's visibleRect can extend beyond a non-clipping view's bounds.
            bounds.intersection(visibleRect).contains(convert(locationInWindow, from: nil))
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            scroll = ControlScroll()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      !window.ignoresMouseEvents, !self.isHiddenOrHasHiddenAncestor else { return event }
                let inside = self.containsControl(event.locationInWindow)
                    && event.modifierFlags.isDisjoint(with: [.control, .command])
                // Up raises volume even when natural scrolling reverses document motion.
                let y = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
                let change = self.scroll.change(inside: inside, phase: event.phase,
                                                momentum: !event.momentumPhase.isEmpty,
                                                precise: event.hasPreciseScrollingDeltas,
                                                x: event.scrollingDeltaX, y: y)
                guard change != 0 else { return event }
                self.onChange?(event.hasPreciseScrollingDeltas ? change : change.signum() * self.wheelStep)
                return nil
            }
        }
    }
}

// Resolve the current output on each adjustment so switching headphones
// never applies a previous device's volume to the new output.
private struct SystemOutput {
    let id: AudioDeviceID

    init?() {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         &size, &device) == noErr, device != kAudioObjectUnknown else { return nil }
        id = device
    }

    func read<T: BitwiseCopyable & Numeric>(_ selector: AudioObjectPropertySelector) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        var writable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(id, &address, &writable) == noErr, writable.boolValue,
              AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    func write<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, _ value: T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var data = value
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size), &data) == noErr
    }
}

final class IslandSoundPanel: ObservableObject {
    @Published var hovered = false
    @Published var pinned = false
    @Published private(set) var percent: Int?
    @Published private(set) var muted: Bool?
    @Published private(set) var showingLevel = false
    private var hideLevel: DispatchWorkItem?

    @MainActor func scroll(by points: Int) {
        adjust(by: points)
        hideLevel?.cancel()
        showingLevel = true
        let hide = DispatchWorkItem { [weak self] in self?.showingLevel = false }
        hideLevel = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: hide)
    }
    private var pending: (device: AudioDeviceID, level: Float32, time: TimeInterval)?

    func refresh() {
        let output = SystemOutput()
        let level: Float32? = output?.read(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        let mute: UInt32? = output?.read(kAudioDevicePropertyMute)
        let newMute = mute.map { $0 != 0 }
        if muted != newMute { muted = newMute }
        if let pending, output?.id == pending.device, ProcessInfo.processInfo.systemUptime - pending.time < 0.25 { return }
        let newLevel = level.flatMap { (0...1).contains($0) ? Int(($0 * 100).rounded()) : nil }
        if percent != newLevel { percent = newLevel }
    }

    func adjust(by points: Int) {
        guard let output = SystemOutput() else { refresh(); return }
        let now = ProcessInfo.processInfo.systemUptime
        let volume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        // Some wireless outputs acknowledge changes more slowly than the trackpad.
        let base: Float32
        if let pending, pending.device == output.id, now - pending.time < 0.25 {
            base = pending.level
        } else if let current: Float32 = output.read(volume), (0...1).contains(current) {
            base = current
        } else {
            percent = nil
            return
        }
        let target = max(0, min(1, base + Float32(points) / 100))
        guard output.write(volume, target) else { pending = nil; percent = nil; return }
        pending = (output.id, target, now)
        percent = Int((target * 100).rounded())
    }

    func toggleMute() {
        guard let output = SystemOutput(), let current: UInt32 = output.read(kAudioDevicePropertyMute),
              output.write(kAudioDevicePropertyMute, UInt32(current == 0 ? 1 : 0)) else { muted = nil; return }
        muted = current == 0
    }
}

final class IslandShelfPanel: ObservableObject {
    @Published var hoverOpen = false
    @Published var iconHovered = false
    @Published var rowHovered = false
    @Published var pinned = false

    @MainActor func isVisible(in model: Model) -> Bool {
        model.receivingFiles || (!model.shelf.isEmpty && (hoverOpen || pinned))
    }
}

// MARK: - Island
// Recessed controls share the panel's material. The lower lip catches light
// without adding another blur behind each field.
struct IslandInset<S: InsettableShape>: View {
    let shape: S
    var highlighted = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        shape.fill(LinearGradient(colors: highlighted
            ? [.white.opacity(0.20), .white.opacity(0.11)]
            : [.black.opacity(0.20), .white.opacity(0.055)],
            startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.24)],
                                                  startPoint: .top, endPoint: .bottom),
                                   lineWidth: contrast == .increased ? 1.4 : 0.7)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// Inset for the timer and volume controls.
private struct ControlBezel: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var active = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        shape.fill(LinearGradient(colors: [
            .black.opacity(active ? 0.16 : 0.32), .black.opacity(0.10), .white.opacity(active ? 0.18 : 0.065)
        ], startPoint: .top, endPoint: .bottom))
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [
                .white.opacity(0.22), .white.opacity(0.065), .white.opacity(active ? 0.50 : 0.29)
            ], startPoint: .topLeading, endPoint: .bottomTrailing),
                               lineWidth: contrast == .increased ? 1.1 : 0.65)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct AlbumCover: View {
    let art: NSImage?
    let side: CGFloat
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if let art {
                Image(nsImage: art).resizable().scaledToFill()
                    .id(ObjectIdentifier(art)).transition(.opacity)
            } else {
                LinearGradient(colors: [Color(white: 0.30), Color(white: 0.095)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.39, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay {
            shape.fill(LinearGradient(colors: [.white.opacity(0.105), .clear, .clear],
                                      startPoint: .topLeading, endPoint: .bottom))
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.54), .white.opacity(0.09),
                                                        .black.opacity(0.09), .white.opacity(0.25)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing),
                               lineWidth: side > 100 ? 1.15 : 0.75)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.39), value: art.map(ObjectIdentifier.init))
        .accessibilityHidden(true)
    }
}

private struct LyricGlass: ViewModifier {
    let palette: AlbumPalette
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if !opaque, contrast != .increased, #available(macOS 26, *) {
            content.glassEffect(.regular.tint(palette.wash.opacity(0.24)), in: Capsule())
        } else {
            content.background {
                ZStack {
                    if opaque || contrast == .increased { Capsule().fill(.black) }
                    else { Capsule().fill(.regularMaterial) }
                    Capsule().fill(palette.wash.opacity(0.18))
                    IslandInset(shape: Capsule())
                }.allowsHitTesting(false)
            }
        }
    }
}

struct BeatLevels {
    var impact = 0.0
    var glow = 0.0
    var detail = 0.0

    // Use the same release between callbacks and when the player stops
    // supplying audio buffers. Each 10 ms window multiplies impact by 0.94.
    static let release = 0.94

    // Leave room between faint taps and accents while keeping the glass subtle.
    var forGlass: Self {
        Self(impact: impact * (0.31 + 0.17 * impact),
             glow: glow * 0.60, detail: detail * 0.56)
    }

    func fading(after seconds: TimeInterval) -> Self {
        let age = max(0, seconds)
        let gap = max(0, age - 0.04)
        return Self(impact: impact * pow(Self.release, age * 100),
                    glow: glow * exp(-gap / 0.29), detail: detail * exp(-gap / 0.09))
    }
}

// Analyze 10 ms windows so the response is independent of the output device's
// buffer size. Measure stereo energy before mixing to preserve wide bass hits.
struct BeatDetector {
    private var low = SIMD2<Double>.zero
    private var bass = SIMD2<Double>.zero
    private var lastSample = SIMD2<Double>.zero
    private var bassPower = 0.0
    private var previousBassPower = 0.0
    private var previousPower = 0.0
    private var detailPower = 0.0
    private var power = 0.0
    private var frames = 0
    private var baseline = 0.0
    private var recentPeak = 0.0
    private var accentPeak = 0.0
    private var attackFloor = 0.0
    private var sinceBeat = 20
    private var pending = 0
    private var levels = BeatLevels()

    mutating func consume(_ input: UnsafePointer<AudioBufferList>, rate: Double) -> BeatLevels? {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, let data = first.mData, first.mNumberChannels > 0,
              rate.isFinite, rate > 0 else { return nil }
        let stride = Int(first.mNumberChannels)
        let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size / stride
        let left = data.assumingMemoryBound(to: Float.self)
        let right: UnsafeMutablePointer<Float>
        if stride > 1 {
            right = left.advanced(by: 1)
        } else if buffers.count > 1, let second = buffers[1].mData,
                  buffers[1].mDataByteSize >= first.mDataByteSize {
            right = second.assumingMemoryBound(to: Float.self)
        } else {
            right = left
        }
        let window = max(1, Int((rate / 100).rounded()))
        let alpha = 1 - exp(-2 * Double.pi * 175 / rate)
        var send = false
        for frame in 0..<count {
            let index = frame * stride
            let l = left[index], r = right[index]
            let sample = SIMD2(Double(l.isFinite ? l : 0), Double(r.isFinite ? r : 0))
            let delta = sample - lastSample
            lastSample = sample
            low += (sample - low) * alpha
            bass += (low - bass) * alpha
            bassPower += (bass * bass).sum()
            detailPower += (delta * delta).sum()
            power += (sample * sample).sum()
            frames += 1
            if frames >= window {
                let hit = finishWindow(rate: rate)
                pending += 1
                if hit || pending >= 3 { send = true; pending = 0 }
            }
        }
        return send ? levels : nil
    }

    private mutating func finishWindow(rate: Double) -> Bool {
        // Overlap two windows to smooth the troughs of sustained sub-bass.
        let energy = sqrt((bassPower + previousBassPower) / Double(4 * frames))
        let volume = sqrt((power + previousPower) / Double(4 * frames))
        previousBassPower = bassPower
        previousPower = power
        let brightness = sqrt(detailPower / Double(2 * frames)) * (rate / 48_000)
        frames = 0
        bassPower = 0
        detailPower = 0
        power = 0

        // A fast floor follows the gaps between hits. A much slower peak
        // remembers the loud accents for the next several beats.
        sinceBeat += 1
        accentPeak *= 0.996
        let hit = sinceBeat >= 13 && energy > max(0.0009, baseline * 1.19)
            && energy > recentPeak * 1.08 && energy > volume * 0.16
        if hit {
            sinceBeat = 0
            attackFloor = baseline
        }
        levels.impact *= BeatLevels.release
        // Measure the first 50 ms against the level just before the attack.
        // The fixed knee keeps a lone quiet note from normalizing to a full
        // pulse. The rolling reference adapts to the mix without hard clipping.
        if sinceBeat < 5 {
            let attack = max(0, energy - attackFloor)
            accentPeak = max(accentPeak, attack)
            let reference = 0.065 + 0.94 * accentPeak + 0.26 * attackFloor
            let strength = pow(min(1, attack / reference), 0.70)
            levels.impact = max(levels.impact, strength)
        }
        recentPeak = max(energy, recentPeak * 0.90)
        baseline += (energy - baseline) * (energy > baseline ? 0.08 : 0.16)
        let target = volume / (volume + 0.055)
        levels.glow += (target - levels.glow) * (target > levels.glow ? 0.16 : 0.035)
        let detail = min(1, 3.2 * brightness / max(0.016, volume))
        levels.detail += (detail - levels.detail) * (detail > levels.detail ? 0.35 : 0.11)
        return hit
    }
}

// Web apps can render sound in a separate WebKit GPU process. A tap on
// com.apple.WebKit.GPU would include unrelated apps, so select only matching
// Core Audio process objects and never subscribe to that shared bundle.
struct BeatRoute: Equatable {
    let player: MusicPlayer
    let bundle: String
    let owner: pid_t
    let objects: [AudioObjectID]

    struct Process {
        let object: AudioObjectID
        let pid: pid_t
        let bundle: String
        let label: String
    }

    static func webObjects(owner: pid_t, bundle: String, name: String, unique: Bool,
                           processes: [Process]) -> [AudioObjectID] {
        guard owner > 0, bundle.hasPrefix("com.apple.Safari.WebApp.") else { return [] }
        let host = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = processes.filter { process in
            guard process.object != kAudioObjectUnknown, process.pid > 0 else { return false }
            if process.pid == owner { return true }
            if process.bundle == bundle { return true }
            guard unique, !host.isEmpty, process.bundle == "com.apple.WebKit.GPU" else { return false }
            return process.label == host + " Graphics and Media"
                || process.label == host + " Graphics & Media"
        }
        return Array(Set(selected.map(\.object))).sorted()
    }

    static func resolve(_ player: MusicPlayer) -> Self? {
        let app: NSRunningApplication?
        if player == .youtube { app = YouTubeMusicApp.running }
        else { app = NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first }
        guard let app, !app.isTerminated, let bundle = app.bundleIdentifier else { return nil }
        var pid = app.processIdentifier
        var processes: [AudioObjectID] = []
        let system = AudioObjectID(kAudioObjectSystemObject)
        if player == .youtube {
            let name = app.localizedName ?? ""
            let unique = !NSWorkspace.shared.runningApplications.contains {
                !$0.isTerminated && $0.processIdentifier != pid && $0.localizedName == name
            }
            var list = address(kAudioHardwarePropertyProcessObjectList)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr,
                  size > 0, size % 4 == 0 else { return nil }
            var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
            guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return nil }
            let candidates = ids.prefix(Int(size) / 4).compactMap { id -> Process? in
                var key = address(kAudioProcessPropertyPID)
                var count = UInt32(MemoryLayout<pid_t>.size)
                var processPID: pid_t = 0
                guard AudioObjectGetPropertyData(id, &key, 0, nil, &count, &processPID) == noErr,
                      processPID > 0 else { return nil }
                if processPID == pid { return Process(object: id, pid: pid, bundle: bundle, label: "") }
                key = address(kAudioProcessPropertyBundleID)
                var value: Unmanaged<CFString>?
                count = UInt32(MemoryLayout.size(ofValue: value))
                guard AudioObjectGetPropertyData(id, &key, 0, nil, &count, &value) == noErr,
                      let value else { return nil }
                let identifier = value.takeRetainedValue() as String
                guard identifier == bundle || identifier == "com.apple.WebKit.GPU",
                      let service = NSRunningApplication(processIdentifier: processPID),
                      service.bundleIdentifier == identifier, !service.isTerminated else { return nil }
                return Process(object: id, pid: processPID, bundle: identifier, label: service.localizedName ?? "")
            }
            processes = webObjects(owner: pid, bundle: bundle, name: name, unique: unique, processes: candidates)
            guard !processes.isEmpty else { return nil }
        } else {
            var process = AudioObjectID(kAudioObjectUnknown)
            var key = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            if AudioObjectGetPropertyData(system, &key, UInt32(MemoryLayout<pid_t>.size),
                                          &pid, &size, &process) == noErr, process != kAudioObjectUnknown {
                processes = [process]
            }
            if #unavailable(macOS 26.0) { guard !processes.isEmpty else { return nil } }
        }
        return Self(player: player, bundle: bundle, owner: pid, objects: processes)
    }

    // Check output activity before creating a tap. During setup several players
    // can be running but only one may be producing music.
    var hasOutput: Bool {
        objects.contains { object in
            var key = Self.address(kAudioProcessPropertyIsRunningOutput)
            var active: UInt32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: active))
            return AudioObjectGetPropertyData(object, &key, 0, nil, &size, &active) == noErr && active != 0
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    func tapDescription() -> CATapDescription {
        let description = CATapDescription(stereoMixdownOfProcesses: objects)
        if #available(macOS 26.0, *) {
            if player == .youtube { description.isProcessRestoreEnabled = false }
            else { description.bundleIDs = [bundle] }
        }
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        return description
    }
}

// The main thread only samples the latest levels and requests route changes.
// Core Audio allocation and teardown can stall for multiple animation frames.
@MainActor final class BeatMeter {
    private let engine = BeatEngine()
    private var player: MusicPlayer?
    private var generation = 0
    private var latest = BeatLevels()
    private var sampledAt = Date.distantPast
    private(set) var lastSignal = Date.distantPast
    func levels(at date: Date) -> BeatLevels { latest.fading(after: date.timeIntervalSince(sampledAt)) }

    func configure(_ next: MusicPlayer?) {
        guard player != next else { return }
        player = next
        generation &+= 1
        let token = generation
        latest = BeatLevels()
        engine.select(next) { [weak self] levels in
            guard let self, self.generation == token else { return }
            self.latest = levels
            self.sampledAt = Date()
            if levels.glow > 0.002 { self.lastSignal = self.sampledAt }
        }
    }
    func retryPermission() {
        guard let current = player else { return }
        engine.retryPermission(for: current)
    }
    isolated deinit { engine.select(nil, deliver: nil) }
}

struct BeatRetry {
    private var delay: TimeInterval = 2
    private var next: TimeInterval = 0
    func due(_ now: TimeInterval) -> Bool { now >= next }
    mutating func failed(_ now: TimeInterval) {
        next = now + delay
        delay = min(60, delay * 2)
    }
}

// The control queue owns the timer, route, retry policy and hardware handles.
// The audio callback owns its detector and passes value snapshots to MainActor.
private final class BeatEngine: @unchecked Sendable {
    typealias Delivery = @MainActor @Sendable (BeatLevels) -> Void
    private let control = DispatchQueue(label: "notchisland.beat-setup", qos: .userInitiated)
    private let queue = DispatchQueue(label: "notchisland.beat-audio", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var route: BeatRoute?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private let log = Logger(subsystem: "com.local.notchisland", category: "Beat")
    private var retry = BeatRetry()

    func retryPermission(for player: MusicPlayer) {
        control.async { [self] in
            if route?.player == player, ioProc == nil { retry = BeatRetry() }
        }
    }

    func select(_ player: MusicPlayer?, deliver: Delivery?) {
        control.async { [self] in
            timer?.cancel()
            timer = nil
            stop()
            route = nil
            retry = BeatRetry()
            guard let player, let deliver else { return }
            refresh(player, deliver: deliver)
            let poll = DispatchSource.makeTimerSource(queue: control)
            poll.schedule(deadline: .now() + 0.8, repeating: 2.0, leeway: .milliseconds(200))
            poll.setEventHandler { [weak self] in self?.refresh(player, deliver: deliver) }
            timer = poll
            poll.resume()
        }
    }

    private func refresh(_ player: MusicPlayer, deliver: @escaping Delivery) {
        let next = BeatRoute.resolve(player)
        if next != route {
            stop()
            retry = BeatRetry()
            route = next
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let next, ioProc == nil, retry.due(now) else { return }
        start(next, deliver: deliver)
        if ioProc == nil {
            retry.failed(ProcessInfo.processInfo.systemUptime)
            log.notice("Audio tap unavailable")
        }
        else if player == .youtube { log.notice("Web audio tap ready") }
        else { log.notice("Audio tap ready") }
    }

    private func start(_ route: BeatRoute, deliver: @escaping Delivery) {
        let description = route.tapDescription()

        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { stop(); return }
        var format = AudioStreamBasicDescription()
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mSampleRate > 0 else { stop(); return }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notcha Beat",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &device) == noErr else { stop(); return }
        let rate = format.mSampleRate
        var detector = BeatDetector()
        var reportedSignal = false
        let isWebPlayer = route.player == .youtube
        let log = self.log
        guard AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, queue, { _, input, _, _, _ in
            guard let value = detector.consume(input, rate: rate) else { return }
            let started = !reportedSignal && value.glow > 0.002
            if started { reportedSignal = true }
            DispatchQueue.main.async {
                if started {
                    if isWebPlayer { log.notice("Web audio levels active") }
                    else { log.notice("Audio levels active") }
                }
                deliver(value)
            }
        }) == noErr, let proc = ioProc, AudioDeviceStart(device, proc) == noErr else { stop(); return }
    }

    private func stop() {
        if device != kAudioObjectUnknown, let proc = ioProc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        ioProc = nil
        if #available(macOS 14.2, *) {
            if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
            if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        }
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }
}


private struct BeatAlbumGlass: View {
    @ObservedObject var m: Model
    let palette: AlbumPalette
    let shape: UnevenRoundedRectangle
    let showWave: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let allowsMotion: Bool
    private var enabled: Bool { allowsMotion && m.playing && m.showsNowPlaying && m.page == .home && !reduceMotion }
    var body: some View {
        let frameRate = ProcessInfo.processInfo.isLowPowerModeEnabled ? 30.0 : 60.0
        TimelineView(.animation(minimumInterval: 1.0 / frameRate, paused: !enabled)) { tl in
            AlbumGlass(shape: shape, palette: palette,
                       showWave: enabled && showWave,
                       motionTime: enabled ? m.livePos(at: tl.date) : 0,
                       levels: enabled ? m.beatMeter.levels(at: tl.date).forGlass : BeatLevels())
        }
        // Crossfade the displayed colors on cover changes and Home pause/resume.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.48), value: palette)
    }
}

// A soft reflection in the middle of the glass, behind the player and lyrics.
private struct AudioRibbon: View {
    let palette: AlbumPalette
    let levels: BeatLevels
    let time: Double

    var body: some View {
        Canvas { context, size in
            let impact = levels.impact
            let energy = levels.glow
            let detail = levels.detail
            let amplitude = 4 * energy + 12 * impact
            let phase = time * 2.65 + 0.38 * impact
            let center = size.height / 2
            let left = CGPoint(x: 0, y: center)
            let right = CGPoint(x: size.width, y: center)
            let color = GraphicsContext.Shading.linearGradient(Gradient(colors: [
                palette.wash.opacity(0), palette.wash, palette.accent, palette.edge, palette.edge.opacity(0)
            ]), startPoint: left, endPoint: right)
            let light = GraphicsContext.Shading.linearGradient(Gradient(colors: [
                palette.accent.opacity(0), palette.accent, palette.accent.opacity(0)
            ]), startPoint: left, endPoint: right)

            // Treble bends the smaller folds between the two contours.
            var front = [CGPoint]()
            var back = [CGPoint]()
            let steps = 96
            front.reserveCapacity(steps + 1)
            back.reserveCapacity(steps + 1)
            for index in 0...steps {
                let x = Double(index) / Double(steps)
                let u = 2 * x - 1
                let radius = amplitude * (1 - u * u)
                let wave = sin(7.5 * u - phase)
                let echo = cos(6 * u + phase * 0.71)
                let fold = sin(13 * u + phase * 1.35)
                let ripple = detail * sin(20 * u - phase * 1.6)
                let near = 0.79 * wave + 0.19 * fold + 0.10 * ripple
                let far = 0.68 * echo - 0.22 * wave - 0.08 * ripple
                front.append(CGPoint(x: x * size.width, y: center + near * radius))
                back.append(CGPoint(x: x * size.width, y: center + far * radius))
            }
            var crest = Path()
            crest.addLines(front)
            var trough = Path()
            trough.addLines(back)
            var surface = crest
            for point in back.reversed() { surface.addLine(to: point) }
            surface.closeSubpath()

            context.blendMode = .plusLighter
            context.opacity = 0.28 + 0.24 * energy + 0.36 * impact
            var bloom = context
            bloom.addFilter(.blur(radius: 4))
            bloom.drawLayer { layer in
                layer.stroke(crest, with: color, lineWidth: 3 + 4 * impact)
                layer.stroke(trough, with: color, lineWidth: 3)
            }

            context.opacity = 0.18 + 0.10 * impact
            context.fill(surface, with: color, style: FillStyle(eoFill: true))
            context.opacity = 0.25 + 0.18 * energy + 0.29 * impact
            context.stroke(trough, with: color, lineWidth: 1.15)
            context.opacity = 0.34 + 0.30 * energy + 0.27 * impact
            context.stroke(crest, with: light, lineWidth: 0.8 + 0.35 * detail)
        }
        .blur(radius: 0.85)
        .blendMode(.screen)
    }
}

struct AlbumGlass: View {
    let shape: UnevenRoundedRectangle
    let palette: AlbumPalette
    let showWave: Bool
    let motionTime: Double
    let levels: BeatLevels
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let pulse = reduceMotion ? 0 : levels.impact
        let glow = reduceMotion ? 0 : levels.glow
        let drift = sin(motionTime * .pi / 7)
        let sway = sin(motionTime * .pi / 11)
        ZStack {
            if opaque {
                shape.fill(Color(white: 0.055))
            } else if #available(macOS 26, *) {
                Color.clear.glassEffect(.regular.tint(palette.wash.opacity(0.16)), in: shape)
            } else {
                shape.fill(.regularMaterial)
            }
            shape.fill(Color(red: 0.012, green: 0.015, blue: 0.031)
                .opacity(contrast == .increased ? 0.96 : 0.80))
            // The two light sources stay near opposite edges, leaving the lyric
            // area in shadow. The broader wash follows the sustained level.
            ZStack {
                shape.fill(RadialGradient(colors: [
                    palette.wash.opacity(0.71 + 0.16 * glow + 0.13 * pulse),
                    palette.wash.opacity(0.23 + 0.16 * pulse), .clear
                ], center: UnitPoint(x: 0.10 + 0.035 * drift, y: 0.31 + 0.08 * sway),
                   startRadius: 0, endRadius: 204 + 54 * glow + 105 * pulse))
                shape.fill(RadialGradient(colors: [
                    palette.edge.opacity(0.51 + 0.22 * glow + 0.26 * pulse),
                    palette.edge.opacity(0.19 + 0.16 * pulse), .clear
                ], center: UnitPoint(x: 1.01 - 0.04 * sway, y: 0.92 - 0.10 * drift - 0.17 * pulse),
                   startRadius: 0, endRadius: 188 + 53 * glow + 92 * pulse))
                shape.fill(RadialGradient(colors: [
                    palette.accent.opacity(0.16 + 0.54 * pulse), palette.wash.opacity(0.24 + 0.48 * pulse), .clear
                ], center: UnitPoint(x: 0.4 + 0.13 * sway, y: 1.09),
                   startRadius: 0, endRadius: 94 + 46 * glow + 75 * pulse))
            }
            .opacity(contrast == .increased ? 0.50 : 1)
            if showWave {
                AudioRibbon(palette: palette, levels: levels, time: motionTime)
                    .padding(.horizontal, 56)
                    .frame(height: 64)
                    .opacity(contrast == .increased ? 0.08 : 0.19)
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
            }
            shape.fill(LinearGradient(colors: [
                .black.opacity(0.61), .black.opacity(0.31), .black.opacity(0.20),
                .black.opacity(0.23), .black.opacity(0.39), .black.opacity(0.43),
                .black.opacity(0.27), .black.opacity(0.20), .black.opacity(0.50)
            ], startPoint: .top, endPoint: .bottom))
            shape.fill(LinearGradient(colors: [.white.opacity(opaque ? 0.04 : 0.13), .clear, .clear],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            bevel(impact: pulse, glow: glow)
                .padding(.top, -5)
                .clipped()
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // A dark seam separates the glass face from the rounded lip. The outside
    // catches light at the opposite angle to the inset edge.
    private func bevel(impact: Double, glow: Double) -> some View {
        ZStack {
            shape.strokeBorder(.black.opacity(0.58), lineWidth: 3.5)
            shape.inset(by: 0.5).strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.34), location: 0),
                .init(color: palette.wash.opacity(0.48), location: 0.14),
                .init(color: .black.opacity(0.50), location: 0.48),
                .init(color: palette.edge.opacity(0.30 + 0.36 * glow), location: 0.83),
                .init(color: palette.accent.opacity(0.31 + 0.24 * impact), location: 1)
            ], startPoint: .top, endPoint: .bottom), lineWidth: 2.25)
            shape.inset(by: 3.5).strokeBorder(LinearGradient(colors: [
                .black.opacity(0.36), .clear, palette.accent.opacity(0.18 + 0.22 * impact)
            ], startPoint: .top, endPoint: .bottom), lineWidth: 0.65)
            shape.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.72), location: 0),
                .init(color: palette.accent.opacity(0.18), location: 0.21),
                .init(color: .white.opacity(0.77), location: 0.29),
                .init(color: palette.accent.opacity(0.21), location: 0.46),
                .init(color: .white.opacity(0.10), location: 0.73),
                .init(color: .white.opacity(0.86), location: 0.94),
                .init(color: palette.accent.opacity(0.62), location: 1)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: contrast == .increased ? 1.25 : 0.65)
            shape.inset(by: 0.5).strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.46), location: 0),
                .init(color: .clear, location: 0.12),
                .init(color: palette.accent.opacity(0.52), location: 0.28 + 0.08 * impact),
                .init(color: .clear, location: 0.49 + 0.10 * impact),
                .init(color: .white.opacity(0.67), location: 0.97),
                .init(color: .clear, location: 1)
            ], startPoint: .leading, endPoint: .trailing), lineWidth: 1.6)
            .opacity(0.48 + 0.52 * impact)
            shape.inset(by: 2.1).strokeBorder(LinearGradient(colors: [
                .clear, palette.accent.opacity(0.33), .white.opacity(0.78),
                palette.accent.opacity(0.24), .clear
            ], startPoint: .bottomLeading, endPoint: .topTrailing), lineWidth: 0.55)
            shape.inset(by: 0.65).strokeBorder(RadialGradient(colors: [
                .white, palette.accent, palette.wash, .clear
            ], center: UnitPoint(x: 0.5 + 0.17 * sin(motionTime * 1.45), y: 1),
               startRadius: 0, endRadius: 46 + impact * 179), lineWidth: 2)
                .opacity(0.20 * glow + 0.8 * impact)
        }
    }
}


// Preserve the cover exactly, including when the pointer passes over it.
private struct CoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

// The shell and its contents share one animation. A replacement face is
// invisible until the shell is near its destination, even on a slow frame.
struct IslandFaceReveal: AnimatableModifier {
    var progress: Double
    var threshold = 0.87
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    var visibility: Double {
        let t = min(1, max(0, (progress - threshold) / (1 - threshold)))
        return t * t * (3 - 2 * t)
    }
    func body(content: Content) -> some View {
        let amount = visibility
        content
            .opacity(amount)
            .offset(y: -3 * (1 - amount))
            .allowsHitTesting(amount >= 0.88)
            .accessibilityHidden(amount < 0.88)
    }
}

struct IslandView: View {
    @ObservedObject var m: Model
    @ObservedObject var study: IslandStudy
    @ObservedObject var activities: IslandActivities
    let companions: CompanionCenter
    var g: Geo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ns
    @ObservedObject var timer: IslandTimer
    @ObservedObject var sound = IslandSoundPanel()
    @ObservedObject var shelf: IslandShelfPanel
    let camera: IslandCamera

    @ObservedObject var weather: IslandWeather
    @StateObject private var files = IslandFiles()
    @LyricState private var faceChange: UUID?

    private var shelfVisible: Bool { shelf.isVisible(in: m) && study.page == nil && m.page == .home }
    private var showWave: Bool {
        m.page == .home && m.showsNowPlaying && m.hasTrack && m.playing
            && !shelfVisible && !timer.hovered && !timer.pinned
            && !sound.hovered && !sound.pinned
    }
    private var wide: Bool { m.page != .home || m.showsNowPlaying || study.page != nil }
    private var canDisplayActivity: Bool {
        m.page == .home && study.page == nil && study.preview == nil && !m.receivingFiles &&
            !shelfVisible && !m.overlayHidden
    }
    private var activity: IslandActivity? {
        guard canDisplayActivity, !activities.inactive else { return nil }
        return activities.current ?? (m.expanded ? activities.transfer : nil)
    }
    private var downloadRail: DownloadRailLayout? {
        DownloadRailLayout(transfer: activities.transfer, card: activity,
                           visible: canDisplayActivity && !activities.inactive,
                           expanded: m.expanded, width: islandWidth, geometry: g)
    }
    private var activityLayout: ActivityLayout? { activity.map { ActivityLayout($0, in: g) } }
    private var expandedWidth: CGFloat {
        if let page = study.page, m.page == .home { return g.bookSize(page).width }
        return wide ? g.ow : g.idleWidth
    }
    private var inlineHeight: CGFloat {
        guard let answer = inlineAnswer else { return 0 }
        return wide ? answer.playerHeight : answer.compactHeight
    }
    private var expandedHeight: CGFloat {
        if m.page == .weather { return g.notchH + weather.contentHeight }
        if m.page == .chat || m.page == .camera || m.page == .clipboard { return g.pageHeight }
        if let page = study.page { return g.bookSize(page).height }
        return (wide ? g.oh : g.idleHeight) + (shelfVisible ? g.shelfHeight : 0)
            + (activity == nil ? 0 : g.activityStrip)
            + inlineHeight
    }

    private let openSpring = Animation.spring(response: 0.34, dampingFraction: 0.89)
    private let closeSpring = Animation.spring(response: 0.31, dampingFraction: 0.93)
    private var faceTransition: AnyTransition {
        guard !reduceMotion, faceChange == nil else { return .identity }
        return .asymmetric(
            insertion: .modifier(active: IslandFaceReveal(progress: 0), identity: IslandFaceReveal(progress: 1)),
            removal: .modifier(active: IslandFaceReveal(progress: 0, threshold: 0.55),
                               identity: IslandFaceReveal(progress: 1, threshold: 0.55)))
    }
    private var resizeAnimation: Animation? {
        guard !reduceMotion, !m.receivingFiles else { return nil }
        if m.expanded && m.page == .home && study.page == nil {
            return .timingCurve(0.30, 0.72, 0.28, 1, duration: 0.205)
        }
        return openSpring
    }

    // Fade out the old controls, move the shell, then reveal the new ones.
    // SwiftUI's completion belongs to the actual resize. It stays in step
    // with missed frames and doesn't depend on the audio or lyric clocks.
    private func switchFace(toPlayer: Bool) {
        guard faceChange == nil, toPlayer != m.showsNowPlaying else { return }
        let select = { if toPlayer { m.openNowPlaying() } else { m.showNormalNotch() } }
        guard !reduceMotion, m.expanded, !m.receivingFiles else { select(); return }
        let token = UUID()
        withAnimation(.easeOut(duration: 0.05), completionCriteria: .logicallyComplete) {
            faceChange = token
        } completion: {
            guard faceChange == token else { return }
            withAnimation(resizeAnimation, completionCriteria: .logicallyComplete) {
                select()
            } completion: {
                guard faceChange == token else { return }
                withAnimation(.easeOut(duration: 0.11)) { faceChange = nil }
            }
        }
    }

    private var preview: StudyPreview? {
        m.expanded || m.receivingFiles || m.overlayHidden ? nil : study.preview
    }
    private var inlineAnswer: StudyPreview? {
        guard m.expanded, m.page == .home, !shelfVisible else { return nil }
        return study.preview
    }
    private var islandWidth: CGFloat {
        if m.expanded { return expandedWidth }
        return activityLayout?.width ?? preview.map { g.studySize($0).width } ?? g.cw
    }
    private var islandHeight: CGFloat {
        if m.expanded { return expandedHeight }
        if let activityLayout { return activityLayout.height }
        return preview.map { g.studySize($0).height } ?? g.notchH
    }
    private var cornerRadius: CGFloat {
        if m.expanded { return wide ? 27 : 22 }
        return activityLayout?.radius ?? (preview != nil ? 26 : 12)
    }
    private var silhouette: UnevenRoundedRectangle {
        UnevenRoundedRectangle(bottomLeadingRadius: cornerRadius, bottomTrailingRadius: cornerRadius,
                               style: .continuous)
    }
    private var previewAnimation: Animation? {
        if reduceMotion || !study.available { return nil }
        if m.expanded { return .spring(response: 0.40, dampingFraction: 0.91) }
        return preview == nil ? .easeInOut(duration: 0.23).delay(0.035) : .spring(response: 0.42, dampingFraction: 0.88)
    }
    private var previewTransition: AnyTransition {
        guard study.available else { return .identity }
        if reduceMotion { return .opacity.animation(.easeOut(duration: 0.15)) }
        let slide = AnyTransition.opacity.combined(with: .offset(y: -8))
        return .asymmetric(insertion: slide.animation(.easeOut(duration: 0.20).delay(0.055)),
                           removal: .opacity.animation(.easeOut(duration: 0.13)))
    }

    var body: some View {
        ZStack(alignment: .top) {
            if m.expanded && m.page == .camera {
                CameraPage(camera: camera, notchHeight: g.notchH) { m.page = .home }
                    .frame(width: expandedWidth, height: expandedHeight)
                    .transition(.opacity)
            } else if m.expanded {
                expandedBody
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
            } else if let activity {
                activityView(activity, expanded: false)
            } else if !m.overlayHidden {
                if preview == nil { collapsedBody.transition(.opacity) }
                if let preview {
                    StudyPreviewRow(preview: preview, open: study.openPreview, dismiss: study.close)
                        .frame(width: g.studySize(preview).width, height: preview.bodySize.height)
                        .padding(.top, g.notchH)
                        .id(preview.id)
                        .transition(previewTransition)
                        .zIndex(1)
                }
            }
        }
        .frame(width: islandWidth, height: islandHeight, alignment: .top)
        .background(alignment: .top) {
            // Alerts and the player share one continuous glass surface. A
            // closed alert borrows the same cover colors without an audio tap.
            if m.page != .camera && (m.expanded || activity != nil || preview != nil) {
                BeatAlbumGlass(m: m, palette: m.glassPalette(studyOpen: study.page != nil),
                               shape: silhouette, showWave: showWave,
                               allowsMotion: m.expanded && study.page == nil && !activities.inactive)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.09)),
                        removal: .opacity.animation(.easeOut(duration: 0.12).delay(0.13))))
            }
        }
        .overlay {
            if let start = activities.sweepStart, activity?.channel == .power {
                ChargingSweep(start: start, radius: cornerRadius)
            }
        }
        .clipShape(silhouette)
        .shadow(color: .black.opacity(m.expanded || preview != nil || activity != nil ? 0.34 : 0), radius: 14, y: 7)
        .shadow(color: .black.opacity(m.expanded ? 0.32 : 0), radius: 2, y: 1.5)
        // Outside the notch clip so the narrow rail sits just below the camera.
        // It doesn't enlarge the hover target or take clicks from other apps.
        .overlay(alignment: .bottom) {
            if let rail = downloadRail {
                DownloadRail(layout: rail)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.84)))
            }
        }
        .animation(reduceMotion || !canDisplayActivity ? nil : .easeOut(duration: 0.16),
                   value: activities.transfer != nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : m.expanded ? openSpring : closeSpring, value: m.expanded)
        .animation(reduceMotion || m.receivingFiles ? nil : .easeOut(duration: 0.20), value: m.page)
        .animation(resizeAnimation, value: wide)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.21), value: study.page?.bodySize)
        .animation(previewAnimation, value: preview?.id)
        .animation(previewAnimation, value: inlineAnswer?.id)
        .animation(reduceMotion || m.receivingFiles ? nil : activity == nil ? ActivityMotion.close : ActivityMotion.open,
                   value: activity?.id)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.30), value: m.title)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.30), value: m.art == nil)
        // A hidden panel stays mounted so music, timers and weather still run.
        .accessibilityHidden(m.overlayHidden)
        .allowsHitTesting(!m.overlayHidden)
        // The island itself is the drop target; an empty shelf has no visible UI.
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL], isTargeted: $m.dropOn) { providers in
            files.receive(providers) { urls in
                for file in urls where !m.shelf.contains(file) { m.shelf.append(file) }
                shelf.pinned = m.expanded
            }
        }
        .onChange(of: m.receivingFiles) { _, dropping in
            if dropping {
                if study.page != nil { study.close() }
                m.page = .home
            }
            study.refreshPresentation()
        }
        .onChange(of: CGSize(width: expandedWidth, height: expandedHeight), initial: true) { _, size in
            m.visiblePageWidth = size.width
            m.visiblePageHeight = size.height
        }
        .onChange(of: preview.map { g.studySize($0) } ?? .zero, initial: true) { _, size in
            m.visiblePreviewSize = size
        }
        .onChange(of: m.expanded && m.page == .home && study.page == nil && !m.receivingFiles) { _, active in
            if !active { faceChange = nil }
        }
        .onChange(of: m.page) { _, page in
            if page == .camera && m.expanded { camera.open() }
            else { camera.stop() }
            study.refreshPresentation()
            if page != .home {
                timer.hovered = false
                sound.hovered = false
                if !timer.pinned { timer.dismissEditor() }
            }
            m.onPageChange?(page)
        }
        .onAppear { weather.start() }
        .onChange(of: canDisplayActivity, initial: true) { _, visible in
            activities.setActivityVisibility(visible)
        }
        .onChange(of: m.power) { _, power in activities.tick(power: power, now: Date()) }
        .onReceive(m.tickDates) { date in
            activities.tick(power: m.power, now: date)
            study.refreshPresentation()
        }
        .onChange(of: timer.timers) { _, timers in activities.timersChanged(timers) }
        .onChange(of: !activities.inactive ? m.beatSource(studyOpen: study.page != nil, reduceMotion: reduceMotion) : nil,
                  initial: true) { _, source in m.beatMeter.configure(source) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didDeactivateApplicationNotification)) { event in
            if (event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" {
                m.beatMeter.retryPermission()
            }
        }
        .onDisappear {
            m.beatMeter.configure(nil)
            camera.stop()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            m.beatMeter.configure(nil)
            weather.prepareForSleep()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in
            weather.resume()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            weather.resume()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)) { _ in
            weather.resume()
        }
        .onChange(of: m.expanded) { _, expanded in
            if !expanded {
                study.hoverPreview(false)
                camera.stop()
                timer.hovered = false
                timer.pinned = false
                timer.dismissEditor()
                sound.hovered = false
                sound.pinned = false
                shelf.hoverOpen = false
                shelf.pinned = false
                shelf.iconHovered = false
                shelf.rowHovered = false
            }
        }
        .contextMenu {
            if m.page == .home {
                Button("Settings…", systemImage: "gearshape") { m.onShowSettings?() }
                Button("Notcha Menu…", systemImage: "menubar.rectangle") { m.onShowMenu?() }
                Divider()
                Button("Quit Notcha") { NSApp.terminate(nil) }
            }
        }
    }

    @ViewBuilder private func activityView(_ item: IslandActivity, expanded: Bool) -> some View {
        if let device = item.headphones {
            AirPodsAlert(device: device, geometry: g, expanded: expanded)
                .id(item.presentationID)
                .transition(reduceMotion ? .opacity : ActivityMotion.content)
        } else {
            standardActivity(item, expanded: expanded)
        }
    }

    private func standardActivity(_ item: IslandActivity, expanded: Bool) -> some View {
        LiveActivityView(card: item, geometry: g, expanded: expanded) {
            guard activities.current?.id == item.id else { return }
            activities.acknowledge(item)
            switch item.action {
            case .reveal(let file):
                NSWorkspace.shared.activateFileViewerSelecting([file])
            case .release:
                activities.showUpdate()
            case .calendar:
                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                    NSWorkspace.shared.openApplication(at: app, configuration: .init())
                }
            case .timer(let id):
                if item.kind == .timerDone {
                    timer.dismissFinished(id)
                } else if timer.focus(id) {
                    m.onShowTimer?()
                    showTimerControls()
                    timer.pinned = true
                }
            case nil: break
            }
        }
        .id(item.presentationID)
        .transition(reduceMotion ? .opacity : ActivityMotion.content)
    }

    // Album art, shared between collapsed and expanded states (it flies between them).
    func artView(size: CGFloat, radius: CGFloat) -> some View {
        Button { m.onFullscreen?() } label: {
            AlbumCover(art: m.art, side: size, radius: radius)
                .matchedGeometryEffect(id: "art", in: ns)
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(CoverButtonStyle())
        .accessibilityLabel(m.fullScreen ? "Close full-screen lyrics" : "Open full-screen lyrics")
    }

    var collapsedBody: some View {
        HStack(spacing: 0) {
            if m.musicAppOpen && m.hasTrack {
                artView(size: g.coverSide, radius: g.coverRadius)
                    .frame(width: g.side, height: g.notchH)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            } else if timer.remaining > 0 || timer.completed {
                Image(systemName: timer.completed ? "timer.circle.fill" : "timer")
                    .symbolEffect(.pulse, options: .repeating, isActive: timer.completed && !reduceMotion)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(timer.completed ? .orange : .white)
                    .frame(width: g.side, height: g.notchH)
            } else {
                Color.clear.frame(width: g.side, height: g.notchH)
            }

            Color.clear.frame(width: g.notchW, height: g.notchH)

            if m.musicAppOpen && m.hasTrack {
                HStack(spacing: 2) {
                    if let feedback = activities.swipeFeedback {
                        Image(systemName: feedback == .next ? "forward.fill" : "backward.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(m.palette.meter)
                    } else if m.playing {
                        EQ(tint: m.palette.meter, compact: true, active: !activities.inactive)
                    } else {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Group {
                        if timer.completed || timer.remaining > 0 {
                            Text(timer.completed ? "Done" : fmt(timer.remaining))
                                .foregroundColor(timer.completed ? .orange : .white)
                        } else {
                            RemainingLabel(clock: m.clock)
                        }
                    }
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1).allowsTightening(true).minimumScaleFactor(0.7)
                    .frame(width: 31, alignment: .center)
                    .transaction { $0.animation = nil }
                }
                .foregroundColor(.white)
                .frame(width: g.side, height: g.notchH, alignment: .trailing)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            } else if timer.remaining > 0 || timer.completed {
                Text(timer.completed ? "Done" : fmt(timer.remaining))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(timer.completed ? .orange : .white)
                    .frame(width: g.side, height: g.notchH)
            } else {
                Color.clear.frame(width: g.side, height: g.notchH)
            }
        }
        .frame(width: g.cw, height: g.notchH)
        // Outline just the artwork and digits so they stay legible on light menu bars.
        .shadow(color: .black.opacity(preview == nil ? 0.92 : 0), radius: 0.75, y: 0.45)
        .shadow(color: .black.opacity(preview == nil ? 0.46 : 0), radius: 1.5, y: 0.3)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.85), value: m.hasTrack)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.85), value: m.musicAppOpen)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: m.playing)
    }

    @ViewBuilder private var studyButton: some View {
        if study.available {
            Button(action: study.openLatest) {
                Image(systemName: study.working ? "ellipsis.circle" : (study.latest == nil ? "book" : "book.fill"))
                    .font(.system(size: wide ? 14 : 16, weight: .medium))
                    .foregroundStyle(study.latest == nil && !study.working ? Color.white.opacity(0.87) : .mint)
                    .frame(minWidth: wide ? 22 : 32, minHeight: wide ? 28 : 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle()).help("Margin Study · Latest answer")
            .accessibilityLabel("Open latest Margin Study answer")
        }
    }

    private var idleClock: some View {
        TimelineView(.everyMinute) { tick in
            clockLabel(at: tick.date, showTime: inlineAnswer == nil)
        }
    }

    private func clockLabel(at date: Date, showTime: Bool) -> some View {
        let dateLabel = date.formatted(date: .complete, time: showTime ? .shortened : .omitted)
        return VStack(spacing: 1) {
            ViewThatFits(in: .horizontal) {
                Text(date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                    .fixedSize(horizontal: true, vertical: false)
                Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .minimumScaleFactor(0.8)
            }
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.73))
            if showTime {
                Text(date, style: .time)
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92))
                    .minimumScaleFactor(0.8)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dateLabel)
        .help(dateLabel)
    }

    private var cameraButton: some View {
        Button { m.page = .camera } label: {
            Image(systemName: "camera.fill")
                .font(.system(size: wide ? 13 : 12, weight: .medium))
                .frame(width: wide ? 26 : 21, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Open camera")
        .accessibilityLabel("Open camera")
    }

    private var homeButton: some View {
        Button {
            // Uncover the central Play button without stopping any timers.
            timer.pinned = false
            timer.hovered = false
            sound.pinned = false
            sound.hovered = false
            switchFace(toPlayer: false)
        } label: {
            Image(systemName: "house.fill")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Back to the normal notch")
        .accessibilityLabel("Back to the normal notch")
    }

    private var statusStrip: some View {
        let inset: CGFloat = wide ? 22 : 6
        let wing = (expandedWidth - g.notchW) / 2 - inset
        return HStack(spacing: 0) {
            HStack(spacing: wide ? 5 : 3) {
                if m.page == .home && study.page == nil {
                    chatButton
                    Button { m.page = .clipboard } label: {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: wide ? 23 : 20, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help("Clipboard History").accessibilityLabel("Clipboard History")
                    if m.showsNowPlaying { studyButton }
                }
            }
            .padding(.leading, wide ? 0 : 3)
            .frame(width: wing, alignment: .leading)
            Color.clear.frame(width: g.notchW)
            Group {
                if m.page == .home && study.page == nil {
                    HStack(spacing: wide ? 5 : 2) {
                        // The innermost right-hand button stays inside the compact hit area.
                        if m.showsNowPlaying { homeButton }
                        cameraButton.fixedSize()
                        WeatherBadge(weather: weather, compact: !wide) { m.page = .weather }
                    }
                } else {
                    TimelineView(.everyMinute) { tick in
                        Text(tick.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .foregroundStyle(.white.opacity(0.68))
                    }
                }
            }
            .frame(width: wing, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, inset)
        .frame(height: g.notchH)
    }

    var expandedBody: some View {
        VStack(spacing: 0) {
            if m.page == .home && study.page == nil {
                // Lay out each set of controls at its final size. The shell
                // provides the clip, so buttons never travel across the camera.
                VStack(spacing: 0) {
                    statusStrip
                    if m.showsNowPlaying { musicBody } else { idleBody }
                }
                .frame(width: expandedWidth)
                .fixedSize(horizontal: false, vertical: true)
                .id(m.showsNowPlaying)
                .transition(faceTransition)
                .opacity(faceChange == nil ? 1 : 0)
                .offset(y: faceChange == nil ? 0 : -3)
                .allowsHitTesting(faceChange == nil)
                .accessibilityHidden(faceChange != nil)
            } else if study.page != nil && m.page == .home {
                Color.clear.frame(height: g.notchH)
            } else {
                statusStrip
            }
            if m.page == .chat {
                ChatPage(chat: m.chat) { m.page = .home }
            } else if m.page == .clipboard {
                ClipboardPage(center: companions, pinned: $m.clipboardPinned, back: { m.page = .home }, capture: { m.onScreenshot?() }, copied: {
                    if m.page == .clipboard { m.onClipboardCopy?() }
                })
            } else if m.page == .weather {
                WeatherPage(weather: weather) { m.page = .home }
            } else if let page = study.page {
                IslandStudyView(page: page, open: study.openApplication, close: study.close)
                    .transition(.opacity)
            }
            if shelfVisible {
                shelfRow.padding(.horizontal, 22).padding(.top, 6)
                    .onHover { shelf.rowHovered = $0; updateShelfHover($0) }
            }
            Spacer(minLength: 0)
            if let answer = inlineAnswer {
                InlineStudyAnswer(preview: answer, open: study.openPreview, dismiss: study.close)
                    .frame(height: inlineHeight)
                    .onHover { study.hoverPreview($0) }
                    .id(answer.id).transition(previewTransition)
            }
            if let activity { activityView(activity, expanded: true) }
        }
        .foregroundColor(.white)
        .environment(\.colorScheme, .dark)
        .frame(width: expandedWidth, height: expandedHeight, alignment: .top)
    }

    var musicBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                artView(size: 68, radius: 14)
                    .background {
                        RoundedRectangle(cornerRadius: 15.5, style: .continuous)
                            .fill(LinearGradient(colors: [
                                .white.opacity(0.70), m.palette.accent.opacity(0.27),
                                .black.opacity(0.48), m.palette.accent.opacity(0.44)
                            ], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .padding(-1.2)
                    }
                    .shadow(color: .black.opacity(0.57), radius: 1.5, y: 1.7)
                    .shadow(color: .black.opacity(0.48), radius: 7, y: 5)
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m.hasTrack ? m.title : "Nothing playing")
                                .font(.system(size: 17, weight: .semibold))
                                .tracking(-0.25)
                            Text(m.artist.isEmpty ? "Resume in " + m.defaultPlayer.label : m.artist)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.80))
                        }
                        .lineLimit(1).minimumScaleFactor(0.88)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id([m.title, m.artist])
                        .transition(.opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.21), value: m.lyricsKey)
                        playbackControls.fixedSize().padding(.horizontal, 6)
                    }
                    .scrollForVolume()
                    Spacer(minLength: 4)
                    progress
                }
                .padding(.vertical, 3)
                .frame(height: 68)
            }
            .padding(.top, 4)
            LyricsView(m: m).padding(.top, 8)
            utilityRow.padding(.top, 8)
        }
        .padding(.horizontal, 22)
    }

    var idleBody: some View {
        utilityRow.padding(.horizontal, 14)
    }

    private var chatButton: some View {
        Button { m.page = .chat } label: {
            ChatMark().frame(width: 20, height: 20)
                .frame(width: wide ? 25 : 22, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help("Ask ChatGPT").accessibilityLabel("Ask ChatGPT")
    }

    @ViewBuilder private var shelfButton: some View {
        if !m.shelf.isEmpty {
            Button { shelf.pinned.toggle() } label: {
                Image(systemName: "tray.full")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 30, height: 30).contentShape(Circle())
            }
            .help("Show saved files").accessibilityLabel("Show saved files")
            .onHover { shelf.iconHovered = $0; updateShelfHover($0) }
        }
    }

    @ViewBuilder private var shortcutRow: some View {
        if m.showsNowPlaying {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                if m.youtubeNeedsAccess {
                    Button(action: YouTubeMusicApp.requestAccess) {
                        Label("Connect YouTube Music", systemImage: "play.rectangle.fill")
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.86))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(.white.opacity(0.07), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .help("Allow Notcha to control the YouTube Music web app in Privacy & Security.")

                }
                Spacer(minLength: 0)
                shelfButton
            }
            .padding(.horizontal, 13)
        } else {
            // Equal sides keep Play centered as the date, book and shelf change.
            HStack(spacing: 4) {
                idleClock.frame(minWidth: 0, maxWidth: .infinity)
                playButton(inPlayer: false)
                HStack(spacing: 8) {
                    studyButton
                    shelfButton
                }
                .frame(minWidth: 0, maxWidth: .infinity)
            }
        }
    }

    // The controls replace the middle of the row, keeping the island's size
    // and the two entry icons fixed while the pointer moves between them.
    private func revealControls(from offset: CGFloat) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: offset)), removal: .opacity)
    }

    // Keep the hit area fixed when the pointer opens the timer wheels.
    private var timerBadge: some View {
        let item = timer.hovered || timer.pinned ? nil : timer.displayTimer
        return VStack(spacing: 1) {
            Image(systemName: timer.completed ? "timer.circle.fill" : item?.running == false ? "pause.fill" : "timer")
                .symbolEffect(.pulse, options: .repeating, isActive: timer.completed && !reduceMotion)
                .font(.system(size: item == nil ? 14 : 12, weight: .medium))
            if let item {
                Text(item.previewTime)
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.80)
            }
        }
        .foregroundStyle(item != nil || timer.completed ? Color.orange : Color.white.opacity(timer.hovered || timer.pinned ? 1 : 0.8))
        .frame(width: 40, height: 32)
        .background {
            if item != nil {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.orange.opacity(0.11))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.orange.opacity(0.20), lineWidth: 0.6))
            }
        }
        .frame(width: 30, height: 30)
        .background {
            if item == nil { ControlBezel(active: timer.pinned || timer.hovered).padding(0.75) }
        }
        .contentShape(Rectangle())
    }

    var utilityRow: some View {
        HStack(spacing: 8) {
            Button {
                timer.pinned.toggle()
                sound.pinned = false
                sound.hovered = false
            } label: {
                timerBadge
            }
            .background {
                ControlScrollInput(wheelStep: 1) { minutes in
                    guard m.expanded, study.page == nil, m.page == .home else { return }
                    showTimerControls()
                    timer.scrollMinutes(minutes)
                }.allowsHitTesting(false)
            }
            .help("Scroll to adjust minutes · Click to pin timer controls")
            .accessibilityLabel("Timer controls")
            .accessibilityValue(timer.adding && (timer.hovered || timer.pinned) ? "\(timer.customMinutes) minutes, \(timer.customSeconds) seconds" : timer.displayTimer?.previewLabel ?? "No timer")
            .accessibilityAdjustableAction { direction in
                showTimerControls()
                switch direction {
                case .increment: timer.scrollMinutes(1)
                case .decrement: timer.scrollMinutes(-1)
                @unknown default: break
                }
            }
            .onHover { inside in
                if inside { showTimerControls() }
            }

            Group {
                if timer.hovered || timer.pinned {
                    timerControls.transition(revealControls(from: -7))
                } else if sound.hovered || sound.pinned {
                    soundControls.transition(revealControls(from: 7))
                } else {
                    shortcutRow.transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background {
                if !timer.hovered && !timer.pinned {
                    PlaybackRegion(kind: .volume).allowsHitTesting(false).accessibilityHidden(true)
                }
            }

            Button {
                sound.pinned.toggle()
                timer.pinned = false
                timer.hovered = false
            } label: {
                Group {
                    if sound.showingLevel && !sound.hovered && !sound.pinned {
                        Text(sound.percent.map { "\($0)%" } ?? "—")
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                }
                    .foregroundColor(.white.opacity(sound.hovered || sound.pinned ? 1 : 0.8))
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 30, height: 30)
                    .background { ControlBezel(active: sound.pinned || sound.hovered).padding(0.75) }
                    .contentShape(Rectangle())
            }
            .scrollForVolume()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: sound.showingLevel)
            .help("Scroll to adjust volume · Click to pin sound controls")
            .accessibilityLabel("Sound controls")
            .accessibilityValue(sound.percent.map { "\($0)%" } ?? "")
            .accessibilityAdjustableAction { direction in
                showSoundControls()
                switch direction {
                case .increment: sound.adjust(by: 2)
                case .decrement: sound.adjust(by: -2)
                @unknown default: break
                }
            }
            .onHover { inside in
                if inside { showSoundControls() }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .buttonStyle(PressStyle())
        .frame(height: 36)
        .contentShape(Rectangle())
        .onHover { inside in
            if !inside {
                timer.hovered = false
                sound.hovered = false
            }
        }
        .onChange(of: timer.hovered || timer.pinned) { _, isOpen in
            if !isOpen { timer.dismissEditor() }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: timer.hovered || timer.pinned)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: sound.hovered || sound.pinned)
    }

    private func updateShelfHover(_ inside: Bool) {
        if inside {
            DispatchQueue.main.asyncAfter(deadline: .now() + IslandHover.delay) {
                if shelf.iconHovered && m.expanded && NSEvent.pressedMouseButtons == 0 {
                    shelf.hoverOpen = true
                }
            }
        } else {
            // Give the pointer time to travel from the tray button to the row.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if !shelf.iconHovered && !shelf.rowHovered { shelf.hoverOpen = false }
            }
        }
    }

    private func showTimerControls() {
        timer.hovered = true
        sound.hovered = false
        sound.pinned = false
    }

    private func showSoundControls() {
        guard !sound.hovered else { return }
        sound.hovered = true
        timer.hovered = false
        timer.pinned = false
    }

    var soundControls: some View {
        HStack(spacing: 8) {
            Button { sound.adjust(by: -10) } label: {
                Image(systemName: "speaker.minus").frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .disabled(sound.percent == nil || sound.percent == 0)
            .help("Lower system volume")
            .accessibilityLabel("Lower system volume")
            Text(sound.percent.map { "\($0)%" } ?? "—")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .frame(width: 44, height: 26)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                    IslandInset(shape: shape)
                        .overlay(alignment: .leading) {
                            if let percent = sound.percent {
                                (sound.muted == true ? Color.orange : m.palette.accent)
                                    .opacity(0.20).frame(width: 44 * CGFloat(percent) / 100)
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: percent)
                            }
                        }
                        .clipShape(shape)
                }
                .help(sound.percent == nil ? "Volume unavailable on this output" : "System volume")
            Button { sound.adjust(by: 10) } label: {
                Image(systemName: "speaker.plus").frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .disabled(sound.percent == nil || sound.percent == 100)
            .help("Raise system volume")
            .accessibilityLabel("Raise system volume")
            Divider().frame(height: 14)
            Button { sound.toggleMute() } label: {
                Image(systemName: "speaker.slash.fill")
                    .foregroundStyle(sound.muted == true ? .orange : .white)
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .disabled(sound.muted == nil)
            .help(sound.muted == true ? "Unmute system audio" : "Mute system audio")
            .accessibilityLabel(sound.muted == true ? "Unmute system audio" : "Mute system audio")
        }
        .onReceive(m.tickDates) { _ in sound.refresh() }
    }

    private func timerWheel(value: Int, unit: String, upperBound: Int,
                            change: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(.white.opacity(0.64))
            Text("\(value)")
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(value)))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: value)
            Text(unit).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.72))
        }
        .frame(width: unit == "min" ? 68 : 58, height: 26)
        .background(IslandInset(shape: RoundedRectangle(cornerRadius: 9, style: .continuous)))
        .background { ControlScrollInput(wheelStep: 1, onChange: change).allowsHitTesting(false) }
        .help("Scroll to adjust \(unit == "min" ? "minutes" : "seconds")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unit == "min" ? "Minutes" : "Seconds")
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if value < upperBound { change(1) }
            case .decrement: if value > 0 { change(-1) }
            @unknown default: break
            }
        }
    }

    var timerControls: some View {
        HStack(spacing: 7) {
            if timer.adding {
                timerWheel(value: timer.customMinutes, unit: "min", upperBound: 180) { step in
                    timer.customMinutes = max(0, min(180, timer.customMinutes + step))
                }
                timerWheel(value: timer.customSeconds, unit: "sec", upperBound: 59) { step in
                    timer.customSeconds = max(0, min(59, timer.customSeconds + step))
                }
                Button { timer.start(seconds: timer.customMinutes * 60 + timer.customSeconds) } label: {
                    Image(systemName: "play.fill").frame(width: 22, height: 26).contentShape(Rectangle())
                }
                .disabled(timer.customMinutes == 0 && timer.customSeconds == 0)
                .help("Start timer")
                if !timer.timers.isEmpty {
                    Button { timer.adding = false; timer.resetDuration() } label: { Image(systemName: "xmark") }
                        .help("Back to running timers")
                }
            } else if let current = timer.current {
                if timer.timers.count > 1 {
                    Button { timer.select(-1) } label: { Image(systemName: "chevron.left") }.help("Previous timer")
                    Text("\(timer.selected + 1)/\(timer.timers.count)").monospacedDigit()
                    Button { timer.select(1) } label: { Image(systemName: "chevron.right") }.help("Next timer")
                }
                Text(current.completed ? "Done" : fmt(current.remaining))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundColor(current.completed ? .orange : .white)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(IslandInset(shape: RoundedRectangle(cornerRadius: 9, style: .continuous)))
                    .background {
                        ControlScrollInput(wheelStep: 1) { timer.scrollMinutes($0) }.allowsHitTesting(false)
                    }
                    .help("Scroll to adjust minutes")
                    .lineLimit(1)
                if !current.completed {
                    Button { timer.toggle() } label: { Image(systemName: current.running ? "pause.fill" : "play.fill") }
                        .help(current.running ? "Pause timer" : "Resume timer")
                }
                Button { timer.removeCurrent() } label: { Image(systemName: "xmark") }
                    .help("Remove timer")
                Button { timer.adding = true } label: { Image(systemName: "plus") }
                    .help("Add another timer")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .contextMenu {
            if timer.adding {
                ForEach([1, 5, 10], id: \.self) { minutes in
                    Button("\(minutes) minute\(minutes == 1 ? "" : "s")") {
                        timer.customMinutes = minutes
                        timer.customSeconds = 0
                    }
                }
            }
        }
    }

    var progress: some View {
        HStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(fmt(Int(m.displayedPosition(at: timeline.date))))
            }
            SeekBar(model: m, height: 4).padding(.vertical, -3)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(fmt(Int(max(m.dur - m.displayedPosition(at: timeline.date), 0))))
            }
        }
        .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
        .foregroundColor(m.scrubProgress != nil ? m.palette.accent : .white.opacity(0.73))
    }

    private func playButton(inPlayer: Bool) -> some View {
        let pause = inPlayer && m.playing
        let busy = inPlayer && m.startingPlayer
        let label = !inPlayer ? "Show Now Playing" : pause ? "Pause" :
            m.hasTrack ? "Play" : "Resume in " + m.defaultPlayer.label
        return Button {
            if inPlayer { m.control("playpause") } else { switchFace(toPlayer: true) }
        } label: {
            Image(systemName: busy ? "ellipsis" : pause ? "pause.fill" : "play.fill")
                .font(.system(size: inPlayer ? 18.5 : 17, weight: .medium))
                .foregroundStyle(.white)
                .offset(x: pause || busy ? 0 : 0.8)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .disabled(busy)
        .help(label)
        .accessibilityLabel(label)
    }

    private var playbackControls: some View {
        HStack(spacing: 5) {
            Button { m.control("previous track") } label: {
                Image(systemName: "backward.fill").frame(width: 28, height: 32).contentShape(Rectangle())
                    .offset(x: !reduceMotion && activities.swipeFeedback == .previous ? -3 : 0)
                    .foregroundStyle(activities.swipeFeedback == .previous ? m.palette.accent : .white)
            }
            .accessibilityLabel("Previous track")
            .disabled(!m.hasTrack)
            playButton(inPlayer: true)
            Button { m.control("next track") } label: {
                Image(systemName: "forward.fill").frame(width: 28, height: 32).contentShape(Rectangle())
                    .offset(x: !reduceMotion && activities.swipeFeedback == .next ? 3 : 0)
                    .foregroundStyle(activities.swipeFeedback == .next ? m.palette.accent : .white)
            }
            .accessibilityLabel("Next track")
            .disabled(!m.hasTrack)
        }
        .buttonStyle(PressStyle())
        .font(.system(size: 14, weight: .semibold))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: m.playing)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: activities.swipeFeedback)
    }

    var shelfRow: some View {
        HStack(spacing: 8) {
            if m.receivingFiles || m.shelf.isEmpty {
                Label("Save to shelf", systemImage: "tray.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(m.shelf, id: \.self) { u in
                            Button { NSWorkspace.shared.open(u) } label: {
                                HStack(spacing: 5) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: u.path))
                                        .resizable().frame(width: 15, height: 15)
                                    Text(u.lastPathComponent).font(.system(size: 11)).lineLimit(1)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(IslandInset(shape: Capsule(), highlighted: true))
                            }
                            .buttonStyle(PressStyle())
                            .onDrag { NSItemProvider(object: u as NSURL) }
                            .help("Click to open, drag to another app, or right-click to remove")
                            .contextMenu {
                                Button("AirDrop…") { files.send([u]) }
                                Button("Remove") { m.shelf.removeAll { $0 == u } }
                            }
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
                        }
                    }
                }
                Button("Clear") { withAnimation { m.shelf.removeAll() } }
                    .buttonStyle(PressStyle()).font(.system(size: 11)).foregroundColor(.red)
            }
            Button { files.send(m.shelf) } label: {
                HStack(spacing: 5) {
                    AirDropGlyph().frame(width: 15, height: 15)
                    Text("AirDrop")
                }
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: m.receivingFiles ? 112 : 84, height: 26)
                    .background {
                        Capsule().fill(LinearGradient(colors: [.cyan.opacity(0.62), .blue.opacity(0.83)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                            .opacity(m.airDropOn ? 1 : 0.60)
                            .overlay(Capsule().strokeBorder(.white.opacity(m.airDropOn ? 0.75 : 0.24),
                                                            lineWidth: 0.7))
                    }
                    .foregroundStyle(.white)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Drop here or click to AirDrop the shelf")
            .onDrop(of: [UTType.fileURL], isTargeted: $m.airDropOn) { providers in
                files.receive(providers, forSharing: true) { files.send($0) }
            }
        }
        .foregroundColor(.white.opacity(0.88))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            shape.fill(.black.opacity(0.14))
            shape.strokeBorder(Color.white.opacity(m.receivingFiles ? 0.58 : 0.18),
                               style: StrokeStyle(lineWidth: 0.8, lineCap: .round, dash: m.shelf.isEmpty ? [4] : []))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: m.airDropOn)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: m.dropOn)
    }
}

// MARK: - Full-screen lyrics
final class FullWindow: NSWindow {
    var onClose: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onClose?() } else { super.keyDown(with: event) }   // Esc
    }
}

struct FullLyricsView: View {
    @ObservedObject var m: Model
    var topInset: CGFloat = 0
    let activities: IslandActivities
    var sound = IslandSoundPanel()
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let margin = min(150, max(22, size.width * 0.075))
            let top = max(geo.safeAreaInsets.top, topInset) + 14
            let compact = size.width < 760 || size.height < 490 || size.width < size.height * 1.12
            ZStack(alignment: .topTrailing) {
                if compact {
                    VStack(spacing: 14) {
                        LyricsView(m: m, full: true)
                        FullPlayer(m: m, activities: activities, sound: sound, compact: true, width: size.width - 2 * margin)
                    }
                    .padding(.top, top + 38 - LyricsView.header)
                    .padding(.bottom, 26)
                    .padding(.horizontal, margin)
                } else {
                    let width = min(464, size.width * 0.30, size.height * 0.47)
                    HStack(spacing: min(154, size.width * 0.078)) {
                        FullPlayer(m: m, activities: activities, sound: sound, compact: false, width: width)
                            .padding(.top, LyricsView.header)
                        LyricsView(m: m, full: true)
                    }
                    .padding(.leading, margin + size.width * 0.015)
                    .padding(.trailing, margin)
                    .padding(.top, max(top + 32, size.height * 0.075) - LyricsView.header)
                    .padding(.bottom, max(top + 32, size.height * 0.075))
                }

                Button(action: onClose) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut(.escape, modifiers: [])
                .accessibilityLabel("Close full-screen lyrics")
                .help("Close (Esc)")
                .padding(.top, top).padding(.trailing, 24)
            }
            .frame(width: size.width, height: size.height)
            .modifier(FullScreenGlassGroup())
            .background {
                AlbumBackdrop(art: m.art, palette: m.palette, compact: compact)
            }
            .clipped()
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

// Keep the artwork's aspect ratio out of the player's layout calculation.
private struct FullScreenGlassGroup: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}

struct AlbumBackdrop: View {
    let art: NSImage?
    let palette: AlbumPalette
    let compact: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Color(red: 0.075, green: 0.077, blue: 0.115)
                if let art, !opaque {
                    Image(nsImage: art).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .saturation(1.16)
                        .blur(radius: min(115, size.height * 0.12), opaque: true)
                        .scaleEffect(1.12)
                        .id(ObjectIdentifier(art)).transition(.opacity)
                }
                RadialGradient(colors: [palette.wash.opacity(0.62), .clear],
                               center: UnitPoint(x: 0.22, y: 0.32),
                               startRadius: 0, endRadius: size.width * 0.58)
                RadialGradient(colors: [palette.edge.opacity(0.38), .clear],
                               center: UnitPoint(x: 0.88, y: 0.95),
                               startRadius: 0, endRadius: size.width * 0.62)
                LinearGradient(colors: [.black.opacity(0.32), .black.opacity(0.54), .black.opacity(0.60)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0.19), .clear, .black.opacity(0.53)],
                               startPoint: .top, endPoint: .bottom)
                // Keep lyrics legible over bright covers.
                EllipticalGradient(stops: [
                    .init(color: .black.opacity(0.21), location: 0),
                    .init(color: .black.opacity(0.16), location: 0.54),
                    .init(color: .clear, location: 1)
                ], center: UnitPoint(x: compact ? 0.5 : 0.64, y: compact ? 0.40 : 0.48),
                   startRadiusFraction: 0, endRadiusFraction: compact ? 0.77 : 0.48)
                if contrast == .increased { Color.black.opacity(0.40) }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: art)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: palette)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct VolumeReadout: View {
    @ObservedObject var sound: IslandSoundPanel
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if sound.showingLevel {
                HStack(spacing: 6) {
                    if !compact { Image(systemName: sound.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                    Text(sound.percent.map { "\($0)%" } ?? "—")
                        .monospacedDigit()
                }
                .font(.system(size: compact ? 11 : 14, weight: .semibold, design: .rounded))
                .padding(.horizontal, compact ? 5 : 12).padding(.vertical, compact ? 3 : 7)
                .background(.black.opacity(0.72), in: Capsule())
                .padding(.bottom, compact ? 4 : 16)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: sound.showingLevel)
    }
}

private struct FullPlayer: View {
    @ObservedObject var m: Model
    @ObservedObject var activities: IslandActivities
    let sound: IslandSoundPanel
    let compact: Bool
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scale = compact ? min(1, width / 420) : min(1.16, width / 380)
        Group {
            if compact {
                VStack(spacing: 10) {
                    HStack(spacing: 14) {
                        cover(side: 54)
                        trackInfo(size: 19)
                        if m.hasTrack { controls(scale: 0.77 * scale) }
                    }
                    if m.hasTrack { timeline }
                }
            } else {
                VStack(alignment: .leading, spacing: 23 * scale) {
                    cover(side: width)
                    HStack(spacing: 14) {
                        trackInfo(size: 26 * scale)
                        if m.playing { EQ(tint: m.palette.accent).scaleEffect(1.22).padding(.trailing, 5) }
                    }
                    if m.hasTrack {
                        VStack(spacing: 12 * scale) {
                            timeline
                            controls(scale: scale)
                        }
                    }
                }
            }
        }
        .frame(width: width)
    }

    private func cover(side: CGFloat) -> some View {
        AlbumCover(art: m.art, side: side, radius: min(30, side * 0.085 + 5))
            .shadow(color: .black.opacity(0.26), radius: side * 0.021, y: side * 0.013)
            .shadow(color: .black.opacity(0.40), radius: side * 0.085, y: side * 0.052)
            .scaleEffect(compact || m.playing || reduceMotion ? 1 : 0.94)
            .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.84), value: m.playing)
            .overlay(alignment: .bottom) {
                VolumeReadout(sound: sound, compact: compact).allowsHitTesting(false)
            }
    }

    private func trackInfo(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(m.hasTrack ? m.title : "Nothing playing")
                .font(.system(size: size, weight: .bold, design: .rounded))
            if !m.artist.isEmpty {
                Text(m.artist)
                    .font(.system(size: max(14, size * 0.72), weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .lineLimit(1).minimumScaleFactor(0.78)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentTransition(.opacity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: m.lyricsKey)
    }

    private var timeline: some View {
        VStack(spacing: 4) {
            SeekBar(model: m, height: 5).padding(.vertical, -2)
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                let elapsed = m.displayedPosition(at: tl.date)
                HStack {
                    Text(fmt(Int(elapsed)))
                    Spacer()
                    Text("−" + fmt(Int(m.dur - elapsed)))
                }
                .font(.system(size: compact ? 11 : 13, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(m.scrubProgress != nil ? m.palette.accent : .white.opacity(0.72))
            }
        }
    }

    private func controls(scale: CGFloat) -> some View {
        HStack(spacing: 25 * scale) {
            transport("backward.fill", "Previous track", command: "previous track", scale: scale)
            transport(m.playing ? "pause.fill" : "play.fill", m.playing ? "Pause" : "Play",
                      command: "playpause", scale: scale)
                .keyboardShortcut(.space, modifiers: [])
            transport("forward.fill", "Next track", command: "next track", scale: scale)
        }
        .buttonStyle(PressStyle())
        .frame(maxWidth: compact ? nil : .infinity)
        .scrollForVolume()
    }

    private func transport(_ symbol: String, _ label: String, command: String, scale: CGFloat) -> some View {
        let direction = activities.swipeFeedback
        let lit = (direction == .next && command == "next track") || (direction == .previous && command == "previous track")
        return Button { m.control(command) } label: {
            Image(systemName: symbol)
                .font(.system(size: (command == "playpause" ? 31 : 23) * scale, weight: .semibold))
                .frame(width: (command == "playpause" ? 64 : 48) * scale, height: (command == "playpause" ? 64 : 48) * scale)
                .foregroundStyle(lit ? m.palette.accent : .white)
                .offset(x: symbol == "play.fill" ? 1.5 * scale : 0)
                .offset(x: lit && !reduceMotion ? (direction == .next ? 4 : -4) : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: lit)
                .contentShape(Rectangle())
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: symbol)
        .accessibilityLabel(label)
        .help(label)
    }
}

// MARK: - Panel + App
// The menu bar icon is optional. Keep the same menu and all its live state available
// from the open island even when the status item has been removed.
@MainActor
final class IslandMenuBar: NSObject {
    let item: NSStatusItem
    let menu = NSMenu(title: "Notcha")
    private var settingsWindow: NSPanel?
    var onSetup: (() -> Void)?

    override init() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        // macOS 26+ has its own per-app control. A second hide switch would
        // leave the icon missing even when the user allows it in Settings.
        item.behavior = Self.usesSystemMenuControls ? [] : [.removalAllowed]
        // AppKit saves visibility and position together, including manual removal.
        Self.migrateStatusPreferences(.standard)
        item.autosaveName = "Notcha"
        item.button?.image = Self.menuIcon()
        item.button?.setAccessibilityLabel("Notcha")
        item.button?.toolTip = "Notcha"
        item.menu = menu
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Set Up Features…", action: #selector(showGuide), keyEquivalent: "").target = self
        menu.addItem(.separator())
    }

    // A template of the titanium mark stays legible on both menu bar styles.
    static func menuIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: 0.5, y: 15.5))
            mark.line(to: NSPoint(x: 3.8, y: 2.5))
            mark.line(to: NSPoint(x: 5, y: 2.5))
            mark.line(to: NSPoint(x: 5.25, y: 3.2))
            mark.line(to: NSPoint(x: 6.4, y: 3.2))
            mark.line(to: NSPoint(x: 6.8, y: 2.5))
            mark.line(to: NSPoint(x: 7.5, y: 2.5))
            mark.line(to: NSPoint(x: 12.15, y: 10.4))
            mark.line(to: NSPoint(x: 14.05, y: 2.5))
            mark.line(to: NSPoint(x: 17.5, y: 2.5))
            mark.line(to: NSPoint(x: 14.3, y: 15.5))
            mark.line(to: NSPoint(x: 10.95, y: 15.5))
            mark.line(to: NSPoint(x: 5.95, y: 7.4))
            mark.line(to: NSPoint(x: 3.95, y: 15.5))
            mark.close()
            NSColor.black.setFill()
            mark.fill()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "Notcha"
        return icon
    }

    static var usesSystemMenuControls: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    static func openSystemMenuControls() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // AppKit keys the user's hidden state and position by autosave name.
    // Keep that choice across the rename, without changing Control Center
    // or registering a second item. A later user choice must always win.
    static func migrateStatusPreferences(_ defaults: UserDefaults) {
        let marker = "menuBar.migratedToNotcha"
        guard !defaults.bool(forKey: marker) else { return }
        for key in ["Visible", "VisibleCC", "Preferred Position", "Preferred PositionCC"] {
            let prefix = "NSStatusItem " + key + " "
            if let previous = defaults.object(forKey: prefix + "NotchIsland"),
               defaults.object(forKey: prefix + "Notcha") == nil {
                defaults.set(previous, forKey: prefix + "Notcha")
            }
        }
        defaults.set(true, forKey: marker)
    }

    @objc func showGuide() {
        settingsWindow?.close()
        onSetup?()
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable],
                                backing: .buffered, defer: false)
            panel.title = "Notcha Settings"
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let view = NSHostingView(rootView: MenuBarSettings(item: item, setup: { [weak self] in
                self?.showGuide()
            }) { [weak panel] in panel?.close() })
            panel.contentView = view
            panel.setContentSize(view.fittingSize)
            panel.center()
            settingsWindow = panel
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func showMenu() {
        // Let the SwiftUI context menu finish dismissing before starting tracking.
        DispatchQueue.main.async { [weak self] in
            self?.menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}

struct MenuBarSettings: View {
    let item: NSStatusItem
    var setup: (() -> Void)? = nil
    let close: () -> Void
    @LyricState private var visible = true

    var body: some View {
        MenuBarControls(visible: Binding(get: { visible }, set: { item.isVisible = $0 }),
                        systemManaged: IslandMenuBar.usesSystemMenuControls,
                        openSystemSettings: IslandMenuBar.openSystemMenuControls,
                        setup: setup, close: close)
            .onReceive(item.publisher(for: \.isVisible, options: [.initial, .new])) { visible = $0 }
    }
}

struct MenuBarControls: View {
    @Binding var visible: Bool
    let systemManaged: Bool
    let openSystemSettings: () -> Void
    let setup: (() -> Void)?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high)
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                if systemManaged {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Menu bar icon").font(.headline)
                        Text(visible ? "Managed by macOS" : "Hidden in Notcha")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if visible {
                        Button("Open Menu Bar…", action: openSystemSettings)
                            .accessibilityIdentifier("notcha.menuBar.open")
                    } else {
                        Button("Restore Icon") { visible = true }
                            .accessibilityIdentifier("notcha.menuBar.restore")
                    }
                } else {
                    Toggle("Show Notcha in the menu bar", isOn: $visible)
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("notchisland.menuBar")
                }
            }
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            Text(systemManaged
                 ? (visible ? "Open Menu Bar Controls and switch Notcha on or off. Right-click the open island to return here."
                            : "Restore the icon hidden by a previous version. Then use Menu Bar Controls in System Settings to show or hide Notcha.")
                 : "Right-click the open island to get back to Settings or use the full menu.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            HStack {
                if let setup { Button("Set Up Features…", action: setup) }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

final class NotchPanel: NSPanel {
    var keepLyricsKey = false
    override var canBecomeKey: Bool { !keepLyricsKey && alphaValue > 0 }

    // Hide the entire surface, including any in-flight SwiftUI transition.
    // Keep the panel ordered so a top-edge hover needs no window relaunch.
    func setOverlayHidden(_ hidden: Bool) {
        if hidden {
            ignoresMouseEvents = true
            if isKeyWindow { makeFirstResponder(nil); resignKey() }
        }
        let alpha: CGFloat = hidden ? 0 : 1
        if alphaValue != alpha { alphaValue = alpha }
    }

    // Only handle shortcuts owned by the focused text view in this panel.
    func handleEditingKey(_ event: NSEvent, pasteboard: NSPasteboard = .general) -> Bool {
        guard event.window === self || (event.window == nil && isKeyWindow),
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              let editor = firstResponder as? NSTextView else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c" where editor.selectedRange().length > 0:
            if editor is ReplyTextView {
                // Paste reply text without carrying the island's white foreground.
                pasteboard.clearContents()
                return pasteboard.setString((editor.string as NSString).substring(with: editor.selectedRange()), forType: .string)
            }
            editor.copy(nil)
        case "a": editor.selectAll(nil)
        case "v" where editor.isEditable: editor.paste(nil)
        case "x" where editor.isEditable: editor.cut(nil)
        default: return false
        }
        return true
    }
}

// The drag pasteboard outlives a drag. Checkpoint it at press/release,
// keeping idle pointer events off the pasteboard service.
struct FileDragSession {
    private var lastChange: Int
    private var wasPressed = false

    init(change: Int) { lastChange = change }

    mutating func hasFiles(pressed: Bool, began: Bool, targeting: Bool,
                           change: @autoclosure () -> Int, hasFile: @autoclosure () -> Bool) -> Bool {
        defer { wasPressed = pressed }
        if began || (!pressed && wasPressed) { lastChange = change() }
        return pressed && !began && targeting && change() != lastChange && hasFile()
    }
}

enum IslandHover {
    static let delay: TimeInterval = 0.175

    static func inside(_ point: NSPoint, topCenter: NSPoint, width: CGFloat, height: CGFloat) -> Bool {
        NSRect(x: topCenter.x - width / 2 - 8, y: topCenter.y - height - 8,
               width: width + 16, height: height + 10).contains(point)
    }

    case idle
    case waiting(origin: NSPoint, since: TimeInterval)
    case clicked

    mutating func shouldOpen(at point: NSPoint, in target: NSRect, dragTarget: NSRect,
                             event: NSEvent.EventType?, buttons: Int, now: TimeInterval,
                             hasFile: @autoclosure () -> Bool) -> Bool {
        guard dragTarget.contains(point) else {
            self = .idle
            return false
        }
        // A press that starts here is a click, even if the drag pasteboard is stale.
        if event == .leftMouseDown || event == .rightMouseDown || event == .otherMouseDown {
            self = .clicked
        }
        if case .clicked = self {
            if buttons == 0 && !target.contains(point) { self = .idle }
            return false
        }
        // File drags get the full width immediately, even when music is closed.
        if buttons & 1 != 0 && hasFile() { return true }
        guard buttons == 0, target.contains(point) else {
            self = .idle
            return false
        }
        if case let .waiting(origin, since) = self,
           hypot(point.x - origin.x, point.y - origin.y) <= 6 {
            return now >= since + Self.delay
        }
        self = .waiting(origin: point, since: now)
        return false
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: Model
    private let refreshOnOpen: @MainActor (Model) -> Void
    init(model: Model, refreshOnOpen: @escaping @MainActor (Model) -> Void = { $0.readMusic() }) {
        self.model = model
        self.refreshOnOpen = refreshOnOpen
        super.init()
    }
    let activities = IslandActivities()
    private let playbackScroll = PlaybackScroll()
    private let sound = IslandSoundPanel()
    private var collapsedSwipeArea = NSRect.zero
    private var expandedSwipeArea = NSRect.zero
    private var activityButtonArea: (IslandActivity) -> NSRect = { _ in .zero }
    let study = IslandStudy()
    let companions = CompanionCenter()
    let shelf = IslandShelfPanel()
    let camera = IslandCamera()
    let countdown = IslandTimer()
    var panel: NotchPanel!
    private let readiness = IslandReadiness()
    private var launched = false
    private lazy var menuBar = IslandMenuBar()
    let weather = IslandWeather()
    private lazy var guide = InstallGuide(model: model, companions: companions, activities: activities,
                                          weather: weather) { [weak self] page in
        guard let self else { return }
        self.setOpen(true)
        self.model.page = page
    }
    var fullWindow: FullWindow?
    private var closingLyrics = false
    private var presentationObservation: NSKeyValueObservation?
    private var fullScreenState = FullScreenState()
    private var displayRecheck: DispatchWorkItem?
    private var exitRecheck: DispatchWorkItem?
    private var hover = IslandHover.idle
    private var returnUntil: TimeInterval = 0
    var collapsedRect = NSRect.zero
    private var coverPath = Path()
    var dragRect = NSRect.zero
    var idleHoverRect = NSRect.zero
    var pageRect = NSRect.zero

    private var islandScreen: NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? panel?.screen ?? NSScreen.main
    }

    private func layout(on s: NSScreen) -> (Geo, NSRect) {
        let g = Geo.measured(frame: s.frame, top: s.safeAreaInsets.top, left: s.auxiliaryTopLeftArea,
                             right: s.auxiliaryTopRightArea, scale: s.backingScaleFactor)
        coverPath = g.collapsedCover(on: s.frame)

        let top = s.frame.maxY, mid = g.center(on: s.frame)
        // Only the topmost screen point triggers hover. Include maxY itself.
        collapsedRect = NSRect(x: mid - g.cw / 2, y: top - 1, width: g.cw, height: 2)
        dragRect = NSRect(x: mid - g.cw / 2, y: top - g.notchH - 4, width: g.cw, height: g.notchH + 6)
        collapsedSwipeArea = NSRect(x: mid - g.cw / 2, y: top - g.notchH, width: g.cw, height: g.notchH + 1)
        // Vertical adjustments are handled independently by the utility controls.
        let playerHeight = g.oh
        expandedSwipeArea = NSRect(x: mid - g.ow / 2, y: top - playerHeight, width: g.ow, height: playerHeight + 1)
        activityButtonArea = { ActivityLayout($0, in: g).actionRect(at: CGPoint(x: mid, y: top)) }
        let idleWidth = min(g.notchW, 100)
        idleHoverRect = NSRect(x: mid - idleWidth / 2, y: collapsedRect.minY,
                               width: idleWidth, height: collapsedRect.height)
        pageRect = NSRect(x: mid - g.ow / 2 - 8, y: top - g.pageHeight - 8,
                          width: g.ow + 16, height: g.pageHeight + 10)
        let pw = g.ow + 60, ph = g.pageHeight + 24
        return (g, NSRect(x: mid - pw / 2, y: top - ph, width: pw, height: ph))
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard launched else { return }
        if panel == nil { startWhenScreenAvailable(); return }
        fitIslandToScreen()
        displayChanged()
    }

    @objc private func fitIslandToScreen() {
        guard let panel, let s = islandScreen else { return }
        let (g, frame) = layout(on: s)
        if let host = panel.contentView as? NSHostingView<IslandView>, host.rootView.g != g {
            host.rootView.g = g
        }
        panel.setFrame(frame, display: true)
        if let w = fullWindow, let host = w.contentView as? NSHostingView<FullLyricsView> {
            host.rootView.topInset = s.safeAreaInsets.top
            w.setFrame(s.frame, display: true)
        }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        launched = true
        startWhenScreenAvailable()
    }

    // Login can precede the first available display. Set up exactly once when a
    // display appears, even after a headless launch or a clamshell transition.
    private func startWhenScreenAvailable() {
        guard panel == nil, let s = islandScreen else { return }
        let (g, frame) = layout(on: s)
        // One fixed, transparent panel: SwiftUI animates the island inside it.
        panel = NotchPanel(contentRect: frame,
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.level = .mainMenu + 1
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false     // A pinned clipboard stays visible in the destination app.
        panel.ignoresMouseEvents = true      // click-through while collapsed
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        fullScreenState.observe(FullScreenDisplay.isActive(on: s), at: ProcessInfo.processInfo.systemUptime)
        model.otherAppFullScreen = fullScreenState.active
        panel.setOverlayHidden(model.overlayHidden)
        configureStudy()
        study.start()
        panel.contentView = NSHostingView(rootView: IslandView(m: model, study: study, activities: activities, companions: companions,
                                                              g: g, timer: countdown, sound: sound, shelf: shelf, camera: camera, weather: weather))
        panel.orderFrontRegardless()
        observeFullScreen()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(closePrivatePage),
                                                             name: name, object: nil)
        }

        DistributedNotificationCenter.default().addObserver(self, selector: #selector(closePrivatePage),
                                                              name: .init("com.apple.screenIsLocked"), object: nil)
        model.onPageChange = { [weak self] page in
            guard let self else { return }
            self.panel.keepLyricsKey = self.model.fullScreen && page == .home
            if page != .home {
                self.panel.makeKey()
            } else {
                // Back on a wide page can land outside the narrow idle row.
                if self.model.expanded && !self.model.receivingFiles {
                    self.panel.ignoresMouseEvents = false
                    self.returnUntil = ProcessInfo.processInfo.systemUptime + 0.85
                }
                self.panel.makeFirstResponder(nil)
                self.panel.resignKey()
                self.fullWindow?.makeKey()
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if let window = self.fullWindow, event.window === window, self.model.page == .home {
                if event.keyCode == 53, self.model.take != nil {
                    self.model.cancelTaps()
                    return nil
                }
                if event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                   event.charactersIgnoringModifiers?.lowercased() == "t" {
                    if !event.isARepeat { self.model.tapWord(at: Date()) }
                    return nil
                }
            }
            guard self.model.page != .home else { return event }
            if event.window === self.panel && event.keyCode == 53 { self.model.page = .home; return nil }
            return self.panel.handleEditingKey(event) ? nil : event
        }

        model.onFullscreen = { [weak self] in self?.toggleFull() }
        model.onShowTimer = { [weak self] in self?.setOpen(true) }
        model.onClipboardCopy = { [weak self] in
            guard let self else { return }
            if self.model.clipboardPinned {
                self.panel.makeFirstResponder(nil)
                self.panel.resignKey()
            } else { self.setOpen(false) }
        }
        model.onScreenshot = { [weak self] in
            self?.setOpen(false)
            SnapPasteTool.screenshot()
        }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let window = event.window,
                  window === self.panel || window === self.fullWindow else { return event }
            return self.handleSwipe(event) ? nil : event
        }
        // The collapsed island is normally click-through. Observe only the
        // visible notch strip without adding a larger hover or click target.
        NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, !self.model.expanded else { return }
            _ = self.handleSwipe(event)
        }

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] e in self?.update(event: e.type) }
        NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in self?.update(event: e.type); return e }
        // Drag sessions can run their own event loop, so also track the pointer in
        // common modes to make the normally click-through island accept a drop.
        let pointerTimer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(pointerTimer, forMode: .common)

        let menu = menuBar.menu
        menuBar.onSetup = { [weak self] in self?.guide.open() }
        model.onShowSettings = { [weak self] in self?.menuBar.showSettings() }
        model.onShowMenu = { [weak self] in self?.menuBar.showMenu() }
        let fi = NSMenuItem(title: "Full-screen Lyrics", action: #selector(toggleFull), keyEquivalent: "l")
        fi.target = self
        menu.addItem(fi)
        let players = NSMenu(title: "Default Music App")
        for player in MusicPlayer.allCases {
            let item = NSMenuItem(title: player.label, action: #selector(choosePlayer(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = player.rawValue
            item.state = model.defaultPlayer == player ? .on : .off
            players.addItem(item)
        }
        menu.addItem(withTitle: players.title, action: nil, keyEquivalent: "").submenu = players
        let load = menu.addItem(withTitle: "Load LRC for Current Song…", action: #selector(loadLyrics), keyEquivalent: "")
        load.target = self
        companions.start(menu: menu)
        let previews = NSMenuItem(title: "Show Answer Previews", action: #selector(togglePreviews(_:)), keyEquivalent: "")
        previews.target = self
        previews.state = study.previewsEnabled ? .on : .off
        menu.addItem(previews)
        let timing = NSMenu(title: "Preview duration")
        for option in StudyPreviewTiming.allCases {
            let item = timing.addItem(withTitle: option.menuTitle, action: #selector(setPreviewTiming(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = study.timing == option ? .on : .off
        }
        menu.addItem(withTitle: "Preview duration", action: nil, keyEquivalent: "").submenu = timing
        menu.addItem(.separator())
        activities.addMenu(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Notcha", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        activities.start()
        readiness.announce(panel: panel)
        if model.settingUp {
            DispatchQueue.main.async { [weak self] in self?.guide.open() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel == nil { startWhenScreenAvailable() }
        guard panel != nil else { return false }
        if model.settingUp { guide.open() }
        else { menuBar.showSettings() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        for tool in [IslandTool.clipboard, .study, .snapPaste] { tool.stopEmbedded() }
    }

    private func handleSwipe(_ event: NSEvent) -> Bool {
        let window = event.window
        let full = fullWindow != nil && window === fullWindow
        let area = model.expanded ? expandedSwipeArea : collapsedSwipeArea
        let overIsland = area.contains(NSEvent.mouseLocation) && model.page == .home
            && study.page == nil && !model.receivingFiles
            && (model.expanded ? model.showsNowPlaying : !model.hidesIndicators && activities.current == nil && study.preview == nil)
        let canPlay = model.hasTrack && model.musicAppOpen && (full ? !closingLyrics : overIsland)
        let localControls = full ? !closingLyrics : window === panel && model.expanded
            && model.page == .home && study.page == nil && !model.receivingFiles
        let allowed = (canPlay || localControls) && NSEvent.pressedMouseButtons == 0
            && event.modifierFlags.isDisjoint(with: [.control, .option, .command, .shift])
        var region: PlaybackRegion.Marker?
        if allowed, localControls, let window, !window.ignoresMouseEvents,
           event.phase.contains(.began) || event.phase.isEmpty {
            region = PlaybackRegion.Marker.at(event.locationInWindow, in: window)
        }
        let action = playbackScroll.route(model: model, bar: region, canSkip: canPlay && activities.swipesEnabled,
            allowed: allowed, phase: event.phase, momentum: !event.momentumPhase.isEmpty,
            precise: event.hasPreciseScrollingDeltas, inverted: event.isDirectionInvertedFromDevice,
            x: event.scrollingDeltaX, y: event.scrollingDeltaY)
        switch action {
        case .pass: return false
        case .handled: break
        case .seek(let seconds): model.seek(to: seconds)
        case .volume(let points): sound.scroll(by: points)
        case .skip(let direction):
            model.control(direction == .next ? "next track" : "previous track")
            activities.showSwipe(direction)
        }
        return true
    }

    @objc private func closePrivatePage() {
        if model.page.isPrivate { setOpen(false) }
    }

    private func observeFullScreen() {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(fitIslandToScreen),
                                                          name: NSWorkspace.screensDidWakeNotification, object: nil)
        presentationObservation = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.displayChanged() }
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayChanged),
                                                              name: name, object: nil)
        }
        // Some players resize the same window in place without switching Spaces.
        let fallback = Timer(timeInterval: 0.50, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFullScreen() }
        }
        fallback.tolerance = 0.05
        RunLoop.main.add(fallback, forMode: .common)
    }

    @objc private func displayChanged() {
        refreshFullScreen()
        // Window bounds can still be moving during the Space transition.
        displayRecheck?.cancel()
        let check = DispatchWorkItem { [weak self] in self?.refreshFullScreen() }
        displayRecheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: check)
    }

    private func refreshFullScreen() {
        guard panel != nil, let screen = islandScreen else { return }
        fullScreenState.observe(FullScreenDisplay.isActive(on: screen), at: ProcessInfo.processInfo.systemUptime)
        if fullScreenState.confirmingExit {
            if exitRecheck == nil {
                let check = DispatchWorkItem { [weak self] in
                    self?.exitRecheck = nil
                    self?.refreshFullScreen()
                }
                exitRecheck = check
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: check)
            }
        } else {
            exitRecheck?.cancel()
            exitRecheck = nil
        }
        applyFullScreen(fullScreenState.active)
    }

    func applyFullScreen(_ active: Bool) {
        guard let panel, model.otherAppFullScreen != active else { return }
        model.otherAppFullScreen = active
        hover = .idle
        if active && model.expanded {
            setOpen(false)
        } else {
            panel.setOverlayHidden(model.overlayHidden)
            study.refreshPresentation()
        }
    }

    func configureStudy() {
        companions.onStudyConnection = { [weak study] live in study?.connectionChanged(live) }
        study.showControls = { [weak companions] in companions?.showStudy() }
        study.guidance = { [weak companions] in companions?.studyGuidance ?? "Open the controls to check your shortcuts." }
        study.canPreview = { [weak model, weak shelf] in
            guard let model, let shelf else { return false }
            return model.page == .home && !model.receivingFiles && !shelf.isVisible(in: model) && !model.overlayHidden
        }
        study.expandIsland = { [weak self] in
            guard let self else { return }
            self.setOpen(true)
            // A click on the inline row can land below the shorter book.
            self.returnUntil = ProcessInfo.processInfo.systemUptime + 1.2
        }
    }

    @objc func togglePreviews(_ item: NSMenuItem) {
        study.previewsEnabled.toggle()
        item.state = study.previewsEnabled ? .on : .off
    }

    @objc func setPreviewTiming(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String, let choice = StudyPreviewTiming(rawValue: name) else { return }
        study.timing = choice
        item.menu?.items.forEach { $0.state = $0 === item ? .on : .off }
    }

    @objc func choosePlayer(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String, let player = MusicPlayer(rawValue: name) else { return }
        guard player.applicationURL != nil else {
            let alert = NSAlert()
            alert.messageText = "Install " + player.label + " first"
            alert.informativeText = player == .youtube
                ? "Open music.youtube.com in Safari, choose File → Add to Dock, then select YouTube Music again."
                : "Your default music app is still " + model.defaultPlayer.label + "."
            alert.runModal()
            return
        }
        model.defaultPlayer = player
        item.menu?.items.forEach { $0.state = $0 === item ? .on : .off }
        model.refreshMusicAppState()
        model.readMusic()
        if player == .youtube && model.youtubeNeedsAccess { YouTubeMusicApp.requestAccess() }
    }

    @objc func loadLyrics() {
        if model.hasTrack { model.importLyrics() } else { NSSound.beep() }
    }

    @objc func toggleFull() {
        if fullWindow != nil { closeFull(); return }
        guard let s = panel.screen ?? NSScreen.main else { return }
        let w = FullWindow(contentRect: s.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = .popUpMenu
        w.isOpaque = true
        w.backgroundColor = .black
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.onClose = { [weak self] in self?.closeFull() }
        let view = FullLyricsView(m: model, topInset: s.safeAreaInsets.top, activities: activities, sound: sound, onClose: { [weak self] in self?.closeFull() })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        w.contentView = host
        w.alphaValue = 0
        fullWindow = w
        model.fullScreen = true
        model.readMusic()
        setOpen(false)
        panel.keepLyricsKey = true
        panel.level = w.level + 1
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.30
            w.animator().alphaValue = 1
        }
    }

    func closeFull() {
        guard let w = fullWindow, !closingLyrics else { return }
        closingLyrics = true
        playbackScroll.cancel()
        model.cancelTaps()
        setOpen(false)
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.0 : 0.22
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            w.animator().alphaValue = 0
        }
        // Always release the transparent window, even if the fade is interrupted.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            guard self.fullWindow === w else { return }
            w.orderOut(nil)
            self.fullWindow = nil
            self.panel.level = .mainMenu + 1
            self.panel.keepLyricsKey = false
            self.displayChanged()
            self.model.fullScreen = false
            self.panel.setOverlayHidden(self.model.overlayHidden)
            self.study.refreshPresentation()
            self.closingLyrics = false
        }
    }

    private let dragBoard = NSPasteboard(name: .drag)
    private lazy var dragSession = FileDragSession(change: dragBoard.changeCount)

    func update(at p: NSPoint = NSEvent.mouseLocation, event: NSEvent.EventType? = nil,
                buttons: Int = NSEvent.pressedMouseButtons, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if closingLyrics { return }
        // The drag pasteboard retains old file URLs after mouse-up.
        // Only wake the collapsed panel for a new drag. SwiftUI handles
        // actual drop targeting when the panel is already open.
        if buttons & 1 == 0 || event == .leftMouseDown {
            // SwiftUI can remove a drop target without delivering drag exit.
            if model.receivingFiles { model.endFileDrag() }
        }
        let dragging = dragSession.hasFiles(pressed: buttons & 1 != 0, began: event == .leftMouseDown,
            targeting: model.fileDrag || (!model.expanded && dragRect.contains(p)),
            change: dragBoard.changeCount, hasFile: dragBoard.types?.contains(.fileURL) == true)
        if model.fileDrag != dragging { model.fileDrag = dragging }

        let musicAppOpen = model.musicAppOpen
        if !model.expanded {
            // Keep the top edge and drag target active while showing a study answer.
            var overPreview = false
            if !model.overlayHidden, study.preview != nil, !model.receivingFiles {
                let size = model.visiblePreviewSize
                let rect = NSRect(x: collapsedRect.midX - size.width / 2, y: collapsedRect.midY - size.height,
                                  width: size.width, height: size.height)
                overPreview = rect.contains(p)
                study.hoverPreview(overPreview)
            }
            let card = model.hidesIndicators || model.receivingFiles || study.preview != nil ? nil : activities.current
            let overAction = card.map { $0.action != nil && activityButtonArea($0).contains(p) } ?? false
            let overCover = card == nil && study.preview == nil && musicAppOpen && model.hasTrack && !model.hidesIndicators
                && !dragging && coverPath.contains(p)
            let interactive = overCover || overAction || overPreview
            if panel.ignoresMouseEvents == interactive { panel.ignoresMouseEvents = !interactive }
            let target = musicAppOpen || model.hidesIndicators ? collapsedRect : idleHoverRect
            if (!model.overlayHidden && (model.dropOn || model.airDropOn)) || hover.shouldOpen(
                at: p, in: target, dragTarget: dragRect, event: event,
                buttons: buttons, now: now,
                hasFile: dragging
            ) {
                setOpen(true, fromHover: true)
            } else if case .waiting(_, now) = hover {
                // Recheck a new hover at its deadline, even if the mouse stops between polls.
                DispatchQueue.main.asyncAfter(deadline: .now() + IslandHover.delay) { [weak self] in
                    guard let self, case .waiting(_, now) = self.hover else { return }
                    self.update()
                }
            }
        } else {
            // Over a full-screen app every page follows the pointer, including
            // a pinned clipboard or composer. Keep their desktop behavior.
            let insideIsland = IslandHover.inside(p, topCenter: NSPoint(x: collapsedRect.midX, y: collapsedRect.midY),
                                                  width: model.visiblePageWidth, height: model.visiblePageHeight)
            if model.hidesIndicators && !insideIsland {
                setOpen(false)
                return
            }
            if model.page != .home {
                // Keep the composer open while typing. Outside clicks, Escape
                // and Back return to normal hover behavior.
                let inside = pageRect.contains(p) && p.y >= pageRect.maxY - model.visiblePageHeight - 10
                if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
                // Leave the destination application in charge of typing and pasting.
                if model.page == .clipboard && model.clipboardPinned {
                    if !inside && (event == .leftMouseDown || event == .rightMouseDown) {
                        panel.makeFirstResponder(nil)
                        panel.resignKey()
                    }
                    return
                }
                // The system permission dialog receives its own outside click.
                if !inside && (event == .leftMouseDown || event == .rightMouseDown)
                    && !(model.page == .camera && camera.phase == .requesting) { setOpen(false) }
                return
            }
            // Use the same measured size as the SwiftUI panel. This includes
            // multiline answers, activity rows and the file shelf.
            if insideIsland {
                returnUntil = 0
            } else if !pageRect.contains(p) || now >= returnUntil ||
                        event == .leftMouseDown || event == .rightMouseDown {
                setOpen(false)
            }
        }
    }

    func setOpen(_ open: Bool, fromHover: Bool = false) {
        if open && model.overlayHidden && !fromHover { return }
        hover = .idle
        returnUntil = 0
        if !open {
            camera.stop()
            if study.page != nil { study.close() } else { study.hoverPreview(false) }
            model.page = .home
            model.endFileDrag()
        }
        if model.expanded != open { playbackScroll.cancel() }
        model.expanded = open
        panel.setOverlayHidden(model.overlayHidden)
        panel.ignoresMouseEvents = !open
        study.refreshPresentation()
        if open {
            study.hoverPreview(false)
            panel.orderFrontRegardless()
            refreshOnOpen(model)
        }
    }
}

#if ISLAND_CHECKS
MainActor.assumeIsolated { runIslandChecks() }
#else
if CommandLine.arguments == [CommandLine.arguments[0], "--request-setup-quit"],
   let home = ProcessInfo.processInfo.environment["HOME"] {
    MainActor.assumeIsolated { IslandStartup.requestQuitForSetup(home: URL(fileURLWithPath: home)) }
    exit(0)
}
// Check the packaged preferences domain without starting playback or a second panel.
if CommandLine.arguments.contains("--check-preferences") {
    print(MusicPlayer.preferred.rawValue)
    exit(0)
}

MainActor.assumeIsolated { IslandStartup.handleLaunch() }
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate(model: Model()) }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#endif
