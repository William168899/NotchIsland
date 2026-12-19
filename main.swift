// NotchIsland v2: a free "Dynamic Island" for the MacBook notch.
// Build and register the local study reader: bash install.sh
import SwiftUI
import AppKit
import CoreAudio
import AudioToolbox
import IOKit.ps
import UniformTypeIdentifiers

// MARK: - Geometry
struct Geo {
    let notchH: CGFloat
    let notchW: CGFloat
    let side: CGFloat
    let cw: CGFloat   // collapsed width
    let ow: CGFloat   // open width
    let oh: CGFloat   // open height

    var previewWidth: CGFloat { min(ow, max(cw, 348)) }
    var previewHeight: CGFloat { notchH + 70 }
}

// MARK: - Helpers
func averageColor(_ img: NSImage) -> Color {
    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .gray }
    var px = [UInt8](repeating: 0, count: 4)
    guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .gray }
    ctx.interpolationQuality = .medium
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return Color(red: Double(px[0]) / 255, green: Double(px[1]) / 255, blue: Double(px[2]) / 255)
}

func fmt(_ s: Int) -> String { String(format: "%d:%02d", max(s, 0) / 60, max(s, 0) % 60) }

func musicPlayerIsOpen() -> Bool {
    ["com.spotify.client", "com.apple.Music"].contains {
        !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
    }
}

// MARK: - Model
struct LyricLine { let time: Double; let text: String }

struct Track {
    var app: String, title: String, artist: String
    var playing: Bool
    var pos: Double, dur: Double
    var key: String
    var artFetched = false
    var art: NSImage?
}

final class Model: ObservableObject {
    @Published var expanded = false
    @Published var title = ""
    @Published var artist = ""
    @Published var playing = false
    @Published var pos: Double = 0
    @Published var dur: Double = 0
    @Published var scrubProgress: Double?
    @Published var art: NSImage?
    @Published var tint: Color = .gray
    @Published var battery = 0
    @Published var charging = false
    @Published var now = Date()
    @Published var shelf: [URL] = []
    @Published var dropOn = false
    @Published var fullScreen = false
    @Published var musicAppOpen = musicPlayerIsOpen()
    var onFullscreen: (() -> Void)?
    @Published var lyrics: [LyricLine] = []
    @Published var lyricsStatus = ""
    private var lyricsKey = ""
    private var posStamp = Date()

    var hasTrack: Bool { !title.isEmpty }
    private var activeApp = ""
    private var ticks = 0
    private var busy = false
    private var lastKey = ""                       // touched only on `queue`
    private let queue = DispatchQueue(label: "notchisland.music")

    init() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        readBattery()
        readMusic()
        // The player keeps running independently while the screen is locked. Refresh
        // immediately when the session or display returns instead of showing stale art.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let id = app.bundleIdentifier,
                      id == "com.spotify.client" || id == "com.apple.Music" else { return }
                guard let self = self else { return }
                self.refreshMusicAppState()
                self.readMusic()
            }
        }
        for name in [NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.didWakeNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.readMusic()
            }
        }
    }

    func tick() {
        ticks += 1
        now = Date()
        refreshMusicAppState()
        readBattery()
        if expanded || fullScreen || ticks % 3 == 0 { readMusic() }
    }

    func refreshMusicAppState() {
        let open = musicPlayerIsOpen()
        if musicAppOpen != open { musicAppOpen = open }
    }

    func readBattery() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let d = IOPSGetPowerSourceDescription(info, first)?.takeUnretainedValue() as? [String: Any]
        else { return }
        battery = d[kIOPSCurrentCapacityKey] as? Int ?? 0
        charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
    }

    // Music runs on a background queue so animations never stutter.
    func readMusic() {
        if busy { return }
        busy = true
        queue.async { [weak self] in
            guard let self = self else { return }
            let t = self.fetchTrack()
            DispatchQueue.main.async { self.apply(t); self.busy = false }
        }
    }

    private func fetchTrack() -> Track? {
        let apps = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music")]
        var candidates: [(track: Track, artworkURL: String)] = []
        for (name, bid) in apps where !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty {
            let script: String
            if name == "Spotify" {
                script = """
                tell application "Spotify"
                set t to current track
                set d to (ASCII character 31)
                return (name of t) & d & (artist of t) & d & (player state as string) & d & ((player position * 100) as integer) & d & ((duration of t / 1000) as integer) & d & (artwork url of t)
                end tell
                """
            } else {
                script = """
                tell application "Music"
                set t to current track
                set d to (ASCII character 31)
                return (name of t) & d & (artist of t) & d & (player state as string) & d & ((player position * 100) as integer) & d & ((duration of t) as integer)
                end tell
                """
            }
            var err: NSDictionary?
            guard let out = NSAppleScript(source: script)?.executeAndReturnError(&err).stringValue else { continue }
            let p = out.components(separatedBy: "\u{1F}")
            guard p.count >= 5 else { continue }
            let t = Track(app: name, title: p[0], artist: p[1], playing: p[2] == "playing",
                          pos: (Double(p[3]) ?? 0) / 100, dur: Double(p[4]) ?? 0, key: "\(name)|\(p[0])|\(p[1])")
            candidates.append((t, p.count > 5 ? p[5] : ""))
        }
        // Prefer a playing app to a paused app, then keep the previous selection
        // when all players are paused so artwork and controls do not jump around.
        guard let selected = candidates.first(where: { $0.track.playing && $0.track.key == lastKey })
                ?? candidates.first(where: { $0.track.playing })
                ?? candidates.first(where: { $0.track.key == lastKey })
                ?? candidates.first else {
            lastKey = ""
            return nil
        }
        var t = selected.track
        if t.key != lastKey {
            lastKey = t.key
            t.artFetched = true
            t.art = t.app == "Spotify" ? urlArt(selected.artworkURL) : musicArt()
        }
        return t
    }

    private func urlArt(_ s: String) -> NSImage? {
        guard let u = URL(string: s), let data = try? Data(contentsOf: u) else { return nil }
        return NSImage(data: data)
    }

    private func musicArt() -> NSImage? {
        var err: NSDictionary?
        let d = NSAppleScript(source: "tell application \"Music\" to return data of artwork 1 of current track")?
            .executeAndReturnError(&err)
        if let data = d?.data, !data.isEmpty { return NSImage(data: data) }
        return nil
    }

    private func apply(_ t: Track?) {
        guard let t = t else {
            title = ""; artist = ""; playing = false; pos = 0; dur = 0; art = nil; activeApp = ""
            lyrics = []; lyricsStatus = ""; lyricsKey = ""
            return
        }
        title = t.title; artist = t.artist; playing = t.playing
        pos = t.pos; dur = t.dur; activeApp = t.app
        posStamp = Date()
        if t.key != lyricsKey {
            lyricsKey = t.key
            lyrics = []
            fetchLyrics(title: t.title, artist: t.artist, dur: t.dur, key: t.key)
        }
        if t.artFetched {
            art = t.art
            tint = t.art.map(averageColor) ?? .gray
        }
    }

    // Lyrics come from LRCLIB (free community database, no account needed).
    private func fetchLyrics(title: String, artist: String, dur: Double, key: String) {
        lyricsStatus = "Searching lyrics…"
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [URLQueryItem(name: "q", value: "\(artist) \(title)")]
        guard let url = c.url else { return }
        var req = URLRequest(url: url)
        req.setValue("NotchIsland/2.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10
        URLSession.shared.dataTask(with: req) { data, _, _ in
            var lines: [LyricLine] = []
            if let data = data,
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                func gap(_ d: [String: Any]) -> Double { abs((d["duration"] as? Double ?? 0) - dur) }
                let synced = arr.filter { ($0["syncedLyrics"] as? String)?.isEmpty == false }
                let best = synced.min(by: { gap($0) < gap($1) })
                if let s = best?["syncedLyrics"] as? String { lines = Model.parseLRC(s) }
            }
            DispatchQueue.main.async {
                guard self.lyricsKey == key else { return }
                self.lyrics = lines
                self.lyricsStatus = lines.isEmpty ? "No synced lyrics found" : ""
            }
        }.resume()
    }

    static func parseLRC(_ s: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in s.components(separatedBy: "\n") {
            guard raw.hasPrefix("["), let close = raw.firstIndex(of: "]") else { continue }
            let ts = raw[raw.index(after: raw.startIndex)..<close].split(separator: ":")
            guard ts.count == 2, let mm = Double(ts[0]), let ss = Double(ts[1]) else { continue }
            let text = raw[raw.index(after: close)...].trimmingCharacters(in: .whitespaces)
            out.append(LyricLine(time: mm * 60 + ss, text: text))
        }
        return out.sorted { $0.time < $1.time }
    }

    func livePos(at date: Date) -> Double {
        playing ? min(dur, pos + date.timeIntervalSince(posStamp)) : pos
    }

    func seek(to seconds: Double) {
        guard dur > 0, !activeApp.isEmpty else { return }
        let target = max(0, min(seconds, dur))
        let app = activeApp
        pos = target
        posStamp = Date()

        queue.async {
            var err: NSDictionary?
            let position = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), target)
            NSAppleScript(source: "tell application \"\(app)\" to set player position to \(position)")?
                .executeAndReturnError(&err)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.readMusic() }
    }

    // 0...1: how much of the current line has been "sung" (estimated from line length).
    func lineProgress(at date: Date, idx: Int) -> Double {
        guard idx >= 0, idx < lyrics.count else { return 0 }
        let t = livePos(at: date) + 0.2
        let start = lyrics[idx].time
        let nextT = idx + 1 < lyrics.count ? lyrics[idx + 1].time : start + 5
        let want = max(1.0, Double(lyrics[idx].text.count) * 0.085)
        let span = max(0.3, min(nextT - start - 0.1, want))
        return max(0, min(1, (t - start) / span))
    }

    func lineIndex(at date: Date) -> Int {
        let p = livePos(at: date) + 0.2
        return lyrics.lastIndex(where: { $0.time <= p }) ?? -1
    }

    func control(_ cmd: String) {
        guard !activeApp.isEmpty else { return }
        let app = activeApp
        queue.async {
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"\(app)\" to \(cmd)")?.executeAndReturnError(&err)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.readMusic() }
    }

    func addFiles(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url = url else { return }
                DispatchQueue.main.async {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                        if !self.shelf.contains(url) { self.shelf.append(url) }
                    }
                }
            }
        }
        return true
    }
}

// MARK: - Small views
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.78 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

struct SeekBar: View {
    @ObservedObject var model: Model
    var height: CGFloat = 4

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: !model.playing && model.scrubProgress == nil)) { timeline in
            GeometryReader { geo in
                let actual = model.dur > 0 ? model.livePos(at: timeline.date) / model.dur : 0
                let fraction = CGFloat(max(0, min(1, model.scrubProgress ?? actual)))
                let knob = height + 5

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: height)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: geo.size.width * fraction, height: height)
                    Circle()
                        .fill(Color.white)
                        .frame(width: knob, height: knob)
                        .offset(x: max(0, min(geo.size.width - knob,
                                             geo.size.width * fraction - knob / 2)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard model.dur > 0, geo.size.width > 0 else { return }
                            model.scrubProgress = Double(max(0, min(1, value.location.x / geo.size.width)))
                        }
                        .onEnded { value in
                            guard model.dur > 0, geo.size.width > 0 else {
                                model.scrubProgress = nil
                                return
                            }
                            let fraction = Double(max(0, min(1, value.location.x / geo.size.width)))
                            model.seek(to: fraction * model.dur)
                            model.scrubProgress = nil
                        }
                )
            }
        }
        .frame(height: height + 8)
        .accessibilityLabel("Song position")
    }
}

struct EQ: View {
    var active: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(Color.green)
                        .frame(width: 2.5, height: active ? 4 + 11 * abs(sin(t * 4.2 + Double(i) * 1.3)) : 4)
                }
            }
            .frame(height: 16)
        }
    }
}

// Faded line that fills with white from left to right as it is sung.
struct KaraokeText: View {
    let text: String
    let progress: Double
    var size: CGFloat = 17
    var minScale: CGFloat = 0.65
    private var font: Font { .system(size: size, weight: .bold) }

    var body: some View {
        let soft = 0.18
        let edge = progress * (1 + soft)
        let lo = max(0, min(1, edge - soft))
        let hi = max(0, min(1, edge))
        Text(text).font(font).lineLimit(1).minimumScaleFactor(minScale)
            .foregroundColor(.white.opacity(0.28))
            .overlay(
                Text(text).font(font).lineLimit(1).minimumScaleFactor(minScale)
                    .foregroundColor(.white)
                    .mask(LinearGradient(stops: [
                        .init(color: .white, location: 0),
                        .init(color: .white, location: lo),
                        .init(color: .clear, location: hi),
                        .init(color: .clear, location: 1)
                    ], startPoint: .leading, endPoint: .trailing))
                    .shadow(color: .white.opacity(0.35), radius: 5)
            )
    }
}

struct LyricsView: View {
    @ObservedObject var m: Model
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            let idx = m.lineIndex(at: tl.date)
            let has = !m.lyrics.isEmpty
            let curRaw = idx >= 0 ? m.lyrics[idx].text : ""
            let cur = has ? (curRaw.isEmpty ? "♪" : curRaw) : (m.hasTrack ? m.lyricsStatus : "")
            let nextIdx = idx + 1
            let next = (has && nextIdx < m.lyrics.count) ? m.lyrics[nextIdx].text : ""
            ZStack {
                VStack(spacing: 3) {
                    if has && idx >= 0 {
                        Button { m.seek(to: m.lyrics[idx].time) } label: {
                            KaraokeText(text: cur, progress: m.lineProgress(at: tl.date, idx: idx))
                        }
                        .buttonStyle(.plain)
                        .help("Play from this lyric")
                    } else {
                        Text(cur).font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.4))
                    }
                    if has && nextIdx < m.lyrics.count {
                        Button { m.seek(to: m.lyrics[nextIdx].time) } label: {
                            Text(next.isEmpty ? "♪" : next)
                                .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                .foregroundColor(.white.opacity(0.4))
                        }
                        .buttonStyle(.plain)
                        .help("Play from this lyric")
                    }
                }
                .id(idx)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity)
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: idx)
        }
        .frame(height: 42)
        .clipped()
    }
}

// Captures wheel and trackpad scrolling over a compact duration field.
struct TimerScrollInput: NSViewRepresentable {
    var onStep: (Int) -> Void

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) { view.onStep = onStep }

    final class WheelView: NSView {
        var onStep: ((Int) -> Void)?
        private var accumulated: CGFloat = 0

        override func scrollWheel(with event: NSEvent) {
            // Ignore trackpad inertia so the selected time stops when the fingers stop.
            guard event.momentumPhase.isEmpty else { return }
            if event.phase == .began { accumulated = 0 }
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY
            let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 6 : 1
            accumulated += delta
            let steps = max(-10, min(10, Int(accumulated / threshold)))
            if steps != 0 {
                accumulated -= CGFloat(steps) * threshold
                onStep?(steps)
            }
            if event.phase == .ended || event.phase == .cancelled { accumulated = 0 }
        }

        override func isAccessibilityElement() -> Bool { false }
    }
}

// Each countdown has its own deadline so several timers stay accurate across sleep.
struct IslandCountdown: Identifiable {
    let id = UUID()
    var label: String
    var remaining: Int
    var deadline: Date?
    var completed = false
    var running: Bool { deadline != nil }
}

final class IslandTimer: ObservableObject {
    @Published private(set) var timers: [IslandCountdown] = []
    @Published private(set) var selected = 0
    @Published var hovered = false
    @Published var pinned = false
    @Published var adding = true
    @Published var customMinutes = 1
    @Published var customSeconds = 0
    private var ticker: Timer?

    // A finished timer takes priority in the collapsed island until dismissed.
    var displayTimer: IslandCountdown? { timers.first(where: { $0.completed }) ?? current }
    var current: IslandCountdown? { timers.indices.contains(selected) ? timers[selected] : nil }
    var remaining: Int { displayTimer?.remaining ?? 0 }
    var running: Bool { current?.running ?? false }
    var completed: Bool { timers.contains { $0.completed } }

    init() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func start(seconds: Int, label: String = "Timer") {
        guard seconds > 0 else { return }
        timers.append(IslandCountdown(label: label, remaining: seconds,
                                     deadline: Date().addingTimeInterval(Double(seconds))))
        selected = timers.count - 1
        adding = false
        resetDuration()
    }

    func resetDuration() {
        customMinutes = 1
        customSeconds = 0
    }

    func toggle() {
        guard timers.indices.contains(selected), !timers[selected].completed else { return }
        update()
        guard timers.indices.contains(selected), timers[selected].remaining > 0 else { return }
        if timers[selected].running {
            timers[selected].deadline = nil
        } else {
            timers[selected].deadline = Date().addingTimeInterval(Double(timers[selected].remaining))
        }
    }

    func removeCurrent() {
        guard timers.indices.contains(selected) else { return }
        timers.remove(at: selected)
        selected = max(0, min(selected, timers.count - 1))
        if timers.isEmpty { adding = true; resetDuration() }
    }

    func select(_ delta: Int) {
        guard !timers.isEmpty else { return }
        selected = (selected + delta + timers.count) % timers.count
    }

    private func update() {
        var finished = false
        for index in timers.indices {
            guard let deadline = timers[index].deadline else { continue }
            let remaining = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
            if timers[index].remaining != remaining { timers[index].remaining = remaining }
            if remaining == 0 {
                timers[index].deadline = nil
                timers[index].completed = true
                selected = index
                adding = false
                finished = true
            }
        }
        if finished { NSSound.beep() }
    }
}

// Use the current output device so the controls work independently of the music app.
func adjustSystemVolume(_ command: String) {
    var device = AudioDeviceID(0)
    var deviceSize = UInt32(MemoryLayout<AudioDeviceID>.size)
    var defaultOutput = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                   mScope: kAudioObjectPropertyScopeGlobal,
                                                   mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultOutput, 0, nil,
                                     &deviceSize, &device) == noErr else { return }
    var property = AudioObjectPropertyAddress(
        mSelector: command == "mute" ? kAudioDevicePropertyMute : kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    if command == "mute" {
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &muted) == noErr else { return }
        muted = muted == 0 ? 1 : 0
        AudioObjectSetPropertyData(device, &property, 0, nil, size, &muted)
    } else {
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &volume) == noErr else { return }
        volume = max(0, min(1, volume + (command == "up" ? 0.1 : -0.1)))
        AudioObjectSetPropertyData(device, &property, 0, nil, size, &volume)
    }
}

final class IslandSoundPanel: ObservableObject {
    @Published var hovered = false
    @Published var pinned = false
}

// The system's selected Bluetooth audio output is a reliable, public indication
// of a connected headset. IOPS may expose a matching accessory battery, but
// many Bluetooth devices (including some AirPods) do not publish one there.
final class HeadphoneMonitor: ObservableObject {
    @Published private(set) var name: String?
    @Published private(set) var battery: Int?
    private var timer: Timer?

    init() {
        refresh()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refresh() {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { name = nil; battery = nil; return }

        address.mSelector = kAudioDevicePropertyTransportType
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr,
              transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE else {
            name = nil; battery = nil; return
        }
        address.mSelector = kAudioObjectPropertyName
        var outputName: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &outputName) == noErr,
              let outputName = outputName else {
            name = nil; battery = nil; return
        }
        let selected = outputName.takeRetainedValue() as String
        name = selected
        battery = matchingBattery(for: selected)
    }

    private func matchingBattery(for name: String) -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let properties = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let sourceName = properties[kIOPSNameKey] as? String,
                  sourceName.caseInsensitiveCompare(name) == .orderedSame,
                  let current = properties[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = properties[kIOPSMaxCapacityKey] as? Int,
                  maximum > 0, current >= 0, current <= maximum else { continue }
            return Int((Double(current) / Double(maximum) * 100).rounded())
        }
        return nil
    }
}

final class IslandShelfPanel: ObservableObject {
    @Published var hoverOpen = false
    @Published var iconHovered = false
    @Published var rowHovered = false
    @Published var pinned = false
}

// MARK: - Island
struct IslandView: View {
    @ObservedObject var m: Model
    @ObservedObject var study: IslandStudy
    let g: Geo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ns
    @StateObject private var timer = IslandTimer()
    @StateObject private var sound = IslandSoundPanel()
    @StateObject private var shelf = IslandShelfPanel()

    private var shelfVisible: Bool {
        m.dropOn || (!m.shelf.isEmpty && (shelf.hoverOpen || shelf.pinned))
    }
    @StateObject private var headphones = HeadphoneMonitor()

    private var controlsExpanded: Bool { timer.hovered || timer.pinned || sound.hovered || sound.pinned }
    private var expandedWidth: CGFloat { m.musicAppOpen ? g.ow : min(g.ow, 360) }
    private var expandedHeight: CGFloat {
        if study.page != nil { return g.oh }
        return (m.musicAppOpen ? g.oh : g.notchH + 42) + (shelfVisible ? 40 : 0)
    }

    private let openSpring = Animation.spring(response: 0.46, dampingFraction: 0.7)
    private let closeSpring = Animation.spring(response: 0.38, dampingFraction: 0.88)

    private var preview: StudyPreview? {
        m.expanded || m.dropOn || m.fullScreen ? nil : study.preview
    }
    private var islandWidth: CGFloat { m.expanded ? expandedWidth : preview != nil ? g.previewWidth : g.cw }
    private var islandHeight: CGFloat { m.expanded ? expandedHeight : preview != nil ? g.previewHeight : g.notchH }
    private var cornerRadius: CGFloat { m.expanded ? 32 : preview != nil ? 26 : 12 }
    private var previewAnimation: Animation? {
        if reduceMotion || !study.available { return nil }
        return preview == nil ? .easeInOut(duration: 0.23).delay(0.04) : .spring(response: 0.44, dampingFraction: 0.82)
    }
    private var previewTransition: AnyTransition {
        guard study.available else { return .identity }
        if reduceMotion { return .opacity.animation(.easeOut(duration: 0.15)) }
        let slide = AnyTransition.opacity.combined(with: .offset(y: -12))
        return .asymmetric(insertion: slide.animation(.easeOut(duration: 0.22).delay(0.075)),
                           removal: slide.animation(.easeOut(duration: 0.16)))
    }

    var body: some View {
        ZStack(alignment: .top) {
            if m.expanded || preview != nil { Color.black.zIndex(-2) }
            if m.expanded && study.page != nil {
                LinearGradient(colors: [Color(red: 0.045, green: 0.14, blue: 0.115), .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .zIndex(-1)
                    .transition(.opacity)
            } else if preview != nil {
                RadialGradient(colors: [Color(red: 0.05, green: 0.18, blue: 0.15), .black],
                               center: .bottomLeading, startRadius: 0, endRadius: 240)
                    .zIndex(-1)
                    .transition(.opacity)
            } else if m.expanded && m.musicAppOpen && m.art != nil {
                LinearGradient(colors: [m.tint.opacity(0.5), .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .zIndex(-1)
                    .transition(.opacity)
            }
            if m.expanded {
                expandedBody.transition(.opacity.combined(with: .scale(scale: 0.88, anchor: .top)))
            } else {
                collapsedBody.transition(.opacity)
                if let preview {
                    StudyPreviewRow(preview: preview, open: study.openPreview, dismiss: study.close)
                        .frame(width: g.previewWidth, height: g.previewHeight - g.notchH)
                        .padding(.top, g.notchH)
                        .id(preview.id)
                        .transition(previewTransition)
                        .zIndex(1)
                }
            }
        }
        .frame(width: islandWidth, height: islandHeight, alignment: .top)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: cornerRadius,
                                          bottomTrailingRadius: cornerRadius,
                                          style: .continuous))
        .shadow(color: .black.opacity(m.expanded ? 0.5 : preview != nil ? 0.34 : 0), radius: 14, y: 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : m.expanded ? openSpring : closeSpring, value: m.expanded)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.17), value: study.page != nil)
        .animation(previewAnimation, value: preview?.id)
        .animation(.easeInOut(duration: 0.35), value: m.title)
        .animation(.easeInOut(duration: 0.35), value: m.art == nil)
        // The island itself is the drop target; an empty shelf has no visible UI.
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL], isTargeted: $m.dropOn) { providers in
            for provider in providers {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let value = item as? URL {
                        url = value
                    } else if let value = item as? NSURL {
                        url = value as URL
                    } else if let value = item as? String {
                        url = URL(string: value)
                    } else {
                        url = nil
                    }
                    guard let file = url, file.isFileURL else { return }
                    DispatchQueue.main.async {
                        if !m.shelf.contains(file) { m.shelf.append(file) }
                    }
                }
            }
            return !providers.isEmpty
        }
        .onChange(of: m.dropOn) { _, dropping in
            if dropping { study.close() }
        }
        .onChange(of: m.expanded) { _, expanded in
            if !expanded {
                timer.hovered = false
                timer.pinned = false
                timer.resetDuration()
                sound.hovered = false
                sound.pinned = false
                shelf.hoverOpen = false
                shelf.pinned = false
                shelf.iconHovered = false
                shelf.rowHovered = false
            }
        }
        .contextMenu { Button("Quit NotchIsland") { NSApp.terminate(nil) } }
    }

    // Album art, shared between collapsed and expanded states (it flies between them).
    func artView(size: CGFloat, radius: CGFloat) -> some View {
        Group {
            if let a = m.art {
                Image(nsImage: a).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.12)
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundColor(.gray)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .matchedGeometryEffect(id: "art", in: ns)
    }

    var collapsedBody: some View {
        HStack(spacing: 0) {
            if m.musicAppOpen && m.hasTrack {
                artView(size: 30, radius: 8)
                    .frame(width: g.side, height: g.notchH)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            } else if timer.remaining > 0 || timer.completed {
                Image(systemName: timer.completed ? "timer.circle.fill" : "timer")
                    .symbolEffect(.pulse, options: .repeating, isActive: timer.completed)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(timer.completed ? .orange : .white)
                    .frame(width: g.side, height: g.notchH)
            } else if preview != nil {
                HStack(spacing: 3) {
                    if m.charging { Image(systemName: "bolt.fill") }
                    Text("\(m.battery)%")
                }
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundColor(m.charging ? .green : .white.opacity(0.68))
                .frame(width: g.side, height: g.notchH)
            } else {
                Color.clear.frame(width: g.side, height: g.notchH)
            }

            Color.clear.frame(width: g.notchW, height: g.notchH)

            if m.musicAppOpen && m.hasTrack {
                HStack(spacing: 5) {
                    if m.playing {
                        EQ(active: true)
                    } else {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 10, weight: .bold))
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(timer.completed ? "Done" : timer.remaining > 0 ? fmt(timer.remaining) : fmt(Int(max(m.dur - m.livePos(at: timeline.date), 0))))
                            .foregroundColor(timer.completed ? .orange : .white)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .foregroundColor(.white)
                .frame(width: g.side, height: g.notchH)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            } else if timer.remaining > 0 || timer.completed {
                Text(timer.completed ? "Done" : fmt(timer.remaining))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(timer.completed ? .orange : .white)
                    .frame(width: g.side, height: g.notchH)
            } else if preview != nil {
                Text(m.now, style: .time)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(width: g.side, height: g.notchH)
            } else {
                Color.clear.frame(width: g.side, height: g.notchH)
            }
        }
        .frame(width: g.cw, height: g.notchH)
        .animation(.spring(response: 0.35, dampingFraction: 0.78), value: m.hasTrack)
        .animation(.spring(response: 0.35, dampingFraction: 0.78), value: m.musicAppOpen)
        .animation(.easeInOut(duration: 0.2), value: m.playing)
    }

    var expandedBody: some View {
        VStack(spacing: 0) {
            // Top strip: left and right of the physical notch
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: m.charging ? "bolt.fill" : "battery.75percent")
                    Text("\(m.battery)%")
                }
                .foregroundColor(m.charging ? .green : .white.opacity(0.7))
                if m.musicAppOpen, let name = headphones.name {
                    HStack(spacing: 4) {
                        Image(systemName: "headphones")
                        if let level = headphones.battery { Text("\(level)%") }
                    }
                    .foregroundColor(.white.opacity(0.75))
                    .help("Bluetooth audio output: \(name)" + (headphones.battery == nil ? " (battery unavailable)" : ""))
                    .accessibilityLabel("Bluetooth audio output: \(name)" + (headphones.battery.map { ", battery \($0) percent" } ?? ", battery unavailable"))
                }
                Spacer()
                HStack(spacing: 12) {
                    if m.musicAppOpen {
                        Button { m.onFullscreen?() } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }
                        .buttonStyle(PressStyle()).foregroundColor(.white.opacity(0.8))
                    }
                    Text(m.now, style: .time).monospacedDigit().foregroundColor(.white.opacity(0.9))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, m.musicAppOpen ? 28 : 16)
            .frame(height: g.notchH)

            if let page = study.page {
                IslandStudyView(page: page, open: study.openApplication, refresh: study.open, close: study.close)
                    .transition(.opacity)
            } else if m.musicAppOpen {
                musicBody
            } else {
                idleBody
            }
            if shelfVisible && study.page == nil {
                shelfRow.padding(.horizontal, 28).padding(.top, 6)
                    .onHover { shelf.rowHovered = $0; updateShelfHover($0) }
            }
            Spacer(minLength: 0)
        }
        .foregroundColor(.white)
        .frame(width: expandedWidth, height: expandedHeight, alignment: .top)
    }

    var musicBody: some View {
        VStack(spacing: 0) {
            // Now playing: art | (title + controls) over progress
            HStack(alignment: .top, spacing: 16) {
                artView(size: 88, radius: 16).shadow(color: .black.opacity(0.45), radius: 10, y: 5)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m.hasTrack ? m.title : "Nothing playing")
                                .font(.system(size: 16, weight: .bold)).lineLimit(1)
                            Text(m.artist.isEmpty ? "Open Spotify or Music" : m.artist)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.55)).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        controls
                    }
                    Spacer(minLength: 0)
                    progress
                }
                .frame(height: 88)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)

            LyricsView(m: m).padding(.horizontal, 28).padding(.top, 12)
            utilityRow.padding(.horizontal, 28).padding(.top, 8)
        }
    }

    // The utility row remains the same size as its controls change.
    var idleBody: some View {
        utilityRow
            .padding(.horizontal, 20)
            .padding(.top, 3)
    }

    // The controls replace the middle of the row, keeping the island's size
    // and the two entry icons fixed while the pointer moves between them.
    var utilityRow: some View {
        HStack(spacing: 8) {
            Button {
                timer.pinned.toggle()
                sound.pinned = false
                sound.hovered = false
            } label: {
                Image(systemName: timer.completed ? "timer.circle.fill" : "timer")
                    .symbolEffect(.pulse, options: .repeating, isActive: timer.completed)
                    .foregroundColor(timer.completed ? .orange : .white.opacity(timer.timers.isEmpty ? 0.65 : 1))
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .help("Timer controls")
            .accessibilityLabel("Timer controls")
            .onHover { inside in
                if inside {
                    timer.hovered = true
                    sound.hovered = false
                    sound.pinned = false
                }
            }

            Group {
                if timer.hovered || timer.pinned {
                    timerControls
                } else if sound.hovered || sound.pinned {
                    soundControls
                } else {
                    HStack(spacing: 14) {
                        if study.available {
                            StudyBook(open: study.open)
                        }
                        if !m.shelf.isEmpty {
                            Button { shelf.pinned.toggle() } label: {
                                Image(systemName: "tray.full")
                                    .frame(width: 24, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .help("Show saved files")
                            .accessibilityLabel("Show saved files")
                            .onHover { shelf.iconHovered = $0; updateShelfHover($0) }
                        }
                        if !m.musicAppOpen, let name = headphones.name {
                            HStack(spacing: 4) {
                                Image(systemName: "headphones")
                                if let level = headphones.battery { Text("\(level)%") }
                            }
                            .foregroundColor(.white.opacity(0.7))
                            .help("Bluetooth audio output: \(name)" + (headphones.battery == nil ? " (battery unavailable)" : ""))
                            .accessibilityLabel("Bluetooth audio output: \(name)" + (headphones.battery.map { ", battery \($0) percent" } ?? ", battery unavailable"))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .transition(.opacity)

            Button {
                sound.pinned.toggle()
                timer.pinned = false
                timer.hovered = false
            } label: {
                Image(systemName: "speaker.wave.2")
                    .foregroundColor(.white.opacity(0.65))
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .help("Sound controls")
            .accessibilityLabel("Sound controls")
            .onHover { inside in
                if inside {
                    sound.hovered = true
                    timer.hovered = false
                    timer.pinned = false
                }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .buttonStyle(PressStyle())
        .frame(height: 28)
        .contentShape(Rectangle())
        .onHover { inside in
            if !inside {
                timer.hovered = false
                sound.hovered = false
            }
        }
        .onChange(of: timer.hovered || timer.pinned) { _, isOpen in
            if !isOpen { timer.resetDuration() }
        }
        .animation(.easeInOut(duration: 0.12), value: timer.hovered || timer.pinned)
        .animation(.easeInOut(duration: 0.12), value: sound.hovered || sound.pinned)
    }

    private func updateShelfHover(_ inside: Bool) {
        if inside {
            shelf.hoverOpen = true
        } else {
            // Give the pointer time to travel from the tray button to the row.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if !shelf.iconHovered && !shelf.rowHovered { shelf.hoverOpen = false }
            }
        }
    }

    var soundControls: some View {
        HStack(spacing: 18) {
            Button { adjustSystemVolume("down") } label: { Image(systemName: "speaker.minus") }
                .help("Lower system volume")
                .accessibilityLabel("Lower system volume")
            Button { adjustSystemVolume("mute") } label: { Image(systemName: "speaker.slash") }
                .help("Toggle system mute")
                .accessibilityLabel("Toggle system mute")
            Button { adjustSystemVolume("up") } label: { Image(systemName: "speaker.plus") }
                .help("Raise system volume")
                .accessibilityLabel("Raise system volume")
        }
    }

    private func timerWheel(value: Int, unit: String, upperBound: Int,
                            change: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(.white.opacity(0.5))
            Text("\(value)").monospacedDigit()
            Text(unit).foregroundColor(.white.opacity(0.55))
        }
        .frame(width: unit == "min" ? 68 : 58, height: 26)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
        .overlay(TimerScrollInput(onStep: change))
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
                Button { timer.start(seconds: timer.customMinutes * 60 + timer.customSeconds) } label: { Image(systemName: "play.fill") }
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
                    .monospacedDigit().foregroundColor(current.completed ? .orange : .white)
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
                Text(fmt(Int(m.livePos(at: timeline.date))))
                    .font(.system(size: 10).monospacedDigit())
            }
            SeekBar(model: m, height: 4)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(fmt(Int(max(m.dur - m.livePos(at: timeline.date), 0))))
                    .font(.system(size: 10).monospacedDigit())
            }
        }
        .foregroundColor(.white.opacity(0.7))
    }

    var controls: some View {
        HStack(spacing: 18) {
            Button { m.control("previous track") } label: { Image(systemName: "backward.fill") }
            Button { m.control("playpause") } label: {
                Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 20))
                    .id(m.playing)
                    .transition(.scale.combined(with: .opacity))
            }
            Button { m.control("next track") } label: { Image(systemName: "forward.fill") }
        }
        .buttonStyle(PressStyle())
        .font(.system(size: 16))
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: m.playing)
    }

    var shelfRow: some View {
        HStack(spacing: 8) {
            if m.shelf.isEmpty {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 11))
                Text(m.dropOn ? "Release to add" : "Drop files here").font(.system(size: 11))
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
                                .background(Color.white.opacity(0.15))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PressStyle())
                            .onDrag { NSItemProvider(object: u as NSURL) }
                            .help("Click to open, drag to another app, or right-click to remove")
                            .contextMenu { Button("Remove") { m.shelf.removeAll { $0 == u } } }
                            .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
                Button("Clear") { withAnimation { m.shelf.removeAll() } }
                    .buttonStyle(PressStyle()).font(.system(size: 11)).foregroundColor(.red)
            }
        }
        .foregroundColor(.white.opacity(0.6))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(m.dropOn ? 0.8 : 0.2),
                              style: StrokeStyle(lineWidth: 1, dash: m.shelf.isEmpty ? [4] : []))
        )
        .animation(.easeOut(duration: 0.2), value: m.dropOn)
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
    let onClose: () -> Void
    private let rowH: CGFloat = 76

    var body: some View {
        GeometryReader { geo in
            let horizontalPadding = min(60, max(16, geo.size.width * 0.04))
            let gap = min(60, max(16, geo.size.width * 0.04))
            let artSize = max(70, min(380, geo.size.width * 0.32, geo.size.height - 240))
            ZStack(alignment: .topTrailing) {
                background
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                HStack(spacing: gap) {
                    leftPanel(artSize: artSize).frame(width: artSize)
                    lyricsColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, min(100, max(55, geo.size.height * 0.12)))
                .padding(.bottom, 24)
                .frame(width: geo.size.width, height: geo.size.height)
                Button(action: onClose) {
                    HStack(spacing: 8) {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold))
                        Text("Close").font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Capsule().fill(Color.black.opacity(0.8)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut(.escape, modifiers: [])
                .accessibilityLabel("Close full-screen lyrics")
                // Keep the button inside the display, below the notch/menu bar.
                .padding(.top, max(16, geo.safeAreaInsets.top + 12))
                .padding(.trailing, 24)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .foregroundColor(.white)
        .ignoresSafeArea()
    }

    var background: some View {
        ZStack {
            Color.black
            if let a = m.art {
                Image(nsImage: a).resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .blur(radius: 90).saturation(1.5).scaleEffect(1.5).opacity(0.85)
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [Color.gray.opacity(0.35), .black], startPoint: .top, endPoint: .bottom)
            }
            Color.black.opacity(0.32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeInOut(duration: 0.8), value: m.title)
        .ignoresSafeArea()
    }

    func leftPanel(artSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 0)
            Group {
                if let a = m.art {
                    Image(nsImage: a).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.white.opacity(0.12)
                        Image(systemName: "music.note").font(.system(size: 90)).foregroundColor(.gray)
                    }
                }
            }
            .frame(width: artSize, height: artSize)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 18)
            .scaleEffect(m.playing ? 1 : 0.9)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: m.playing)

            VStack(alignment: .leading, spacing: 4) {
                Text(m.hasTrack ? m.title : "Nothing playing")
                    .font(.system(size: 26, weight: .bold)).lineLimit(1)
                Text(m.artist).font(.system(size: 18, weight: .medium))
                    .foregroundColor(.white.opacity(0.6)).lineLimit(1)
            }
            HStack(spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    Text(fmt(Int(m.livePos(at: timeline.date))))
                        .font(.system(size: 12).monospacedDigit())
                }
                SeekBar(model: m, height: 5)
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    Text(fmt(Int(max(m.dur - m.livePos(at: timeline.date), 0))))
                        .font(.system(size: 12).monospacedDigit())
                }
            }
            .foregroundColor(.white.opacity(0.75))
            HStack(spacing: 40) {
                Button { m.control("previous track") } label: { Image(systemName: "backward.fill") }
                Button { m.control("playpause") } label: {
                    Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 34))
                }
                Button { m.control("next track") } label: { Image(systemName: "forward.fill") }
            }
            .buttonStyle(PressStyle()).font(.system(size: 26))
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }

    var lyricsColumn: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            let idx = m.lineIndex(at: tl.date)
            if m.lyrics.isEmpty {
                Text(m.hasTrack ? (m.lyricsStatus.isEmpty ? "No lyrics" : m.lyricsStatus) : "Play a song in Spotify or Music")
                    .font(.system(size: 28, weight: .semibold)).foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(m.lyrics.indices, id: \.self) { i in
                                Button { m.seek(to: m.lyrics[i].time) } label: {
                                    row(i, idx, tl.date)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Play from this lyric")
                                .accessibilityLabel("Play from lyric: \(m.lyrics[i].text.isEmpty ? "instrumental" : m.lyrics[i].text)")
                                .id(i)
                            }
                        }
                        .padding(.vertical, 180)
                    }
                    .onAppear { proxy.scrollTo(max(idx, 0), anchor: .center) }
                    .onChange(of: idx) { _, newIndex in
                        guard newIndex >= 0 else { return }
                        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                    .onChange(of: m.title) { proxy.scrollTo(0, anchor: .center) }
                }
            }
        }
    }

    @ViewBuilder func row(_ i: Int, _ idx: Int, _ date: Date) -> some View {
        let d = abs(i - idx)
        let raw = m.lyrics[i].text
        let txt = raw.isEmpty ? "♪" : raw
        Group {
            if i == idx {
                KaraokeText(text: txt, progress: m.lineProgress(at: date, idx: idx), size: 38, minScale: 0.45)
            } else {
                Text(txt).font(.system(size: 38, weight: .bold)).lineLimit(1).minimumScaleFactor(0.45)
                    .foregroundColor(.white.opacity(max(0.35, 0.6 - 0.04 * Double(max(d - 1, 0)))))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: rowH)
    }

}

// MARK: - Panel + App
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    let study = IslandStudy()
    var panel: NotchPanel!
    var statusItem: NSStatusItem!
    var fullWindow: FullWindow?
    var collapsedRect = NSRect.zero
    var previewRect = NSRect.zero
    var idleHoverRect = NSRect.zero
    var openRect = NSRect.zero
    var idleOpenRect = NSRect.zero

    func applicationDidFinishLaunching(_ n: Notification) {
        guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let notchH = max(s.safeAreaInsets.top, 32)
        var notchW: CGFloat = 190
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            notchW = s.frame.width - l.width - r.width
        }
        let side: CGFloat = 52
        let g = Geo(notchH: notchH, notchW: notchW, side: side,
                    cw: notchW + side * 2, ow: 560, oh: notchH + 202)

        let top = s.frame.maxY, mid = s.frame.midX
        collapsedRect = NSRect(x: mid - g.cw / 2, y: top - g.notchH - 4, width: g.cw, height: g.notchH + 6)
        // Keep the idle target narrow, but let it reach the top of the screen
        // so approaching the island from above opens it too.
        let idleWidth = min(g.notchW, 100)
        idleHoverRect = NSRect(x: mid - idleWidth / 2, y: top - g.notchH - 10,
                               width: idleWidth, height: g.notchH + 12)
        openRect = NSRect(x: mid - g.ow / 2 - 10, y: top - g.oh - 50, width: g.ow + 20, height: g.oh + 52)
        let idleHeight = g.notchH + 42 + 40 // include the optional shelf row
        idleOpenRect = NSRect(x: mid - min(g.ow, 360) / 2 - 10, y: top - idleHeight - 10,
                              width: min(g.ow, 360) + 20, height: idleHeight + 12)

        // One fixed, transparent panel: SwiftUI animates the island inside it.
        let pw = g.ow + 60, ph = g.oh + 80
        panel = NotchPanel(contentRect: NSRect(x: mid - pw / 2, y: top - ph, width: pw, height: ph),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.level = .mainMenu + 1
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true      // click-through while collapsed
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        configureStudy(g, mid: mid, top: top)
        panel.contentView = NSHostingView(rootView: IslandView(m: model, study: study, g: g))
        panel.orderFrontRegardless()

        model.onFullscreen = { [weak self] in self?.toggleFull() }

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in self?.update() }
        NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in self?.update(); return e }
        // Drag sessions can run their own event loop, so also track the pointer in
        // common modes to make the normally click-through island accept a drop.
        let pointerTimer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(pointerTimer, forMode: .common)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "NotchIsland")
        let menu = NSMenu()
        let fi = NSMenuItem(title: "Full-screen Lyrics", action: #selector(toggleFull), keyEquivalent: "l")
        fi.target = self
        menu.addItem(fi)
        let previews = NSMenuItem(title: "Show Answer Previews", action: #selector(togglePreviews(_:)), keyEquivalent: "")
        previews.target = self
        previews.state = study.previewsEnabled ? .on : .off
        menu.addItem(previews)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit NotchIsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func configureStudy(_ g: Geo, mid: CGFloat, top: CGFloat) {
        previewRect = NSRect(x: mid - g.previewWidth / 2, y: top - g.previewHeight,
                             width: g.previewWidth, height: g.previewHeight)
        study.canPreview = { [weak model] in
            guard let model else { return false }
            return !model.expanded && !model.dropOn && !model.fullScreen
        }
        study.expandIsland = { [weak self] in self?.setOpen(true) }
        study.start()
    }

    @objc func togglePreviews(_ item: NSMenuItem) {
        study.previewsEnabled.toggle()
        item.state = study.previewsEnabled ? .on : .off
    }

    @objc func toggleFull() {
        if let w = fullWindow, w.isVisible { closeFull(); return }
        guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let w = FullWindow(contentRect: s.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = .popUpMenu
        w.isOpaque = true
        w.backgroundColor = .black
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.onClose = { [weak self] in self?.closeFull() }
        let view = FullLyricsView(m: model, onClose: { [weak self] in self?.closeFull() })
            .frame(width: s.frame.width, height: s.frame.height)
        w.contentView = NSHostingView(rootView: view)
        w.alphaValue = 0
        fullWindow = w
        model.fullScreen = true
        model.readMusic()
        setOpen(false)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            w.animator().alphaValue = 1
        }
    }

    func closeFull() {
        guard let w = fullWindow else { return }
        model.fullScreen = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                w.orderOut(nil)
                self.fullWindow = nil
            }
        })
    }

    func update(at p: NSPoint = NSEvent.mouseLocation) {
        if model.fullScreen { return }

        if !model.expanded, study.preview != nil, !model.dropOn {
            let inside = previewRect.contains(p)
            if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
            study.hoverPreview(inside)
            return
        }
        if !model.expanded && !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        let musicAppOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
            || !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
        // Keep the original larger target during drags, so the hidden file shelf
        // remains easy to reach even when neither music player is running.
        let dragging = NSEvent.pressedMouseButtons & 1 != 0
        let hoverRect = (musicAppOpen || dragging) ? collapsedRect : idleHoverRect
        if !model.expanded && (hoverRect.contains(p) || model.dropOn) { setOpen(true) }
        else if model.expanded {
            var activeRect = musicAppOpen ? openRect : idleOpenRect
            if study.page != nil && !musicAppOpen {
                activeRect = NSRect(x: idleOpenRect.minX, y: openRect.minY, width: idleOpenRect.width, height: openRect.height)
            }
            if !activeRect.contains(p) { setOpen(false) }
        }
    }

    func setOpen(_ open: Bool) {
        if !open { study.close() }
        model.expanded = open
        panel.ignoresMouseEvents = !open
        if open { model.readMusic() }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
