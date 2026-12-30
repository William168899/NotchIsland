import AppKit
import SwiftUI
import CoreLocation
import Combine
import AVFoundation

// These checks need no personal account, active players, preferences, system
// volume, camera access, actual location, network weather request or AirDrop recipient.
@MainActor func runIslandChecks() {
    do {
        checkNotchNavigation()
        checkSetup()
        try checkStartup()
        checkDisplayFit()
        checkFullScreenDisplay()
        checkPlayerPriority()
        checkPlayerDetails()
        checkYouTubeMusic()
        checkYouTubeSeeking()
        checkCoverChanges()
        checkMusicRepairs()
        checkPlaybackBoundaries()
        checkCamera()
        checkArtworkPalette()
        checkLargeCovers()
        checkBeatRoutes()
        checkFullScreenBackdrop()
        checkBeatResponse()
        try checkActivities()
        try checkCompanions()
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
        precondition(Model.broadLyricQuery(title: "Hi", artist: "Artist")?.first?.value == "Hi")
        precondition(Model.broadLyricQuery(title: "雨", artist: "歌手")?.first?.value == "雨")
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
        precondition(!timer.ticking)
        precondition(timer.customMinutes == 0 && timer.customSeconds == 0 && timer.displayTimer == nil)
        timer.start(seconds: 0)
        precondition(timer.timers.isEmpty)
        timer.scrollMinutes(3)
        precondition(timer.customMinutes == 3)
        timer.scrollMinutes(-20)
        precondition(timer.customMinutes == 0)
        timer.scrollMinutes(400)
        precondition(timer.customMinutes == 180)
        timer.resetDuration()
        precondition(timer.customMinutes == 0 && timer.customSeconds == 0)
        timer.start(seconds: 95)
        precondition(timer.ticking)
        precondition(timer.displayTimer?.previewLabel == "1:35 left")
        timer.adding = true
        timer.customSeconds = 23
        timer.dismissEditor()
        precondition(!timer.adding && timer.customSeconds == 0 && timer.current?.remaining == 95)
        let before = timer.current!.deadline!
        timer.scrollMinutes(1)
        precondition(abs(timer.current!.deadline!.timeIntervalSince(before) - 60) < 0.001)
        timer.toggle()
        precondition(!timer.ticking)
        timer.scrollMinutes(-1)
        precondition(!timer.running && timer.remaining == 95 && timer.displayTimer?.previewLabel == "Paused at 1:35")
        timer.scrollMinutes(-20)
        precondition(timer.remaining == 1)
        timer.removeCurrent()
        precondition(timer.displayTimer == nil && timer.adding && timer.customMinutes == 0)
        timer.start(seconds: 65)
        let end = timer.current!.deadline!
        timer.update(at: end.addingTimeInterval(-59))
        precondition(timer.displayTimer?.previewTime == "0:59")
        timer.toggle(at: end.addingTimeInterval(-58))
        timer.update(at: end.addingTimeInterval(5))
        precondition(timer.displayTimer?.previewLabel == "Paused at 0:58")
        timer.removeCurrent()
        let done = IslandCountdown(label: "Test", remaining: 0, deadline: nil, completed: true)
        precondition(done.previewTime == "Done")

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

        let precision = IslandTimer()
        precision.start(seconds: 5)
        let originalDeadline = precision.current!.deadline!
        for i in 1...4 {
            let now = originalDeadline.addingTimeInterval(-5 + Double(i) * 0.36)
            precision.toggle(at: now)
            precision.toggle(at: now)
        }
        precondition(abs(precision.current!.deadline!.timeIntervalSince(originalDeadline)) < 0.001)
        precision.removeCurrent()
        precondition(!precision.ticking)
        print("PASS repeated pause and resume preserve fractional time")
        let parallel = IslandTimer()
        parallel.start(seconds: 3)
        let firstTimer = parallel.current!
        parallel.start(seconds: 60)
        let otherTimer = parallel.current!
        parallel.adding = true
        parallel.customSeconds = 42
        var alarms = 0
        parallel.update(at: firstTimer.deadline!) { alarms += 1 }
        precondition(alarms == 1 && parallel.adding && parallel.customSeconds == 42 && parallel.ticking)
        parallel.dismissFinished(otherTimer.id)
        precondition(parallel.timers.count == 2)
        parallel.dismissFinished(firstTimer.id)
        precondition(parallel.current?.id == otherTimer.id && parallel.adding && parallel.customSeconds == 42)
        parallel.update(at: otherTimer.deadline!) { alarms += 1 }
        parallel.dismissFinished(otherTimer.id)
        precondition(!parallel.ticking && parallel.adding && parallel.customSeconds == 42 && alarms == 2)
        print("PASS countdown ticker stops while idle and finishing a timer preserves the new duration")
        let idle = Model(forLyricsCheck: ())
        var rootChanges = 0, pulses = 0
        let rootSubscription = idle.objectWillChange.sink { rootChanges += 1 }
        let tickSubscription = idle.tickDates.dropFirst().sink { _ in pulses += 1 }
        for i in 1...60 { idle.tickDates.send(Date(timeIntervalSinceReferenceDate: Double(i))) }
        precondition(pulses == 60 && rootChanges == 0)
        rootSubscription.cancel()
        tickSubscription.cancel()
        print("PASS 60 activity ticks without invalidating the entire model")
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
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("Example page.txt")
        let second = dir.appendingPathComponent("Music 🎧.mp3")
        try Data().write(to: first)
        try Data().write(to: second)
        var deliveries = 0
        let batch = IslandFiles.Batch(count: 4, timeout: .milliseconds(40)) { valid, skipped in
            precondition(valid == [first, second] && skipped == 2)
            deliveries += 1
        }
        batch.resolve(second, at: 2)
        batch.resolve(first, at: 0)
        batch.resolve(nil, at: 1)
        // A loaded runner may schedule the timeout later than 150 ms. Send
        // the late provider only after the stalled batch has actually fired.
        let dropDeadline = ContinuousClock.now + .seconds(3)
        while deliveries == 0 && ContinuousClock.now < dropDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(deliveries == 1, "The stalled file drop never timed out")
        batch.resolve(second, at: 3)
        precondition(deliveries == 1, "A late provider delivered the file drop twice")
        print("PASS mixed drop with one failed, one stalled and one late result")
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
    var supportsTracking = true
    var report: (@MainActor @Sendable (IslandCamera.Phase) -> Void)?
    var stops = 0
    var trackingStates: [Bool] = []
    func setTrackingEnabled(_ enabled: Bool) { trackingStates.append(enabled) }

    func start(_ update: @escaping @MainActor @Sendable (IslandCamera.Phase) -> Void) { report = update }
    func stop() { stops += 1 }
}

@MainActor private func checkNotchNavigation() {
    let name = "NotchaMenuTest." + UUID().uuidString
    let status = UserDefaults(suiteName: name)!
    defer { status.removePersistentDomain(forName: name) }
    status.set(false, forKey: "NSStatusItem VisibleCC NotchIsland")
    status.set(84.5, forKey: "NSStatusItem Preferred Position NotchIsland")
    status.set(true, forKey: "NSStatusItem Visible NotchIsland")
    status.set(false, forKey: "NSStatusItem Visible Notcha")
    IslandMenuBar.migrateStatusPreferences(status)
    precondition(status.object(forKey: "NSStatusItem VisibleCC Notcha") as? Bool == false)
    precondition(status.double(forKey: "NSStatusItem Preferred Position Notcha") == 84.5)
    precondition(!status.bool(forKey: "NSStatusItem Visible Notcha"))
    status.removeObject(forKey: "NSStatusItem VisibleCC Notcha")
    IslandMenuBar.migrateStatusPreferences(status)
    precondition(status.object(forKey: "NSStatusItem VisibleCC Notcha") == nil)
    let model = Model(forLyricsCheck: ())
    model.musicAppOpen = false
    model.expanded = true
    model.openNowPlaying()
    precondition(model.showsNowPlaying && !model.musicAppOpen && !model.startingPlayer && !model.playing)
    model.showNormalNotch()
    precondition(!model.showsNowPlaying)
    model.musicAppOpen = true
    model.title = "Sample Track"
    model.pos = 42
    precondition(model.showsNowPlaying)
    for playing in [false, true] {
        model.playing = playing
        model.showNormalNotch()
        precondition(!model.showsNowPlaying && model.musicAppOpen && model.expanded)
        precondition(model.playing == playing && model.pos == 42)
        model.expanded = false
        model.title = "Next Track"
        model.expanded = true
        model.page = .clipboard
        model.page = .home
        precondition(!model.showsNowPlaying)
        model.openNowPlaying()
        precondition(model.showsNowPlaying && model.playing == playing && model.pos == 42)
    }
    model.showNormalNotch()
    model.musicAppOpen = false
    model.musicAppOpen = true
    precondition(model.showsNowPlaying)
    let reveal = (0...100).map { IslandFaceReveal(progress: Double($0) / 100).visibility }
    precondition(NSImage(systemSymbolName: "arrow.down.right.and.arrow.up.left", accessibilityDescription: nil) != nil)
    precondition(reveal[0...87].allSatisfy { $0 == 0 } && reveal.last == 1)
    precondition(reveal == reveal.sorted() && reveal[88] > 0 && reveal[88] < 0.5)
    print("PASS synchronized view reveal and navigation without playback changes")
}

private func checkYouTubeMusic() {
    for path in ["https://music.youtube.com/", "https://music.youtube.com/manifest.webmanifest"] {
        precondition(YouTubeMusicApp.isMusicURL(URL(string: path)))
    }
    for path in ["https://www.youtube.com/", "http://music.youtube.com", "https://music.youtube.com.example.org/",
                 "https://music.youtube.com@example.org/", "https://music.youtube.com:4321/"] {
        precondition(!YouTubeMusicApp.isMusicURL(URL(string: path)))
    }
    precondition(YouTubeSong.times("0:00 / 3:38")?.duration == 218)
    precondition(YouTubeSong.times(" 1:02:03 / 1:30:00 ")?.position == 3723)
    for invalid in ["", "2:73 / 9:00", "0:00 / 0:00", "1:00 / 0:56", "Live", "Likes • 2K"] {
        precondition(YouTubeSong.times(invalid) == nil)
    }
    precondition(YouTubeSong.playingState("Play") == false && YouTubeSong.playingState("Pause (k)") == true)
    precondition(YouTubeSong.playingState("Open player page") == nil)
    precondition(YouTubeSong.sliderValue(seconds: 41, duration: 82, maximum: 1) == 0.5)
    precondition(YouTubeSong.sliderValue(seconds: 220, duration: 200, maximum: 100) == 100)
    precondition(YouTubeSong.sliderValue(seconds: 20, duration: 300, maximum: 300) == 20)
    precondition(YouTubeSong.sliderValue(seconds: .nan, duration: 200, maximum: 1) == nil)
    let song = YouTubeSong(title: "Sample Artist - Evening", artist: "Sample Artist • Example", playing: true,
                           position: 12, duration: 185)!
    precondition(song.title == "Evening" && song.artist == "Sample Artist")
    precondition(song.track().app == MusicPlayer.youtube.rawValue)
    print("PASS YouTube Music origin, track metadata, playback state, seeking and player priority")

    func cover(_ link: String) -> YouTubeCover? { YouTubeCover(link: URL(string: link)) }
    let album = cover("https://music.youtube.com/browse/MPREb_Album-1?feature=share#queue")!
    precondition(album.isAlbum && album.url.absoluteString == "https://music.youtube.com/browse/MPREb_Album-1")
    precondition(cover("https://music.youtube.com/playlist?list=OLAK5uy_123&index=9")?.url.query == "list=OLAK5uy_123")
    let video = cover("https://music.youtube.com/watch?list=private&v=aA0bB1cC2-_")!
    precondition(!video.isAlbum && video.url.absoluteString == "https://i.ytimg.com/vi/aA0bB1cC2-_/hqdefault.jpg")
    for other in ["https://music.youtube.com/channel/MPREUnknown", "https://music.youtube.com/playlist?list=private",
                  "https://music.youtube.com/browse/MPREb_123%2fwrong", "https://music.youtube.com/watch?v=short",
                  "https://music.youtube.com.example.com/browse/MPREb_Album-1", "https://music.youtube.com/"] {
        precondition(cover(other) == nil)
    }
    let image = "https://yt3.googleusercontent.com/album=w544-h544"
    let meta = #"<meta property="og:image:width" content="544"><meta property="og:image" content="\#(image)">"#
    precondition(YouTubeCover.imageURL(in: meta)?.absoluteString == image)
    precondition(YouTubeCover.imageURL(in: "<META content='\(image)?a=1&amp;b=2' property='og:image'>")?.query == "a=1&b=2")
    for unsafe in ["file:///tmp/picture", "http://i.ytimg.com/1", "https://yt3.googleusercontent.com.example.com/x",
                   "https://i.ytimg.com:8321/1", "https://i.ytimg.com@evil.example/x", "https://music.youtube.com/watch"] {
        precondition(YouTubeCover.imageURL(in: "<meta property='og:image' content='\(unsafe)'>") == nil)
    }
    let first = song.track()
    let next = YouTubeSong(title: "Next song", artist: "Sample Artist", playing: true, position: 0, duration: 191,
                           album: "Album", cover: album)!.track()
    precondition(next.album == "Album" && next.youtubeCover == album)
    var handoff = YouTubeHandoff()
    precondition(handoff.resolve(nil, pid: 2, now: 0) == nil && !handoff.holding)
    precondition(handoff.resolve(first, pid: 2, now: 1)?.key == first.key)
    for t in [1.05, 1.15, 2.0, 3.7, 5.1] {
        let visible = handoff.resolve(nil, pid: 2, now: t)
        precondition(handoff.holding && visible?.sampledAt == first.sampledAt && visible?.key == first.key)
    }
    precondition(handoff.resolve(next, pid: 2, now: 5.15)?.key == next.key && !handoff.holding)
    precondition(handoff.resolve(nil, pid: 2, now: 5.20)?.youtubeCover == album)
    precondition(handoff.resolve(nil, pid: 2, now: 12.20) == nil && !handoff.holding)
    _ = handoff.resolve(first, pid: 2, now: 15)
    precondition(handoff.resolve(nil, pid: 3, now: 15.1) == nil && !handoff.holding)
    _ = handoff.resolve(next, pid: 3, now: 16)
    precondition(handoff.resolve(nil, pid: nil, now: 16.1) == nil && !handoff.holding)
    print("PASS YouTube Music album and video links, image origin, skip gaps, expiry and disconnects")
}

private func checkDisplayFit() {
    for (width, inset, cutout, scale) in [(1512, 32, 185, 2), (1728, 37, 212, 2),
                                           (1280, 27, 156, 2), (1800, 38, 220, 1)] {
        let display = CGRect(x: -width, y: 130, width: width, height: 900)
        let side = CGFloat(width - cutout) / 2
        let left = CGRect(x: display.minX, y: display.maxY - CGFloat(inset), width: side, height: CGFloat(inset))
        let right = left.offsetBy(dx: side + CGFloat(cutout), dy: 0)
        let g = Geo.measured(frame: display, top: CGFloat(inset), left: left, right: right, scale: CGFloat(scale))
        precondition(g.notchW == CGFloat(cutout) && g.notchH == CGFloat(inset))
        precondition(g.center(on: display) == display.midX && g.coverSide < g.notchH)
        precondition(g.collapsedCover(on: display).boundingRect.maxX < left.maxX)
        precondition(g.cw < g.idleWidth && g.idleWidth < g.ow)
        let shift = Geo.measured(frame: display, top: CGFloat(inset),
                                 left: CGRect(x: 0, y: 0, width: side + 5, height: 28),
                                 right: CGRect(x: 0, y: 0, width: side - 5, height: 28), scale: CGFloat(scale))
        precondition(shift.center(on: display) == display.midX + 5 && shift.notchW == CGFloat(cutout))
    }
    let plain = Geo.measured(frame: CGRect(x: 0, y: 0, width: 1024, height: 768),
                             top: 0, left: nil, right: nil, scale: 1)
    precondition(plain.notchW == 152 && plain.notchH == 32)
    let fallback = Geo.measured(frame: .zero, top: 32, left: .zero, right: nil, scale: .nan)
    precondition(fallback.notchW == 190 && fallback.notchH == 32)
    print("PASS scaled and offset cutouts, external displays, cover hit area and unavailable screen data")
}

private func checkPlayerPriority() {
    // Exhaust all closed, paused and playing combinations. The default
    // wins a tie, while the one playing source always remains in control.
    let players = MusicPlayer.allCases
    var count = 0
    for preferred in players {
        for current in [nil, .music, .spotify, .youtube] as [MusicPlayer?] {
            for mask in 0..<27 {
                let states = [mask % 3, mask / 3 % 3, mask / 9]
                let available = zip(players, states).filter { $0.1 > 0 }
                let live = available.filter { $0.1 == 2 }
                let eligible = (live.isEmpty ? available : live).map { $0.0 }
                let expected = eligible.first(where: { $0 == preferred })
                    ?? eligible.first(where: { $0 == current }) ?? eligible.first
                var reads: [MusicPlayer] = []
                let selection = Track.select(preferred: preferred, current: current) { player in
                    precondition(!reads.contains(player))
                    reads.append(player)
                    let state = states[players.firstIndex(of: player)!]
                    guard state > 0 else { return nil }
                    return Track(app: player.rawValue, title: "Sample", artist: "", playing: state == 2,
                                 pos: 10, dur: 240, key: player.rawValue + "|a")
                }
                precondition(selection?.app == expected?.rawValue && reads.first == preferred)
                if selection?.playing == true && expected == preferred { precondition(reads.count == 1) }
                count += 1
            }
        }
    }
    print("PASS \(count) player combinations including priority, pause, wake, fallback and return")
}

private func checkYouTubeSeeking() {
    let window = CGRect(x: -1280, y: -90, width: 1100, height: 800)
    let bar = CGRect(x: -1260, y: 610, width: 1000, height: 4)
    func timeline(_ seconds: Double, _ rect: CGRect? = nil) -> YouTubeTimeline? {
        YouTubeTimeline(seconds: seconds, duration: 200, bar: rect ?? bar, window: window)
    }
    precondition(timeline(0)?.point == CGPoint(x: -1259, y: 612))
    precondition(timeline(60.5)?.point == CGPoint(x: -957, y: 612))
    precondition(abs(timeline(60.5)!.position - 60.5) < 0.101)
    precondition(timeline(200)?.point == CGPoint(x: -261, y: 612))
    precondition(timeline(.nan) == nil && timeline(60, .zero) == nil)
    precondition(timeline(60, bar.offsetBy(dx: 180, dy: 0)) == nil)
    precondition(timeline(60, bar.offsetBy(dx: 0, dy: 110)) == nil)
    precondition(timeline(60, window) == nil && timeline(60, .infinite) == nil)
    precondition(timeline(60)?.events(windowID: 0, primaryHeight: 900) == nil)
    for height: CGFloat in [900, 1440] {
        let pair = timeline(60)!.events(windowID: 1_000_000, primaryHeight: height)!
        precondition(pair.down.type == .leftMouseDown && pair.up.type == .leftMouseUp)
        precondition(pair.down.getIntegerValueField(.mouseEventNumber) == pair.up.getIntegerValueField(.mouseEventNumber))
        for event in [pair.down, pair.up] {
            precondition(event.flags.contains(.maskCommand))
            precondition(event.flags.intersection([.maskControl, .maskShift, .maskAlternate]).isEmpty)
            precondition(event.getIntegerValueField(.mouseEventClickState) == 1)
            precondition(event.getIntegerValueField(.mouseEventWindowUnderMousePointer) == 1_000_000)
        }
    }
    let viewport = CGRect(x: -1000, y: 40, width: 989, height: 778)
    let toolbar = CGRect(x: -1000, y: 746, width: 977, height: 72)
    let target = CGRect(x: -1016, y: 731, width: 1009, height: 32)
    func targets(_ reported: CGRect?, _ player: CGRect?) -> [YouTubeTimeline] {
        YouTubeTimeline.candidates(seconds: 25, duration: 100, reported: reported, toolbar: player, window: viewport)
    }
    precondition(targets(target, toolbar).first?.point == CGPoint(x: -756, y: 747))
    let partlyClipped = CGRect(x: -1008, y: 731, width: 993, height: 32)
    precondition(targets(partlyClipped, toolbar).first?.point == CGPoint(x: -756, y: 747))
    precondition(targets(target.intersection(viewport), toolbar).first?.point == CGPoint(x: -756, y: 747))
    precondition(targets(nil, toolbar).first?.point == CGPoint(x: -756, y: 747))
    precondition(targets(.zero, nil).isEmpty && targets(nil, nil).isEmpty)
    precondition(targets(nil, viewport).isEmpty)
    precondition(targets(target.offsetBy(dx: 2000, dy: 0), nil).isEmpty)
    precondition(targets(target, toolbar).allSatisfy { viewport.contains($0.point) })
    let attempts = targets(target, toolbar)
    let reference = attempts[0].point
    let vertical = YouTubeTimeline.verified(attempts, current: 25) {
        $0.x == reference.x && $0.y == reference.y + 7
    }
    precondition(vertical?.point.x == reference.x && vertical?.position == attempts[0].position)
    let alternate = YouTubeTimeline.verified(attempts, current: 75, alternate: true) {
        $0.x == reference.x && ($0.y == reference.y || $0.y == reference.y + 14)
    }
    precondition(alternate?.point.y == reference.y + 14 && alternate?.position == attempts[0].position)
    precondition(YouTubeTimeline.verified(attempts, current: 75, alternate: true) { _ in false } == nil)
    let neighbor = YouTubeTimeline.verified([attempts[0]], current: 75) { $0.x == reference.x + 1 }
    precondition(neighbor != nil && abs(neighbor!.position - 25) < 0.2)
    precondition(YouTubeTimeline.verified(attempts, current: 25) { _ in false } == nil)
    let longRecording = YouTubeTimeline(seconds: 430, duration: 6600, bar: toolbar, window: viewport)!
    precondition(YouTubeTimeline.verified([longRecording], current: 5) { $0.x != longRecording.point.x } == nil)
    let toggle = CGRect(x: -936, y: 758, width: 48, height: 48)
    let inferred = YouTubeTimeline.candidates(seconds: 25, duration: 100, reported: nil,
                                              toolbar: nil, window: viewport, playButton: toggle)
    precondition(inferred.first?.point == CGPoint(x: -753, y: 747))
    let slider = YouTubeSeek(key: "A", target: 61.85, delivery: .slider, sentAt: 100)
    let click = YouTubeSeek(key: "A", target: 61.85, delivery: .timeline(position: 61.8), sentAt: 100)
    precondition(click.delivery.status == "timeline" && slider.delivery.status == "slider")
    var t = Track(app: MusicPlayer.youtube.rawValue, title: "Sample", artist: "Demo",
                  playing: true, pos: 10, dur: 200, key: "A")
    precondition(slider.response(to: t, holding: false, now: 100.15) == .waiting)
    precondition(slider.response(to: t, holding: false, now: 100.5) == .tryTimeline)
    precondition(slider.response(to: t, holding: true, now: 100.5) == .waiting)
    precondition(slider.response(to: t, holding: false, now: 120) == .failed)
    precondition(click.response(to: t, holding: false, now: 100.5) == .waiting)
    precondition(click.response(to: t, holding: false, now: 103) == .failed)
    precondition(click.response(to: nil, holding: false, now: 100.2) == .cancelled)
    t.pos = 61
    precondition(click.response(to: t, holding: true, now: 100.1) == .waiting)
    precondition(click.response(to: t, holding: false, now: 100.1) == .confirmed)
    let anchor = YouTubeSeek.Anchor(request: click, sample: t)
    precondition(anchor.position(for: t, at: t.sampledAt) == 61.85)
    precondition(anchor.position(for: t, at: t.sampledAt.addingTimeInterval(0.3))! > 62)
    precondition(anchor.position(for: t, at: t.sampledAt.addingTimeInterval(2)) == nil)
    t.playing = false
    precondition(anchor.position(for: t, at: t.sampledAt) == nil)
    let pause = YouTubeSeek.Anchor(request: click, sample: t)
    precondition(pause.position(for: t, at: t.sampledAt.addingTimeInterval(120)) == 61.85)
    let boundary = YouTubeSeek(key: "A", target: 44.11, delivery: .timeline(position: 43.96), sentAt: 100)
    t.pos = 43
    precondition(boundary.response(to: t, holding: false, now: 100.12) == .confirmed)
    precondition(YouTubeSeek.Anchor(request: boundary, sample: t).position(for: t, at: t.sampledAt) == 44.11)
    let exact = YouTubeSeek(key: "A", target: 44, delivery: .timeline(position: 44), sentAt: 100)
    precondition(exact.response(to: t, holding: false, now: 100.12) == .waiting)
    t.pos = 42
    precondition(boundary.response(to: t, holding: false, now: 100.12) == .waiting)
    t.pos = 12
    precondition(pause.position(for: t, at: t.sampledAt) == nil)
    t.key = "B"
    precondition(click.response(to: t, holding: false, now: 100.3) == .cancelled)
    checkYouTubeLanding()
    print("PASS YouTube seek confirmation, read-only fallback, fractional lyrics, pause, gaps and window bounds")
}

private func checkYouTubeLanding() {
    var sample = Track(app: MusicPlayer.youtube.rawValue, title: "Test", artist: "Demo",
                       playing: true, pos: 20, dur: 240, key: "A")
    let jump = YouTubeSeek(key: "A", target: 80.5, delivery: .timeline(position: 80.6, origin: 20), sentAt: 0)
    precondition(jump.response(to: sample, holding: false, now: 0.12) == .waiting)
    sample.pos = 21
    precondition(jump.response(to: sample, holding: false, now: 1.20) == .retryTimeline)
    var secondClick = jump
    secondClick.retried = true
    precondition(secondClick.response(to: sample, holding: false, now: 0.4) == .waiting)
    precondition(secondClick.response(to: sample, holding: false, now: 6.6) == .failed)
    var buffering = jump
    buffering.sawBuffering = true
    precondition(buffering.response(to: sample, holding: false, now: 0.55) == .waiting)
    sample.pos = 80
    precondition(secondClick.response(to: sample, holding: false, now: 0.12) == .confirmed)
    precondition(buffering.response(to: sample, holding: false, now: 0.59) == .confirmed)
    sample.pos = 21
    precondition(jump.response(to: sample, holding: false, now: 1.1) == .waiting)
    sample.pos = 77
    precondition(jump.response(to: sample, holding: true, now: 0.25) == .waiting)
    precondition(jump.response(to: sample, holding: true, now: 1.4) == .waiting)
    precondition(jump.response(to: sample, holding: true, now: 3.1) == .waiting)
    precondition(jump.response(to: sample, holding: true, now: 6.6) == .cancelled)
    precondition(buffering.response(to: sample, holding: true, now: 5.65) == .waiting)
    sample.pos = 80
    precondition(buffering.response(to: sample, holding: false, now: 5.9) == .confirmed)
    sample.pos = 77
    precondition(jump.response(to: sample, holding: false, now: 0.05) == .waiting)
    guard case .correct(let delta) = jump.response(to: sample, holding: false, now: 0.12) else {
        preconditionFailure("Expected a correction for an early landing")
    }
    precondition((3...3.2).contains(delta))
    let retry = YouTubeSeek(key: "A", target: 80.5, delivery: .timeline(position: 83.6, origin: 77),
                            sentAt: 0, adjustment: delta, corrected: true)
    precondition(retry.response(to: sample, holding: false, now: 0.4) == .waiting)
    precondition(retry.response(to: sample, holding: false, now: 0.5) == .moved)
    precondition(retry.response(to: sample, holding: false, now: 1.1) == .moved)
    sample.pos = 80
    precondition(jump.response(to: sample, holding: false, now: 1.28) == .confirmed)
    precondition(retry.response(to: sample, holding: false, now: 0.08) == .confirmed)
    let anchor = YouTubeSeek.Anchor(request: retry, sample: sample)
    sample.pos = 81
    precondition(anchor.position(for: sample, at: sample.sampledAt.addingTimeInterval(0.85))! > 81.3)
    sample.pos = 85
    precondition(retry.response(to: sample, holding: false, now: 0.6) == .moved)
    precondition(anchor.position(for: sample, at: sample.sampledAt.addingTimeInterval(0.9)) == nil)
    sample.playing = false
    sample.pos = 82
    var lyric = jump
    lyric.lineEnd = 83
    precondition(lyric.response(to: sample, holding: false, now: 0.15) == .moved)
    lyric.lineEnd = 81
    precondition(lyric.response(to: sample, holding: false, now: 0.15) == .correct(-2))
    sample.pos = 85
    let backwards = YouTubeSeek(key: "A", target: 80.5, delivery: .timeline(position: 80.4, origin: 165), sentAt: 0)
    precondition(backwards.response(to: sample, holding: false, now: 0.15) == .correct(-5))
    sample.pos = 135
    precondition(backwards.response(to: sample, holding: false, now: 0.2) == .waiting)
    sample.key = "B"
    precondition(backwards.response(to: sample, holding: false, now: 0.3) == .cancelled)
    let learned = YouTubeSeek.Calibration(key: "A", at: 80.5, correction: delta)
    precondition(learned.adjustment(for: 80.5, key: "A") == delta)
    precondition(learned.adjustment(for: 80.5, key: "B") == 0)
    precondition(learned.adjustment(for: 12, key: "A") == 0)
    print("PASS early and late YouTube jumps, stale clocks, one correction, fractional continuity and song changes")
    print("PASS buffering beyond one second, blocked thumb recovery and completed jumps despite ignored corrections")
    print("PASS one targeted retry for a swallowed click, no repeat during buffering or after a real jump")
}

@MainActor private func checkMusicRepairs() {
    for label in ["Riproduci", "Reproduzir", "재생", "Afspelen"] {
        precondition(YouTubeSong.playingState(label) == false)
    }
    func recording(_ album: String, _ video: YouTubeCover? = nil) -> Track {
        YouTubeSong(title: "Sample", artist: "Singer", playing: false, position: 23, duration: 120,
                    album: album, recording: video)!.track()
    }
    precondition(recording("A").key != recording("B").key)
    let id = YouTubeCover(link: URL(string: "https://music.youtube.com/watch?v=TestVideo12"))!
    precondition(recording("", id).key == recording("A", id).key)
    let native = { (id: String) in Track.identity(player: "Music", id: id, title: "A",
                                                   artist: "B", album: "C", duration: 10) }
    precondition(native("012") != native("013"))
    var sample = recording("A")
    var nativeTrack = sample
    nativeTrack.resumeID = "012"
    let payload = NSAppleEventDescriptor.list()
    for (index, field) in ["012", nativeTrack.title, nativeTrack.artist, "Test\u{1F}text"].enumerated() {
        payload.insert(NSAppleEventDescriptor(string: field), at: index + 1)
    }
    precondition(PlayerReader.musicPayload(payload, for: nativeTrack)?.stringValue == "Test\u{1F}text")
    nativeTrack.resumeID = "013"
    precondition(PlayerReader.musicPayload(payload, for: nativeTrack) == nil)
    nativeTrack.resumeID = ""
    precondition(PlayerReader.musicPayload(payload, for: nativeTrack) != nil)
    nativeTrack.title += " (Live)"
    precondition(PlayerReader.musicPayload(payload, for: nativeTrack) == nil)
    print("PASS Music rejects late payloads from a different recording with the same title and artist")
    for method: YouTubeSeek.Delivery in [.timeline(position: 23.94, origin: 23), .slider] {
        let seek = YouTubeSeek(key: sample.key, target: 23.94, delivery: method, sentAt: 0, sliderOrigin: 23)
        precondition(seek.response(to: sample, holding: false, now: 0.1) == .waiting)
        precondition(seek.response(to: sample, holding: false, now: 0.9) != .confirmed)
        sample.pos = 23.94
        precondition(seek.response(to: sample, holding: false, now: 0.12) == .confirmed)
        sample.pos = 23
    }
    let repeated = Model.parseLRC("\u{FEFF}[00:01][00:03]One\n[00:03]Two\n[00:71]bad", duration: 5)
    precondition(repeated.map(\.text) == ["One", "One / Two"])
    for (title, artist) in [("Something", "Demo"), ("Thing (Live)", "Demo"), ("Thing", "Other")] {
        let row: [String: Any] = ["trackName": title, "artistName": artist, "duration": 10,
                                  "syncedLyrics": "[00:01]example"]
        precondition(Model.rankedLyrics([row], title: "Thing", artist: "Demo", album: "", duration: 10).isEmpty)
    }
    var grace = NativeReadGrace()
    precondition(grace.shouldHold(key: "1", at: 1) && grace.shouldHold(key: "1", at: 2.4))
    precondition(!grace.shouldHold(key: "1", at: 3.6) && grace.shouldHold(key: "2", at: 4))
    var retry = ArtworkRetry()
    retry.failed(at: 10)
    precondition(!retry.due(at: 10.25) && retry.due(at: 11))
    for i in 1...5 { retry.failed(at: 11 + Double(i)) }
    precondition(!retry.due(at: 1000))
    let model = Model(forLyricsCheck: ())
    var changes = 0
    let observe = model.objectWillChange.sink { changes += 1 }
    defer { observe.cancel() }
    for _ in 0..<10 { model.applyForLyricsCheck(nil) }
    precondition(changes == 0)
    sample.app = "Fixture"
    sample.musicLyrics = "[00:01]One\n[00:23.12]Two"
    sample.playing = true
    model.applyForLyricsCheck(sample)
    let leading = model.lyricPosition(at: sample.sampledAt)
    sample.playing = false
    model.applyForLyricsCheck(sample)
    precondition(leading > 23.12 && model.lyricPosition(at: Date()) == leading)
    changes = 0
    for _ in 0..<10 { model.applyForLyricsCheck(sample) }
    precondition(changes == 0)
    sample.pos = 24
    model.applyForLyricsCheck(sample)
    precondition(model.lyricPosition(at: Date()) == 24)
    sample.pos = 23
    model.applyForLyricsCheck(sample)
    precondition(model.lyricPosition(at: Date()) == 23 && model.lineIndex(at: Date()) == 0)
    sample.artist = "Revised artist"
    model.applyForLyricsCheck(sample)
    precondition(model.artist == sample.artist)
    sample.artFetched = true
    sample.art = NSImage(size: NSSize(width: 48, height: 48))
    model.applyForLyricsCheck(sample)
    precondition(model.art === sample.art)
    sample.artFetched = false
    sample.pos = 15
    model.applyForLyricsCheck(sample)
    precondition(model.lyricPosition(at: Date()) == 15)
    let original = model.lyrics
    precondition(!model.useLocalLyrics("[00:01]\n[00:02]   ") && model.lyrics == original)
    precondition(model.useLocalLyrics("[00:00]Local\n[00:12]Second"))
    precondition(model.lyrics.last?.text == "Second" && model.lyricsStatus.isEmpty)
    let bar = UUID(), otherBar = UUID()
    let firstKey = sample.key
    model.previewScrub(0.6, owner: bar, track: firstKey)
    model.previewScrub(nil, owner: otherBar, track: firstKey)
    precondition(model.scrubProgress == 0.6)
    model.previewScrub(nil, owner: bar, track: firstKey)
    precondition(model.scrubProgress == nil)
    model.previewScrub(0.6, owner: bar, track: firstKey)
    sample.key = "different recording"
    model.applyForLyricsCheck(sample)
    precondition(model.scrubProgress == nil)
    model.previewScrub(0.8, owner: bar, track: firstKey)
    precondition(model.scrubProgress == nil)
    model.previewScrub(0.4, owner: otherBar, track: sample.key)
    precondition(model.scrubProgress == 0.4)
    model.applyForLyricsCheck(nil)
    precondition(model.scrubProgress == nil)
    print("PASS short paused seeks, blank lyric imports and scrub cancellation across players")
    print("PASS distinct recordings, translated controls, seek evidence, LRC, cover retry, read grace, pause and zero duplicate player notifications")
}

@MainActor private func checkPlaybackBoundaries() {
    let model = Model(forLyricsCheck: ())
    var sample = Track(app: "Fixture", title: "Test", artist: "", playing: true, pos: 0, dur: 12,
                       key: "first", musicLyrics: "[00:00]one two\n[00:08]next line")
    model.applyForLyricsCheck(sample)
    precondition(model.displayedPosition(at: sample.sampledAt.addingTimeInterval(-10)) == 0)
    let line = model.lyrics[0]
    precondition(model.stillShowing(line, at: 0, track: sample.key))
    model.tapWord(at: sample.sampledAt.addingTimeInterval(0.5))
    precondition(model.take != nil)
    sample.pos = 1
    model.applyForLyricsCheck(sample)
    precondition(model.take != nil)
    sample.pos = 9
    model.applyForLyricsCheck(sample)
    precondition(model.take == nil)
    sample.playing = false
    sample.pos = 39
    model.applyForLyricsCheck(sample)
    precondition(model.displayedPosition(at: .now) == sample.dur && model.clock.remaining == 0)
    sample.pos = -3
    model.applyForLyricsCheck(sample)
    precondition(model.displayedPosition(at: .now) == 0 && model.clock.remaining == 12)
    sample.key = "second"
    model.applyForLyricsCheck(sample)
    precondition(!model.stillShowing(line, at: 0, track: "first"))
    precondition(model.stillShowing(line, at: 0, track: sample.key))
    precondition(model.useLocalLyrics("[00:00]replacement"))
    precondition(!model.stillShowing(line, at: 0, track: sample.key))
    precondition(!model.stillShowing(line, at: 1, track: sample.key))
    print("PASS bounded playback positions, external seek during timing and stale line actions")
}

@MainActor private func checkCoverChanges() {
    // Complete requests out of order, including one after the player quits.
    var pending: [CheckedContinuation<NSImage, Never>] = []
    @MainActor func load(_ source: YouTubeCover) async -> NSImage {
        await withCheckedContinuation { pending.append($0) }
    }
    let model = Model(coverLoader: load)
    func sample(_ title: String, _ album: String) -> Track {
        let cover = YouTubeCover(link: URL(string: "https://music.youtube.com/browse/MPREb_\(album)"))!
        var t = YouTubeSong(title: title, artist: "Sample Artist", playing: false, position: 0, duration: 120,
                            album: album, cover: cover)!.track()
        t.musicLyrics = "[00:01]Test"
        return t
    }
    func settle(_ ready: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(0.15)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } while !ready() && Date() < end
    }
    let late = NSImage(size: NSSize(width: 48, height: 48))
    let current = NSImage(size: NSSize(width: 50, height: 50))
    model.applyForLyricsCheck(sample("First", "One"))
    settle { pending.count == 1 }
    model.applyForLyricsCheck(sample("Second", "Two"))
    settle { pending.count == 2 }
    precondition(pending.count == 2 && model.title == "Second" && !model.playing)
    pending[1].resume(returning: current)
    settle { model.art === current }
    pending[0].resume(returning: late)
    model.applyForLyricsCheck(sample("Third", "Two"))
    settle()
    precondition(model.art === current && model.title == "Third" && pending.count == 2)
    model.applyForLyricsCheck(sample("Fourth", "Three"))
    settle { pending.count == 3 }
    precondition(pending.count == 3 && model.art === current)
    model.applyForLyricsCheck(nil)
    pending[2].resume(returning: late)
    settle()
    precondition(model.art == nil && !model.hasTrack)
    print("PASS late YouTube covers, same-album reuse and cancellation after quit")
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
    offFeed.report?(.live)
    restoredOff.stop()
    camera.stop()
    camera.stop()
    precondition(camera.preview == nil && feeds[0].stops == 1)
    permission = .authorized
    camera.open()
    feeds[0].report?(.live)
    precondition(camera.phase == .starting && feeds.count == 2)
    precondition(!camera.trackingEnabled && feeds[1].trackingStates == [false])
    feeds[1].report?(.live)
    camera.toggleTracking()
    precondition(camera.trackingEnabled && feeds[1].trackingStates == [false, true])
    let onFeed = TestCameraFeed()
    let restoredOn = IslandCamera(authorization: { .authorized }, preferences: UserDefaults(suiteName: suite)!, makeFeed: { onFeed })
    precondition(restoredOn.trackingEnabled)
    onFeed.supportsTracking = false
    restoredOn.open()
    onFeed.report?(.live)
    precondition(restoredOn.phase == .live && restoredOn.preview != nil && !restoredOn.trackingAvailable)
    restoredOn.toggleTracking()
    precondition(restoredOn.trackingEnabled && onFeed.trackingStates == [true])
    restoredOn.stop()
    feeds[1].report?(.missing)
    precondition(camera.phase == .missing && camera.preview == nil && feeds[1].stops == 1)
    camera.open()
    feeds[2].report?(.live)
    feeds[2].report?(.unavailable)
    precondition(camera.phase == .unavailable && camera.preview == nil && feeds[2].stops == 1)
    print("Passed camera permission, late response, stop, reopen, missing device and interruption checks.")
}

private func checkBeatRoutes() {
    var retry = BeatRetry()
    var time = 1.0
    for delay in [2.0, 4, 8, 16, 32, 60, 60, 60, 60] {
        precondition(retry.due(time))
        retry.failed(time)
        time += delay
        precondition(!retry.due(time - 0.1) && retry.due(time))
    }
    retry = BeatRetry()
    precondition(retry.due(0))
    print("PASS continued audio-tap retry after three misses, capped delay and route reset")
    let host = "com.apple.Safari.WebApp.test"
    let service = "com.apple.WebKit.GPU"
    let entries: [BeatRoute.Process] = [
        .init(object: 17, pid: 10, bundle: host, label: "YT Music"),
        .init(object: 42, pid: 35, bundle: service, label: "YT Music Graphics and Media"),
        .init(object: 42, pid: 35, bundle: service, label: "YT Music Graphics and Media"),
        .init(object: 56, pid: 59, bundle: service, label: "YT Music Graphics & Media"),
        .init(object: 64, pid: 62, bundle: host, label: ""),
        .init(object: 90, pid: 88, bundle: service, label: "Safari Graphics and Media"),
        .init(object: 21, pid: 36, bundle: service, label: "Other YT Music Graphics and Media"),
        .init(object: 25, pid: 37, bundle: "other", label: "YT Music Graphics and Media"),
        .init(object: 31, pid: 38, bundle: "com.apple.Music", label: "Music"),
        .init(object: 0, pid: 10, bundle: host, label: ""),
        .init(object: 3, pid: 0, bundle: host, label: "")
    ]
    func select(_ name: String, unique: Bool = true, bundle: String = host,
                owner: pid_t = 10, processes: [BeatRoute.Process] = entries) -> [UInt32] {
        BeatRoute.webObjects(owner: owner, bundle: bundle, name: name, unique: unique, processes: processes)
    }
    precondition(select("YT Music") == [17, 42, 56, 64])
    precondition(select("YT Music", unique: false) == [17, 64])
    precondition(select("") == [17, 64])
    precondition(select("YT Music", owner: 0).isEmpty)
    precondition(select("YT Music", bundle: service).isEmpty)
    precondition(select("YT Music", processes: []).isEmpty)
    precondition(select("YT Music", processes: [entries[5], entries[6], entries[7]]).isEmpty)
    print("PASS scoped YT Music audio selection, duplicate identities, missing routes and unrelated apps")
}

@MainActor private func checkFullScreenBackdrop() {
    let model = Model(forLyricsCheck: ())
    // Keep these synthetic tracks out of the real players' resume preferences.
    model.startingPlayer = true
    model.musicAppOpen = true
    for player in MusicPlayer.allCases {
        var track = Track(app: player.rawValue, title: "Sample", artist: "Demo",
                          playing: true, pos: 0, dur: 70, key: player.rawValue)
        track.musicLyrics = "[00:00.00]Example"
        model.applyForLyricsCheck(track)
        model.expanded = true
        model.openNowPlaying()
        func source(_ study: Bool = false, reduced: Bool = false) -> MusicPlayer? {
            model.beatSource(studyOpen: study, reduceMotion: reduced)
        }
        precondition(source() == player && source(true) == nil)
        let cover = AlbumPalette(wash: .purple, edge: .teal, accent: .white)
        model.palette = cover
        model.showNormalNotch()
        precondition(model.glassPalette(studyOpen: false) == cover && source() == nil)
        precondition(model.glassPalette(studyOpen: true) == .graphite)
        model.page = .clipboard
        precondition(model.glassPalette(studyOpen: false) == .graphite)
        model.page = .home
        model.playing = false
        precondition(model.glassPalette(studyOpen: false) == .graphite)
        model.openNowPlaying()
        precondition(model.glassPalette(studyOpen: false) == cover && source() == nil)
        model.playing = true
        model.fullScreen = true
        model.expanded = false
        precondition(source() == nil)
        model.showNormalNotch()
        model.expanded = true
        precondition(source() == nil)
        model.openNowPlaying()
        precondition(source() == player && source(reduced: true) == nil)
        model.playing = false
        precondition(source() == nil)
        model.expanded = false
        model.fullScreen = false
        model.playing = true
        precondition(source() == nil)
        model.expanded = true
        precondition(source() == player)
    }
    func render<V: View>(_ view: V, width: Int = 640, height: Int = 420) -> [UInt8] {
        let renderer = ImageRenderer(content: view.frame(width: CGFloat(width), height: CGFloat(height)))
        let image = renderer.cgImage!
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        buffer.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return buffer
    }

    // Only a new cover or palette should change the full-screen background.
    model.fullScreen = true
    model.expanded = false
    model.palette = AlbumPalette(wash: .red, edge: .blue, accent: .white)
    func backdrop() -> [UInt8] {
        render(AlbumBackdrop(art: model.art, palette: model.palette, compact: false))
    }
    let first = backdrop()
    // Gradient dithering can vary slightly across independent SwiftUI renders.
    func difference() -> (mean: Double, peak: Int) {
        let next = backdrop()
        var sum = 0, peak = 0
        for i in first.indices {
            let delta = abs(Int(first[i]) - Int(next[i]))
            sum += delta
            peak = max(peak, delta)
        }
        return (Double(sum) / Double(first.count), peak)
    }
    model.pos = 30
    let seek = difference()
    model.playing = false
    let pause = difference()
    model.palette = .silver
    let changed = difference()
    for delta in [seek, pause] {
        precondition(delta.mean < 0.5 && delta.peak <= 4, "Unexpected backdrop change: \(delta)")
    }
    // Leave room for the extra dark overlay in Increase Contrast mode.
    precondition(changed.mean > 2 && changed.peak > 15)
    model.applyForLyricsCheck(nil)

    // Even the brightest cover should leave the active line legible.
    let white = ImageRenderer(content: Color.white.frame(width: 128, height: 128)).nsImage!
    for compact in [false, true] {
        let view = AlbumBackdrop(art: white, palette: .silver, compact: compact)
        let width = compact ? 320 : 640
        let pixels = render(view, width: width)
        let columns = compact ? 66..<264 : 280..<570
        for y in stride(from: 172, through: 248, by: 4) {
            precondition(columns.allSatisfy { pixels[4 * (y * width + $0)] < 144 })
        }
    }
    print("PASS static full-screen album colors, bright cover contrast and beat analysis only for the expanded island")
}

private func checkBeatResponse() {
    let peak = BeatLevels(impact: 1, glow: 1, detail: 1).forGlass
    let quiet = BeatLevels(impact: 0.2).forGlass
    precondition((0.46...0.5).contains(peak.impact))
    precondition((0.55...0.65).contains(peak.glow) && (0.5...0.6).contains(peak.detail))
    precondition((0.06...0.08).contains(quiet.impact) && quiet.impact < 0.2 * peak.impact)
    precondition(BeatLevels().forGlass.impact == 0)

    // A stereo test tone with opposite polarity would cancel when mixed to mono.
    for (frames, rate) in [(128, 44_100.0), (480, 48_000.0), (1024, 48_000.0), (512, 96_000.0)] {
        var detector = BeatDetector()
        var frame = 0
        var latest = BeatLevels()
        var samples = [Float](repeating: 0, count: frames * 2)
        @discardableResult
        func play(frequency: Double, seconds: Double, gain: Double = 0.14) -> Double {
            var peak = 0.0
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
                    if let reading = detector.consume(&input, rate: rate) {
                        latest = reading
                        peak = max(peak, reading.forGlass.impact)
                    }
                }
            }
            return peak
        }
        play(frequency: 100, seconds: 0.03)
        precondition((0.4...0.8).contains(latest.impact))
        play(frequency: 100, seconds: 1)
        precondition(latest.impact < 0.05 && latest.glow > 0.5)
        play(frequency: 0, seconds: 2)
        precondition(latest.glow < 0.01)
        play(frequency: 3000, seconds: 0.1)
        precondition(latest.impact < 0.05 && latest.glow > 0.2 && latest.detail > 0.6)
        play(frequency: 0, seconds: 1)
        for _ in 0..<3 {
            play(frequency: 61, seconds: 0.06, gain: 0.006)
            precondition((0.02...0.20).contains(latest.impact))
            let gap = latest.fading(after: 1)
            precondition(gap.impact < 0.01 && gap.glow < 0.03 && gap.detail < 0.01)
            play(frequency: 0, seconds: 0.38)
            precondition(latest.impact < 0.2)
        }
        play(frequency: 33, seconds: 1.1)
        precondition(latest.impact < 0.08 && latest.glow > 0.6)
        play(frequency: 0, seconds: 1)
        func kick(_ gain: Double) -> Double {
            let peak = play(frequency: 65, seconds: 0.065, gain: gain)
            play(frequency: 0, seconds: 0.30)
            return peak
        }
        let heavy = kick(0.50), light = kick(0.05), medium = kick(0.20), repeatHeavy = kick(0.50)
        precondition(heavy > 0.29 && heavy <= 0.48)
        precondition(light > 0.025 && light * 1.8 < medium && medium * 1.4 < repeatHeavy)
        precondition(abs(repeatHeavy - heavy) < 0.06)
        precondition(kick(0.0001) < 0.06)
        precondition(kick(0.0) < 0.01)
    }
    print("Passed light, medium and heavy accents, sustained bass, silence and treble at four buffer sizes.")
}

@MainActor private func checkLargeCovers() {
    // Exercise the same worker as the two network players without a real account.
    let data: Data = autoreleasepool {
        let source = CGContext(data: nil, width: 3000, height: 3000, bitsPerComponent: 8, bytesPerRow: 12000,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        source.setFillColor(CGColor(srgbRed: 0.1, green: 0.35, blue: 0.95, alpha: 1))
        source.fill(CGRect(x: 0, y: 0, width: 3000, height: 3000))
        return NSBitmapImageRep(cgImage: source.makeImage()!).representation(using: .png, properties: [:])!
    }
    var done = false
    Task { @MainActor in
        for side in [840, 640] {
            let asset = await CoverAsset.prepare(data, side: side, minimum: 48)
            let frame = asset?.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            precondition(frame?.width == side && frame?.height == side)
            precondition(asset?.palette != .graphite && asset?.palette != .silver)
        }
        let invalid = await CoverAsset.prepare(Data())
        precondition(invalid == nil)
        let superseded = Task { @MainActor in await CoverAsset.prepare(data) }
        superseded.cancel()
        let late = await superseded.value
        precondition(late == nil)
        done = true
    }
    let end = Date().addingTimeInterval(4)
    while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    precondition(done)
    print("PASS 3000px background cover preparation at both player sizes, palette, invalid images and cancellation")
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
    let meter = NSColor(two.meter).usingColorSpace(.sRGB)!
    precondition(meter.brightnessComponent < accent.brightnessComponent && meter.blueComponent > 0.65)
    precondition(abs(meter.hueComponent - accent.hueComponent) < 0.02 && meter.saturationComponent > accent.saturationComponent)
    precondition(mono.meter != .white && palette(yellow, yellow).meter != two.meter)
    print("Passed artwork palette, darker matching meter, complementary colors, transparency and monochrome checks.")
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
    func awaitLogin() {
        let deadline = Date().addingTimeInterval(1)
        while reopened.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(!reopened.busy)
    }
    reopened.draft = "Keep this draft"
    reopened.setModels(choices)
    reopened.connect { _, _ in throw ChatIssue.expired }
    awaitLogin()
    precondition(reopened.models.isEmpty && reopened.selection.isEmpty && reopened.needsSignIn)
    reopened.connect { _, _ in preconditionFailure("Canceled sign-in should never open the browser") }
    reopened.stop()
    awaitLogin()
    precondition(reopened.setupState == .reconnect && reopened.issue == .expired)
    reopened.connect { _, _ in throw ChatIssue.unavailable }
    awaitLogin()
    precondition(reopened.setupState == .reconnect && reopened.issue == .unavailable)
    precondition(reopened.needsSignIn && !reopened.canSend && reopened.draft == "Keep this draft")
    print("PASS canceled and failed reconnects preserve the draft and keep rejected sessions blocked")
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
    precondition(IslandPage.chat.isPrivate && IslandPage.camera.isPrivate && IslandPage.clipboard.isPrivate)
    chat.question = "Previous question"
    chat.incoming = "A partial answer"
    let streamingID = chat.visibleExchanges.last!.id
    chat.finishReply(interrupted: true)
    precondition(chat.draft == "Keep this draft" && chat.history.last?.id == streamingID)
    precondition(chat.history.last!.interrupted && chat.history.last?.answer == "A partial answer")
    chat.draft = ""
    chat.question = "Stopped before receiving text"
    chat.finishReply(interrupted: true)
    precondition(chat.history.count == 2 && chat.draft == "Stopped before receiving text")
    var follow = ChatScroll()
    follow.moved(away: 80, by: 0, growth: 80)
    precondition(follow.shouldFollow(selected: false))
    precondition(!follow.shouldFollow(selected: true))
    precondition(!follow.shouldFollow(selected: false)) // Latest stays available after a selection.
    follow.moved(away: 0, by: 80, growth: 0)
    precondition(follow.shouldFollow(selected: false))
    follow.moved(away: 100, by: -100, growth: 0)
    follow.moved(away: 180, by: 0, growth: 80)
    precondition(!follow.shouldFollow(selected: false))
    follow.moved(away: 1, by: 179, growth: 0)
    precondition(follow.shouldFollow(selected: false))
    let history = (0...6).map { ChatExchange(question: String($0), answer: "answer") }
    let body = try ChatAPI.payload("new question", history: history + chat.history, model: "sample")
    let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
    let input = json["input"] as! [[String: String]]
    precondition(input.count == 9 && input.first?["content"] == "3" && input.last?["content"] == "new question")
    precondition(json["stream"] as? Bool == true && json["store"] as? Bool == false)
    for i in 1...65 {
        chat.question = String(i)
        chat.incoming = "reply"
        chat.finishReply(interrupted: false)
    }
    precondition(chat.history.count == IslandChat.maxTurns && chat.history.last?.question == "65" && chat.trimmed)
    for _ in 1...6 {
        chat.question = "New"
        chat.incoming = String(repeating: "🟢", count: 32_768)
        chat.finishReply(interrupted: false)
    }
    precondition(chat.history.count == 2 && chat.history.reduce(0) { $0 + $1.bytes } <= IslandChat.byteLimit)
    chat.clear()
    precondition(chat.history.isEmpty && !chat.trimmed && chat.draft.isEmpty)
    print("PASS chat lock, preserved drafts, interrupted replies excluded from context, manual scroll and both history bounds")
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
            content = #"{"models":[{"slug":"hidden","visibility":"hide"},{"slug":"","visibility":"list"},{"slug":"  ","visibility":"list"},{"slug":"example","visibility":"list","display_name":"Example"},{"slug":"example","visibility":"list"}]}"#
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
    do {
        let prompt = TestPosition()
        let asleep = IslandWeather(prefs: preferences, location: prompt, session: transport,
                                   locationTimeout: .seconds(1), promptTimeout: .milliseconds(35))
        asleep.select(nil)
        precondition(asleep.phase == .asking)
        asleep.prepareForSleep()
        prompt.authorization = .authorizedAlways
        prompt.onEvent?(.permissionChanged)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        precondition(prompt.fixes == 0)
        asleep.resume(after: 0.02)
        asleep.resume(after: 0.03)
        waitFor(.locating, on: asleep)
        precondition(prompt.fixes == 1)
        asleep.disable()
        print("PASS permission while asleep starts exactly one location lookup on wake")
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
    weather.refresh(force: true)
    source.onEvent?(.position(CLLocation(latitude: 44, longitude: -120)))
    precondition(weather.phase == .updating)
    source.authorization = .denied
    // Delay the delegate callback until the queued request has observed revocation.
    waitFor(.blocked)
    precondition(weather.conditions == nil && preferences.data(forKey: "weather.localReading") == nil)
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
