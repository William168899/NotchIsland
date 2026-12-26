import AppKit
import SwiftUI
import CoreLocation
import Combine
import AVFoundation

// These checks need no personal account, active players, preferences, system
// volume, camera access, actual location, network weather request or AirDrop recipient.
@MainActor func runIslandChecks() {
    do {
        checkCamera()
        checkArtworkPalette()
        checkBeatResponse()
        try checkActivities()
        precondition(IslandWeather.appleReading("52°F and Sunny", hour: 11)?.symbol == "sun.max.fill")
        let apple = IslandWeather.appleReading("10°C and Partly Cloudy", hour: 22)
        precondition(apple?.degrees == "50°F" && apple?.symbol == "cloud.moon.fill")
        precondition(IslandWeather.appleReading("−4°F, Snow", hour: 13)?.degrees == "-4°F")
        precondition(IslandWeather.appleReading("Unavailable", hour: 12) == nil)
        let held = Model.parseLRC("[00:01]<00:01>alpha <00:05.50>beta\n[00:09]gamma", duration: 12)[0]
        precondition(held.activeCue(at: 5.499) == 0 && held.activeCue(at: 5.5) == 1)
        precondition(held.activeCue(at: 8.99) == 1 && held.cues.last?.time == 9)
        precondition(held.activeCue(at: 2) == 0)
        precondition(held.activeCue(at: Model.lyricTime(5.249, playing: true)) == 0)
        precondition(held.activeCue(at: Model.lyricTime(5.25, playing: true)) == 1)
        precondition(held.activeCue(at: Model.lyricTime(5.25, playing: false)) == 0)
        precondition(Model.lyricTime(240, playing: true) == 240.25)
        let stop = Model.parseLRC("[00:00]<00:00>sample<00:02.25>", duration: 9)[0]
        precondition(stop.cues.last?.time == 2.25 && stop.activeCue(at: 2.26) == 1)
        let estimated = Model.parseLRC("[00:00]one two\n[00:08]three", duration: 10)
        precondition(estimated[0].cues.last?.time == 8 && estimated[1].cues.first?.time == 8)
        let phrase = Model.parseLRC("[00:00]<00:01>one  two <00:05>three<00:08>", duration: 10)[0]
        precondition(phrase.cues.count == 4 && phrase.cues[2].time == 5)
        precondition(phrase.cues[1].time > 1 && phrase.cues[1].time < 5)
        func bright(_ line: LyricLine, _ position: Double) -> String {
            let value = KaraokeText(line: line, active: line.activeCue(at: position)).highlighted
            precondition(String(value.characters) == line.text)
            return value.runs.filter { $0.foregroundColor == Color.white.opacity(1) }
                .map { String(value[$0.range].characters) }.joined().trimmingCharacters(in: .whitespaces)
        }
        precondition(bright(phrase, 0.9).isEmpty)
        precondition(bright(phrase, 1) == "one")
        precondition(bright(phrase, 4.99) == "one  two")
        precondition(bright(phrase, 5) == "one  two three")
        precondition(bright(phrase, 8) == phrase.text)
        precondition(bright(phrase, 1) == "one")
        precondition(bright(held, 5.499) == "alpha" && bright(held, 5.5) == "alpha beta")
        precondition(bright(estimated[0], 0) == "one" && bright(estimated[0], 7) == "one two")
        let repeats = Model.parseLRC("[00:00]<00:00>alpha <00:05>beta\n[00:06]alpha beta\n[00:12]alpha beta", duration: 14)
        precondition(bright(repeats[1], 10.99) == "alpha")
        precondition(bright(repeats[1], 11) == "alpha beta")
        precondition(repeats[2].cues[1].time < 14)
        let sustained = Model.parseLRC("[00:00]one twooo three\n[00:07]next", duration: 12)
        precondition(bright(sustained[0], 5) == "one twooo")
        let short = Model.parseLRC("[00:00]one two three", duration: 10)[0]
        let long = Model.parseLRC("[00:00]one two three", duration: 11)[0]
        precondition(long.cues[2].time > short.cues[2].time)
        let albumRows: [[String: Any]] = [
            ["trackName":"Example","artistName":"Sample","albumName":"Compilation","duration":227.0],
            ["trackName":"Example","artistName":"Sample","albumName":"Album","duration":110.0],
            ["trackName":"Example","artistName":"Sample","albumName":"Album","duration":227.0]
        ]
        let match = Model.rankedLyrics(albumRows, title:"Example", artist:"Sample", album:"Album", duration:227)
        precondition(match.first?["albumName"] as? String == "Album" && match.first?["duration"] as? Double == 227)
        let slow = Model.parseLRC("[00:00]a b c d\n[00:04]e f g h\n[00:08]i j k l\n[00:12]m n o p\n[00:16]a b c\n[00:49]d", duration: 55)
        precondition(slow[4].cues[2].time < 20)
        let breaks: [[String: Any]] = [23.0,23.1].map { ["duration":55.0,"syncedLyrics":"[00:16]a b c\n[00:\($0)]\n[00:49]d"] }
        let merged = Model.includeBreaks(slow, alternatives: breaks, duration: 55)
        precondition(merged.count == slow.count + 1 && merged[5].text.isEmpty && merged[6].time == 49)
        precondition(Model.includeBreaks(slow, alternatives:[breaks[0]], duration:55) == slow)
        let suite = "NotchTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        func corrections(_ track: String) -> LyricTiming { LyricTiming(track:track, lines:[phrase], preferences:prefs) }
        var edits = corrections("test")
        precondition(edits.update(0, times:[1,2]) == nil && edits.update(0, times:[1,3,2]) == nil)
        precondition(edits.update(0, times:[1,1.5,6]) != nil)
        let replay = corrections("test").restored()[0]
        precondition(bright(replay, 5.99) == "one  two" && bright(replay, 6) == phrase.text)
        precondition(corrections("different").restored()[0] == phrase)
        precondition(edits.update(0,times:nil) == phrase && corrections("test").restored()[0] == phrase)
        print("Passed album selection, long notes, instrumental breaks, saved word timing and reset.")
        let queries = Model.lyricQueries(title: "Song (feat. Guest)", artist: "Artist & Guest")
        precondition(queries.first?.first?.value == "Song (feat. Guest)")
        precondition(queries.last?.first?.value == "Artist Song")
        precondition(Model.lyricQueries(title: "Song", artist: "Artist").count == 2)
        precondition(Model.broadLyricQuery(title: "Norwegian Forest (Remastered)", artist: "Wu Bai & China Blue")?.first?.value == "Norwegian Forest")
        precondition(Model.broadLyricQuery(title: "Hi", artist: "Artist") == nil)
        precondition(Model.broadLyricQuery(title: "Song", artist: "") == nil)
        var candidate: [String: Any] = ["trackName": "挪威的森林 Norwegian Forest", "artistName": "伍佰 & China Blue", "duration": 390.138, "plainLyrics": "plain", "syncedLyrics": "[00:01.00]line"]
        let good = Model.confidentLyricsMatch(candidate, title: "Norwegian Forest", artist: "Wu Bai & China Blue", duration: 390)
        precondition(good && Model.confidentPlainLyrics(candidate, title: "Norwegian Forest", artist: "Wu Bai & China Blue", duration: 390) == "plain")
        precondition(!Model.parseLRC(candidate["syncedLyrics"] as! String, duration: 390).isEmpty)
        candidate["artistName"] = "Unrelated Artist"
        precondition(!Model.confidentLyricsMatch(candidate, title: "Norwegian Forest", artist: "Wu Bai & China Blue", duration: 390))
        precondition(Model.confidentPlainLyrics(candidate, title: "Norwegian Forest", artist: "Wu Bai & China Blue", duration: 390) == nil)
        candidate["artistName"] = "伍佰 & China Blue"
        candidate["duration"] = 410.0
        precondition(!Model.confidentLyricsMatch(candidate, title: "Norwegian Forest", artist: "Wu Bai & China Blue", duration: 390))
        candidate["duration"] = 390.0
        candidate["trackName"] = "Different Song"
        precondition(!Model.confidentLyricsMatch(candidate, title: "Norwegian Forest", artist: "Wu Bai & China Blue", duration: 390))
        print("Passed automatic title fallback and confident plain/synced matching.")
        for width: CGFloat in [164, 185, 187, 210, 239] {
            let geometry = Geo(notchH: 32, notchW: width)
            let display = CGRect(x: -1512, y: 40, width: 1512, height: 982)
            let cover = geometry.collapsedCover(on: display)
            let center = CGPoint(x: display.midX - (width + geometry.side) / 2, y: display.maxY - 16)
            precondition(cover.contains(center))
            precondition(!cover.contains(CGPoint(x: center.x, y: display.maxY - 1)))
            precondition(!cover.contains(CGPoint(x: center.x + 14, y: center.y)))
            precondition(geometry.idleWidth.truncatingRemainder(dividingBy: 2) == 0)
            precondition(geometry.ow.truncatingRemainder(dividingBy: 2) == 0)
            precondition((geometry.idleWidth - width) / 2 - 15 >= 68)
        }
        let timer = IslandTimer()
        timer.scrollMinutes(3)
        precondition(timer.customMinutes == 4)
        timer.scrollMinutes(-20)
        precondition(timer.customMinutes == 0)
        timer.scrollMinutes(400)
        precondition(timer.customMinutes == 180)
        timer.resetDuration()
        precondition(timer.customMinutes == 1 && timer.customSeconds == 0)
        timer.start(seconds: 95)
        let before = timer.current!.deadline!
        timer.scrollMinutes(1)
        precondition(abs(timer.current!.deadline!.timeIntervalSince(before) - 60) < 0.001)
        timer.toggle()
        timer.scrollMinutes(-1)
        precondition(!timer.running && timer.remaining == 95)
        timer.scrollMinutes(-20)
        precondition(timer.remaining == 1)
        timer.removeCurrent()

        var scroll = ControlScroll()
        func move(_ dy: CGFloat, _ phase: NSEvent.Phase, inside: Bool = true,
                  momentum: Bool = false, x: CGFloat = 0, precise: Bool = true) -> Int {
            scroll.change(inside: inside, phase: phase, momentum: momentum, precise: precise, x: x, y: dy)
        }
        precondition(move(4, .began) == 0 && move(4, .changed) == 1)
        precondition(move(-10, .changed) == -1 && move(12, .changed, x: 16) == 0)
        precondition(move(18, .changed, momentum: true) == 0)
        precondition(move(18, .began, inside: false) == 0 && move(17, .changed) == 0)
        precondition(move(1, [], precise: false) > 0)
        print("Passed timer adjustment, reset, wheel, trackpad and momentum checks.")

        let clock = PlaybackClock()
        let start = Date()
        var ticks = [Int]()
        let observer = clock.$remaining.removeDuplicates().sink { if $0 > 0 { ticks.append($0) } }
        clock.sync(remaining: 4.35, at: start, playing: true)
        for drift in [0.03, -0.02, 0.02, -0.08, 0.1, -0.13, 0.12, 0.0, -0.08, 0.01, 0, 0.09] {
            RunLoop.main.run(until: Date().addingTimeInterval(0.22))
            let sample = Date()
            clock.sync(remaining: 4.35 - sample.timeIntervalSince(start) + drift, at: sample, playing: true)
        }
        observer.cancel()
        precondition(ticks.prefix(4) == [5, 4, 3, 2], "Unexpected countdown \(ticks)")
        clock.sync(remaining: 80.4, at: Date(), playing: true, force: true)
        precondition(clock.remaining == 81)
        clock.sync(remaining: 16.25, at: Date(), playing: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        precondition(clock.remaining == 17)
        clock.stop()
        precondition(clock.remaining == 0)
        print("Passed one-second countdown \(ticks), jitter, seek, pause and stop.")

        let url = IslandWeather.forecastURL(39.74567, -104.9789).absoluteString
        precondition(url.contains("latitude=39.7&longitude=-105.0") && url.contains("temperature_unit=fahrenheit"))
        let sample = Data(#"{"temperature_2m":54.65,"weather_code":2,"is_day":0}"#.utf8)
        let weather = try JSONDecoder().decode(IslandWeather.Conditions.self, from: sample)
        precondition(weather.degrees == "55°F" && weather.symbol == "cloud.moon.fill")
        checkWeather()
        let files = IslandFiles()
        let first = URL(fileURLWithPath: "/tmp/Example page.txt")
        let second = URL(fileURLWithPath: "/tmp/Music 🎧.mp3")
        precondition(IslandFiles.fileURL(Data("https://example.org/no".utf8)) == nil)
        var received: [URL]?
        let providers = [first, second, first].map { NSItemProvider(object: $0 as NSURL) }
        precondition(files.receive(providers) { received = $0 })
        let limit = Date().addingTimeInterval(3)
        while received == nil && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        precondition(received == [first.standardizedFileURL, second.standardizedFileURL])
        precondition(!files.receive([]) { _ in fatalError() })
        print("Passed approximate weather coordinates, Fahrenheit, night icons and ordered file drops.")
        try checkChat()
    } catch { fatalError("Check failed: \(error)") }
}

@MainActor private final class TestCameraFeed: CameraFeed {
    let preview = CALayer()
    var report: (@MainActor (IslandCamera.Phase) -> Void)?
    var stops = 0
    var trackingStates: [Bool] = []
    func setTrackingEnabled(_ enabled: Bool) { trackingStates.append(enabled) }

    func start(_ update: @escaping @MainActor (IslandCamera.Phase) -> Void) { report = update }
    func stop() { stops += 1 }
}

@MainActor private func checkCamera() {
    let suite = "com.notchisland.tests.camera.\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: suite)!
    defer { preferences.removePersistentDomain(forName: suite) }
    var permission = AVAuthorizationStatus.notDetermined
    var answer: CheckedContinuation<Bool, Never>?
    var feeds: [TestCameraFeed] = []
    let camera = IslandCamera(authorization: { permission }, request: {
        await withCheckedContinuation { answer = $0 }
    }, preferences: preferences, makeFeed: {
        let feed = TestCameraFeed()
        feeds.append(feed)
        return feed
    })
    func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    precondition(camera.phase == .idle && answer == nil && feeds.isEmpty)
    camera.open()
    settle()
    precondition(camera.phase == .requesting && answer != nil && feeds.isEmpty)
    camera.stop()
    answer?.resume(returning: true)
    settle()
    precondition(camera.phase == .idle && feeds.isEmpty)
    permission = .denied
    camera.open()
    precondition(camera.phase == .denied && feeds.isEmpty)
    permission = .restricted
    camera.open()
    precondition(camera.phase == .restricted && feeds.isEmpty)
    permission = .notDetermined
    camera.open()
    settle()
    answer?.resume(returning: true)
    settle()
    precondition(camera.phase == .starting && feeds.count == 1)
    feeds[0].report?(.live)
    precondition(camera.phase == .live && camera.preview === feeds[0].preview)
    precondition(camera.trackingEnabled && feeds[0].trackingStates == [true])
    camera.toggleTracking()
    precondition(!camera.trackingEnabled && feeds[0].trackingStates == [true, false])
    let offFeed = TestCameraFeed()
    let restoredOff = IslandCamera(authorization: { .authorized }, preferences: UserDefaults(suiteName: suite)!, makeFeed: { offFeed })
    precondition(!restoredOff.trackingEnabled)
    restoredOff.open()
    precondition(offFeed.trackingStates == [false])
    restoredOff.stop()
    camera.stop()
    camera.stop()
    precondition(camera.preview == nil && feeds[0].stops == 1)
    permission = .authorized
    camera.open()
    feeds[0].report?(.live)
    precondition(camera.phase == .starting && feeds.count == 2)
    precondition(!camera.trackingEnabled && feeds[1].trackingStates == [false])
    camera.toggleTracking()
    precondition(camera.trackingEnabled && feeds[1].trackingStates == [false, true])
    let onFeed = TestCameraFeed()
    let restoredOn = IslandCamera(authorization: { .authorized }, preferences: UserDefaults(suiteName: suite)!, makeFeed: { onFeed })
    precondition(restoredOn.trackingEnabled)
    restoredOn.open()
    precondition(onFeed.trackingStates == [true])
    restoredOn.stop()
    feeds[1].report?(.missing)
    precondition(camera.phase == .missing && camera.preview == nil && feeds[1].stops == 1)
    camera.open()
    feeds[2].report?(.live)
    feeds[2].report?(.unavailable)
    precondition(camera.phase == .unavailable && camera.preview == nil && feeds[2].stops == 1)
    print("Passed camera permission, late response, stop, reopen, missing device and interruption checks.")
}

private func checkBeatResponse() {
    let peak = BeatLevels(impact: 1, glow: 1, detail: 1).forGlass
    let quiet = BeatLevels(impact: 0.2).forGlass
    precondition((0.4...0.45).contains(peak.impact))
    precondition((0.55...0.65).contains(peak.glow) && (0.5...0.6).contains(peak.detail))
    precondition((0.09...0.12).contains(quiet.impact) && quiet.impact > 0.2 * peak.impact)
    precondition(BeatLevels().forGlass.impact == 0)

    // A stereo test tone with opposite polarity would cancel when mixed to mono.
    for frames in [128, 480, 1024] {
        let rate = 48_000.0
        var detector = BeatDetector()
        var frame = 0
        var latest = BeatLevels()
        var samples = [Float](repeating: 0, count: frames * 2)
        func play(frequency: Double, seconds: Double, gain: Double = 0.14) {
            let end = frame + Int(rate * seconds)
            while frame < end {
                for offset in 0..<frames {
                    let value = Float(gain * sin(2 * .pi * frequency * Double(frame) / rate))
                    samples[2 * offset] = value
                    samples[2 * offset + 1] = -value
                    frame += 1
                }
                samples.withUnsafeMutableBytes { bytes in
                    let buffer = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
                    var input = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
                    if let reading = detector.consume(&input, rate: rate) { latest = reading }
                }
            }
        }
        play(frequency: 100, seconds: 0.03)
        precondition(latest.impact > 0.8)
        play(frequency: 100, seconds: 1)
        precondition(latest.impact < 0.05 && latest.glow > 0.5)
        play(frequency: 0, seconds: 2)
        precondition(latest.glow < 0.01)
        play(frequency: 3000, seconds: 0.1)
        precondition(latest.impact < 0.05 && latest.glow > 0.2 && latest.detail > 0.6)
        play(frequency: 0, seconds: 1)
        for _ in 0..<3 {
            play(frequency: 61, seconds: 0.06, gain: 0.006)
            precondition(latest.impact > 0.66)
            let gap = latest.fading(after: 1)
            precondition(gap.impact < 0.01 && gap.glow < 0.03 && gap.detail < 0.01)
            play(frequency: 0, seconds: 0.38)
            precondition(latest.impact < 0.2)
        }
        play(frequency: 33, seconds: 1.1)
        precondition(latest.impact < 0.08 && latest.glow > 0.6)
    }
    print("Passed quiet bass hits, sustained tones, buffer gaps and treble checks at three buffer sizes.")
}

private func checkArtworkPalette() {
    func palette(_ left: CGColor, _ right: CGColor) -> AlbumPalette {
        let context = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 48 * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(left)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 48))
        context.setFillColor(right)
        context.fill(CGRect(x: 32, y: 0, width: 16, height: 48))
        let image = NSImage(cgImage: context.makeImage()!, size: NSSize(width: 48, height: 48))
        return .sample(image)
    }
    let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    let yellow = CGColor(srgbRed: 1, green: 1, blue: 0, alpha: 1)
    let clear = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0)
    let mono = palette(.black, .white)
    precondition(mono == .silver)
    let two = palette(blue, yellow)
    precondition(two == palette(blue, yellow) && two.wash != two.edge)
    precondition(two.wash == palette(blue, clear).wash && two.edge == palette(yellow, yellow).wash)
    precondition(palette(blue, blue).wash == palette(blue, blue).edge)
    let accent = NSColor(two.accent).usingColorSpace(.sRGB)!
    precondition(accent.blueComponent > 0.98 && accent.redComponent > 0.58 && accent.redComponent < 0.91)
    print("Passed artwork palette, complementary colors, transparency and monochrome checks.")
}

@MainActor private func checkChat() throws {
    let domain = "com.local.notchisland.chat-tests." + UUID().uuidString
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let chat = IslandChat(preferences: preferences)
    let choices = ["first", "second"].map { ChatModel(slug: $0, display_name: nil, visibility: "list") }
    chat.setModels(choices)
    chat.draft = "Keep this draft"
    chat.chooseModel("second")
    chat.chooseModel("unavailable")
    precondition(chat.selection == "second" && chat.draft == "Keep this draft")
    chat.activity = .answering
    chat.chooseModel("first")
    let reopened = IslandChat(preferences: preferences)
    reopened.setModels(choices)
    precondition(reopened.selection == "second")
    reopened.setModels([choices[0]])
    precondition(reopened.selection == "first")
    print("Passed model change, draft preservation and model restoration.")
    // The pasteboard service is only available in a desktop session.
    if CommandLine.arguments.contains("--pasteboard") {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let reply = "First line 🌊\n\n    Second line\n末尾"
        precondition(ChatExchange.copy(reply, to: board))
        precondition(board.string(forType: .string) == reply)
        precondition(!ChatExchange.copy("", to: board) && board.string(forType: .string) == reply)
        print("Passed multiline reply copy on a private pasteboard.")
        checkReplySelection(reply, board: board)
    }

    let attempt = try LoginAttempt(host: "urn:uuid:" + UUID().uuidString, client: nil, hint: nil)
    let callback = "http://127.0.0.1:8899/auth/callback"
    let login = attempt.authorizeURL(redirect: callback).absoluteString
    precondition(login.contains("code_challenge_method=S256") && !login.contains(attempt.verifier))
    precondition(login.contains("client_id=dynamic_agent_client") && login.contains("agent_name_hint=NotchIsland"))
    func get(_ fields: String) -> String {
        "GET /auth/callback?\(fields) HTTP/1.1\r\nHost: 127.0.0.1:8899\r\n\r\n"
    }
    let result = try attempt.parse(get("state=\(attempt.state)&code=sample&client_id=test"), port: 8899)
    precondition(result?.redirect == callback && result?.client == "test" && result?.code == "sample")
    let wrong = try attempt.parse(get("state=other&code=sample&client_id=test"), port: 8899)
    precondition(wrong == nil)
    let again = try LoginAttempt(host: attempt.host, client: "test", hint: nil)
    let wrongAccount = try? again.parse(get("state=\(again.state)&code=sample&client_id=other"), port: 8899)
    precondition(wrongAccount == nil)
    let returning = try again.parse(get("state=\(again.state)&code=abc"), port: 8899)
    precondition(returning?.client == "test")
    var stream = ChatAPI.Stream()
    for line in ["event: response.output_text.delta", #"data: {"type":"response.output_text.delta","delta":"A "}"#,
                 #"data: {"type":"response.output_text.delta","delta":"reply"}"#] {
        let finished = try stream.consume(line)
        precondition(!finished)
    }
    let completed = try stream.consume(#"data: {"type":"response.completed"}"#)
    precondition(completed && stream.text == "A reply")
    let failed = try? stream.consume(#"data: {"type":"response.failed"}"#)
    precondition(failed == nil)
    let history = (0...6).map { ChatExchange(question: String($0), answer: "answer") }
    let body = try ChatAPI.payload("new question", history: history, model: "sample")
    let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
    let input = json["input"] as! [[String: String]]
    precondition(input.count == 9 && input.first?["content"] == "3" && input.last?["content"] == "new question")
    precondition(json["stream"] as? Bool == true && json["store"] as? Bool == false)
    print("Passed ChatGPT sign-in parameters, callback validation, streaming, errors and context limits.")
    checkTransport()
    if CommandLine.arguments.contains("--loopback") { checkLoopback(attempt) }
    if CommandLine.arguments.contains("--live-lyrics") {
        let m = Model(forLyricsCheck: ())
        let track = Track(app: "test", title: "Norwegian Forest", artist: "Wu Bai & China Blue", playing: false, pos: 0, dur: 390, key: "live-lyrics-test")
        m.applyForLyricsCheck(track)
        let deadline = Date().addingTimeInterval(40)
        while m.lyrics.isEmpty && m.lyricsStatus.hasPrefix("Searching") && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        precondition(!m.lyrics.isEmpty, "Live lyrics lookup failed: \(m.lyricsStatus)")
        m.applyForLyricsCheck(nil)
        print("Passed live automatic LRCLIB lookup for Norwegian Forest.")
    }
}

@MainActor private func checkReplySelection(_ sample: String, board: NSPasteboard) {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let frame = NSRect(x: -2000, y: -2000, width: 450, height: 140)
    let panel = NotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
    let host = NSHostingView(rootView: SelectableReply(text: sample).frame(width: 450))
    panel.contentView = host
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    func reply(in view: NSView) -> ReplyTextView? {
        if let result = view as? ReplyTextView { return result }
        return view.subviews.compactMap { reply(in: $0) }.first
    }
    guard let view = reply(in: host) else { fatalError("Missing selectable reply") }
    precondition(!view.isEditable && view.isSelectable && panel.makeFirstResponder(view))
    let selection = "line 🌊\n\n    Second"
    let range = (sample as NSString).range(of: selection)
    view.setSelectedRange(range)
    view.display(sample + "\nMore text")
    precondition(view.selectedRange() == range)
    func key(_ character: String, _ flags: NSEvent.ModifierFlags = .command) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                     characters: character, charactersIgnoringModifiers: character,
                                     isARepeat: false, keyCode: 8)!
        return panel.handleEditingKey(event, pasteboard: board)
    }
    precondition(!key("x") && !key("v") && !key("c", [.command, .shift]))
    precondition(key("c") && board.string(forType: .string) == selection)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    precondition(!key("c") && board.string(forType: .string) == selection)
    precondition(key("a") && key("c", [.command, .capsLock]))
    precondition(board.string(forType: .string) == view.string)
    print("Passed selected reply copy, stream updates, empty selection and select-all.")
}

// Exercise a real loopback socket with a test client. No browser, authorization
// server, actual grant or Keychain record is involved.
@MainActor private func checkLoopback(_ attempt: LoginAttempt) {
    var checked = false
    var responseReceived = false
    let operation = Task {
        let callback = try await LoginListener(attempt).authorize { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let redirect = query.first { $0.name == "redirect_uri" }!.value!
            precondition(redirect.hasPrefix("http://127.0.0.1:"))
            let local = URL(string: redirect + "?code=sample&state=\(attempt.state)&client_id=test")!
            Task {
                guard let (_, response) = try? await URLSession.shared.data(from: local) else { return }
                responseReceived = (response as? HTTPURLResponse)?.statusCode == 200
            }
            return true
        }
        checked = callback.code == "sample" && callback.client == "test"
    }
    let limit = Date().addingTimeInterval(5)
    while !(checked && responseReceived) && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    operation.cancel()
    precondition(checked && responseReceived, "Loopback check failed")
    print("Passed local sign-in callback on a dynamically assigned port.")
}

// Feed the networking code a model list and a fragmented HTTP event stream.
private final class SampleTransport: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "api.openai.com" && url.scheme == "https")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer example")
        let content: String
        let type: String
        if url.path == "/v1/models" {
            precondition(request.httpMethod == "GET")
            type = "application/json"
            content = #"{"models":[{"slug":"hidden","visibility":"hide"},{"slug":"example","visibility":"list","display_name":"Example"}]}"#
        } else {
            precondition(url.path == "/v1/responses" && request.httpMethod == "POST")
            type = "text/event-stream"
            content = """
            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"Hi "}

            data: {"type":"response.output_text.delta","delta":"there 🌊"}

            data: {"type":"response.completed"}

            """
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let bytes = Data(content.utf8)
        for offset in stride(from: 0, to: bytes.count, by: 11) {
            client?.urlProtocol(self, didLoad: bytes.subdata(in: offset..<min(offset + 11, bytes.count)))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor private func checkTransport() {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SampleTransport.self]
    let transport = URLSession(configuration: config)
    var passed = false
    let operation = Task {
        defer { transport.invalidateAndCancel() }
        var account = ChatSession(client: "test", subject: "example", access: "example",
                                  refresh: "", identity: "", expires: .distantFuture, scope: "openid")
        let missingGrant = try? ChatAPI.request("/models", account)
        precondition(missingGrant == nil)
        account.scope = LoginAttempt.scope
        let models = try await ChatAPI.models(account, transport: transport)
        precondition(models.count == 1 && models[0].label == "Example")
        var first = ""
        let answer = try await ChatAPI.reply("Hello", history: [], model: models[0].slug, session: account,
                                             transport: transport) { if first.isEmpty { first = $0 } }
        passed = first == "Hi " && answer == "Hi there 🌊"
    }
    let limit = Date().addingTimeInterval(4)
    while !passed && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    operation.cancel()
    precondition(passed, "Model listing or response stream check failed")
    print("Passed offline model selection and fragmented streaming reply over URLSession.")
}

@MainActor private final class TestPosition: WeatherLocationSource {
    var onEvent: ((WeatherLocationEvent) -> Void)?
    var authorization: CLAuthorizationStatus = .notDetermined
    var permissionRequests = 0
    var fixes = 0
    var observing = false
    func askPermission() { permissionRequests += 1 }
    func locate() { fixes += 1; observing = true }
    func stop() { observing = false }
}

private final class TestForecast: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "api.open-meteo.com")
        precondition(url.absoluteString.contains("temperature_unit=fahrenheit"))
        let status = url.absoluteString.contains("latitude=0.0") ? 500 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        let content = #"{"current":{"temperature_2m":31.8,"weather_code":73,"is_day":0}}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(content.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor private func checkWeather() {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [TestForecast.self]
    let transport = URLSession(configuration: config)
    let name = "com.local.notchisland.tests." + UUID().uuidString
    let preferences = UserDefaults(suiteName: name)!
    defer {
        preferences.removePersistentDomain(forName: name)
        transport.invalidateAndCancel()
    }
    let source = TestPosition()
    let weather = IslandWeather(prefs: preferences, location: source, session: transport,
                                locationTimeout: .milliseconds(60), promptTimeout: .milliseconds(60))
    func waitFor(_ phase: IslandWeather.Phase, on weather: IslandWeather = weather) {
        let limit = Date().addingTimeInterval(3)
        while weather.phase != phase && Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(weather.phase == phase, "Expected \(phase), got \(weather.phase)")
    }
    weather.start()
    precondition(!weather.automatic && source.permissionRequests == 0)
    weather.select(nil)
    weather.refresh(force: true)
    precondition(weather.phase == .asking && source.permissionRequests == 1)
    waitFor(.needsPermission)
    // Accept a delayed permission callback even after the spinner has stopped.
    source.authorization = .authorizedAlways
    source.onEvent?(.permissionChanged)
    source.onEvent?(.permissionChanged)
    precondition(source.fixes == 1)
    waitFor(.locationFailed)
    precondition(!source.observing)
    weather.refresh(force: true)
    let old = CLLocation(coordinate: .init(latitude: 0, longitude: 0), altitude: 0,
                         horizontalAccuracy: 100, verticalAccuracy: -1, timestamp: Date().addingTimeInterval(-600))
    source.onEvent?(.position(old))
    precondition(weather.phase == .locating && source.observing)
    source.onEvent?(.position(CLLocation(latitude: 46.987, longitude: -121.732)))
    precondition(!source.observing)
    waitFor(.idle)
    precondition(weather.conditions?.degrees == "32°F" && weather.conditions?.symbol == "cloud.snow.fill")
    let restoredPosition = TestPosition()
    restoredPosition.authorization = .authorizedAlways
    let cached = IslandWeather(prefs: preferences, location: restoredPosition, session: transport)
    precondition(cached.conditions?.degrees == "32°F")
    weather.refresh(now: Date().addingTimeInterval(1795))
    precondition(source.fixes == 2)
    weather.refresh(now: Date().addingTimeInterval(1801))
    precondition(source.fixes == 3 && weather.conditions != nil)
    source.onEvent?(.position(CLLocation(latitude: 0, longitude: 0)))
    waitFor(.networkFailed)
    precondition(weather.conditions?.degrees == "32°F")
    weather.refresh(now: Date().addingTimeInterval(6))
    precondition(source.fixes == 3)
    weather.refresh(now: Date().addingTimeInterval(9))
    precondition(source.fixes == 4)
    weather.prepareForSleep()
    weather.refresh(now: Date().addingTimeInterval(1800))
    precondition(!source.observing && source.fixes == 4 && weather.conditions != nil)
    weather.resume(after: 0.03)
    weather.resume(after: 0.03)
    waitFor(.locating)
    precondition(source.fixes == 5 && source.permissionRequests == 1)
    weather.networkChanged(available: false)
    source.onEvent?(.unavailable)
    precondition(weather.phase == .locationFailed && weather.showingLastReading)
    weather.networkChanged(available: true)
    waitFor(.locating)
    precondition(source.fixes == 6)
    source.onEvent?(.position(CLLocation(latitude: 44, longitude: -120)))
    waitFor(.idle)
    precondition(weather.conditions != nil && !weather.showingLastReading)
    print("Passed sleep during location lookup, duplicate wake events, cached reading and automatic reconnect.")
    source.authorization = .denied
    source.onEvent?(.permissionChanged)
    precondition(weather.phase == .blocked && weather.conditions == nil)
    precondition(preferences.data(forKey: "weather.localReading") == nil)
    weather.select(.init(id: 1, name: "Sample", admin1: nil, country: nil, latitude: 35, longitude: -102))
    source.onEvent?(.permissionChanged)
    waitFor(.idle)
    precondition(!weather.automatic && weather.conditions?.degrees == "32°F")
    weather.disable()
    source.onEvent?(.position(CLLocation(latitude: 35, longitude: -102)))
    precondition(weather.conditions == nil && weather.city == nil && preferences.object(forKey: "weather.current") == nil)

    preferences.set(true, forKey: "weather.current")
    preferences.removeObject(forKey: "weather.bundlePromptHandled")
    let previous = TestPosition()
    let migrated = IslandWeather(prefs: preferences, location: previous, session: transport)
    migrated.start()
    precondition(previous.permissionRequests == 1)
    let reopened = IslandWeather(prefs: preferences, location: previous, session: transport)
    reopened.start()
    precondition(previous.permissionRequests == 1 && reopened.phase == .needsPermission)
    migrated.disable()

    let appleLocation = TestPosition()
    var attempts = 0
    let appleWeather = IslandWeather(prefs: preferences, location: appleLocation) {
        attempts += 1
        switch attempts {
        case 1: return "50℉ and Mostly Cloudy"
        case 2: throw URLError(.timedOut)
        case 3: return "Missing temperature"
        default: return "10,5 °C and Clear"
        }
    }
    appleWeather.select(nil, useApple: true)
    waitFor(.idle, on: appleWeather)
    precondition(appleWeather.conditions?.degrees == "50°F")
    appleWeather.select(nil, useApple: true)
    waitFor(.networkFailed, on: appleWeather)
    precondition(appleWeather.showingLastReading && appleWeather.conditions?.degrees == "50°F")
    let restored = IslandWeather(prefs: preferences, location: TestPosition(), shortcut: { "Unavailable" })
    precondition(restored.conditions?.degrees == "50°F")
    appleWeather.refresh(now: Date().addingTimeInterval(12))
    precondition(appleWeather.phase == .networkFailed && attempts == 2)
    appleWeather.refresh(now: Date().addingTimeInterval(16))
    waitFor(.networkFailed, on: appleWeather)
    precondition(attempts == 3 && appleWeather.showingLastReading)
    appleWeather.resume(after: 0.03)
    waitFor(.idle, on: appleWeather)
    precondition(appleWeather.conditions?.degrees == "51°F" && !appleWeather.showingLastReading)
    precondition(appleLocation.permissionRequests == 0 && appleLocation.fixes == 0)
    appleWeather.disable()
    precondition(preferences.data(forKey: "weather.appleReading") == nil)
    precondition(appleWeather.conditions == nil && !appleWeather.apple)
    print("Passed Apple Weather timeout, cached reading, automatic retry, wake recovery and disable.")

    for (code, day, symbol) in [(0, 0, "moon.stars.fill"), (0, 1, "sun.max.fill"), (2, 1, "cloud.sun.fill"),
                                (3, 1, "cloud.fill"), (45, 1, "cloud.fog.fill"), (56, 0, "cloud.sleet.fill"),
                                (63, 1, "cloud.rain.fill"), (65, 0, "cloud.heavyrain.fill"), (80, 0, "cloud.moon.rain.fill"),
                                (95, 0, "cloud.bolt.rain.fill"), (99, 1, "cloud.hail.fill")] {
        let reading = IslandWeather.Conditions(temperature_2m: 71, weather_code: code, is_day: day)
        precondition(reading.symbol == symbol)
    }
    print("Passed permission and location timeouts, stale fix recovery, retry, late grant, forecast recovery, revocation, city fallback and weather icons.")
}
