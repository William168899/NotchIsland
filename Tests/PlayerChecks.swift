import AppKit
import SwiftUI

// No lyrics, playback state or track titles leave the test process.
private final class LyricTransport: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.scheme == "https" && request.httpMethod == "GET")
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        var status = 200
        var reply: Any = []
        if url.host == "lrclib.net" {
            let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems ?? []
            let title = fields.first?.value?.replacingOccurrences(of: "Artist ", with: "") ?? url.path
            var row: [String: Any] = ["trackName": title, "artistName": "Artist", "duration": 150]
            switch title {
            case "Jay Chou Jay Chou's Bedtime Stories", "Jay Chou aMEI", "Jay Chou amei", "/api/get/12":
                row = ["id": 12, "trackName": "不該 (x aMei)", "artistName": "Jay Chou", "duration": 291.0,
                       "albumName": "Jay Chou's Bedtime Stories", "hasSyncedLyrics": true]
                if fields.isEmpty { row["syncedLyrics"] = "[00:04.00]測試文字" }
                else { precondition(url.path == "/api/v2/search") }
            case "Album", "Partner", "/api/get/13":
                row = ["id": 13, "trackName": "雨 (with Partner)", "artistName": "Artist", "duration": 150.0,
                       "albumName": "Album", "hasSyncedLyrics": true]
                if fields.isEmpty { row["syncedLyrics"] = "[00:06.00]Test recording" }
            case "Changed", "/api/get/14":
                row = ["id": 14, "trackName": "雨", "artistName": "Artist", "duration": 150.0,
                       "albumName": "Changed", "hasSyncedLyrics": true]
                if fields.isEmpty { row["artistName"] = "Other"; row["syncedLyrics"] = "[00:09.00]Incorrect" }
            case "不該":
                if fields.last?.value == "Jay Chou" {
                    row = ["trackName": "不該", "artistName": "Jay Chou", "duration": 291.46,
                           "albumName": "Jay Chou's Bedtime Stories", "syncedLyrics": "[00:04.00]測試文字"]
                } else {
                    row = ["trackName": "不该 (with aMEI)", "artistName": "周杰伦", "duration": 290,
                           "albumName": "周杰伦的床边故事", "syncedLyrics": "[00:02.10]測試文字"]
                }
            case "Video":
                row["plainLyrics"] = "Video fixture"
                row["duration"] = 142
                row["syncedLyrics"] = "[00:04.00]Other cut"
            case "Timed": row["syncedLyrics"] = "[00:04.00]Example cue"
            case "Plain": row["plainLyrics"] = "Preferred plain text"
            case "Instrumental": row["instrumental"] = true
            case "Unavailable": status = 503
            default: row["artistName"] = "Someone else"; row["plainLyrics"] = "Wrong match"
            }
            if fields.isEmpty { reply = row } else { reply = [row] }
        } else {
            precondition(url.host == "api.lyrics.ovh")
            switch url.path {
            case "/v1/Artist/Backup", "/v1/Artist/Unavailable": reply = ["lyrics": "  Example A\r\nExample B  "]
            case "/v1/Artist/اسمي": reply = ["lyrics": "نص تجريبي"]
            case "/v1/Artist/Blank": reply = ["lyrics": " \n\t"]
            case "/v1/Artist/Rain", "/v1/Artist/Absent", "/v1/Jay Chou/Shouldn't Be": status = 404
            case "/v1/Artist/Broken": status = 503
            case "/v1/Artist/Delayed":
                Thread.sleep(forTimeInterval: 0.06)
                reply = ["lyrics": "Old response"]
            default: preconditionFailure("Unexpected fallback request: \(url.path)")
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: reply))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor func checkPlayerDetails() {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [LyricTransport.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let model = Model(forLyricsCheck: (), lyricSession: session)
    func load(_ title: String, local: String = "", wait: Bool = true) {
        let track = Track(app: "", title: title, artist: "Artist", playing: false, pos: 45, dur: 150, key: title, musicLyrics: local)
        model.applyForLyricsCheck(track)
        if !wait { return }
        let deadline = Date().addingTimeInterval(2)
        while model.lyricsStatus.hasPrefix("Searching") && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        precondition(!model.lyricsStatus.hasPrefix("Searching"))
    }
    let encoded = LyricSearch.backupURL(artist: "A/B", title: "日 #1?+&")!
    precondition(encoded.absoluteString.contains("A%2FB/") && encoded.lastPathComponent == "日 #1?+&")
    precondition(encoded.fragment == nil && encoded.query == nil)
    precondition(LyricSearch.backupURL(artist: " ", title: "test") == nil)
    precondition(LyricSearch.backupURL(artist: "A", title: "..") == nil)
    load("Timed")
    precondition(model.lyrics.first?.time == 4 && model.plainLyrics.isEmpty)
    load("Plain")
    precondition(model.plainLyrics == "Preferred plain text")
    load("Local", local: "Local text")
    precondition(model.plainLyrics == "Local text")
    for title in ["Backup", "Unavailable"] {
        load(title)
        precondition(model.lyrics.isEmpty && model.plainLyrics == "Example A\nExample B" && model.lyricsStatus == "")
    }
    for title in ["Blank", "Absent", "Instrumental", "Broken"] {
        load(title)
        precondition(model.plainLyrics.isEmpty && model.lyrics.isEmpty && !model.lyricsStatus.isEmpty)
    }
    load("Delayed", wait: false)
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    load("Replacement", local: "[00:01]New cue")
    RunLoop.main.run(until: Date().addingTimeInterval(0.10))
    precondition(model.lyrics.first?.text == "New cue" && model.plainLyrics.isEmpty)
    let mixed = Model.parseLRC("[00:00]測試， 文字 ABC", duration: 5)[0]
    precondition(mixed.cues.map(\.text) == ["測", "試， ", "文", "字 ", "ABC", ""])
    print("PASS timed, local and plain lyric priority, encoded backup, outage, cancellation and mixed-script cues")

    checkInternationalSearch(Model(forLyricsCheck: (), lyricSession: session))

    for full in [false, true] {
        func focus(_ distance: Int, follow: Bool = true, clear: Bool = false) -> LyricFocus {
            LyricFocus(distance: distance, following: follow, full: full, size: full ? 42 : 17, clear: clear)
        }
        precondition(focus(0).blur == 0 && focus(0).opacity == 1)
        precondition(focus(1).blur > 0 && focus(1).opacity < focus(0).opacity)
        precondition(focus(6, follow: false).blur == 0 && focus(1, follow: false).opacity >= 0.8)
        precondition(focus(1, clear: true).blur == 0 && focus(3, clear: true).opacity >= 0.9)
        if full { precondition(focus(3).blur > focus(1).blur && focus(3).opacity < focus(1).opacity) }
    }
    print("PASS both lyric focus strengths, clear browsing and accessibility contrast")

    let handler = PlaybackScroll()
    let marker = PlaybackRegion.Marker()
    func send(_ x: CGFloat, _ phase: NSEvent.Phase = .changed, bar: Bool = true,
              y: CGFloat = 0, natural: Bool = true, momentum: Bool = false, canSkip: Bool = true,
              allowed: Bool = true) -> PlaybackScroll.Action {
        handler.route(model: model, bar: bar ? marker : nil, canSkip: canSkip, allowed: allowed,
                      phase: phase, momentum: momentum, precise: true, inverted: natural, x: x, y: y)
    }
    precondition(send(55, .began, bar: false) == .skip(.next))
    precondition(send(80) == .handled && model.scrubProgress == nil)
    _ = send(0, .ended)
    precondition(send(60, .began, bar: false, natural: false) == .skip(.previous))
    precondition(send(100, .began, bar: false, canSkip: false) == .pass)
    precondition(send(0, .began) == .pass)
    precondition(send(40, bar: false) == .handled && model.displayedPosition(at: .now) == 49)
    precondition(send(60) == .handled && model.displayedPosition(at: .now) == 55)
    precondition(send(0, .ended) == .seek(55) && model.scrubProgress == nil)
    precondition(send(110, momentum: true) == .pass && model.pos == 45)
    precondition(send(100, .began, natural: false, canSkip: false) == .handled)
    precondition(send(0, .ended) == .seek(35))
    precondition(send(30, .began, y: 45) == .pass && send(100) == .pass)
    precondition(send(-600, .began) == .handled && model.scrubProgress == 0)
    precondition(send(10) == .handled && send(0, .ended) == .seek(1))
    precondition(send(3000, .began) == .handled && model.scrubProgress == 1)
    precondition(send(0, .cancelled) == .pass && model.scrubProgress == nil)
    precondition(send(-100, .began) == .handled)
    precondition(send(0, .ended, allowed: false) == .pass && model.scrubProgress == nil)
    precondition(send(100, .began) == .handled)
    load("New", local: "[00:00]Test replacement")
    precondition(send(0, .ended) == .pass && model.scrubProgress == nil)
    precondition(send(100, .began) == .handled)
    marker.detach()
    precondition(model.scrubProgress == nil && send(0, .ended) == .pass)
    precondition(send(23, .began, bar: false) == .handled)
    load("Switched", local: "[00:01]Test")
    precondition(send(37, bar: false) == .pass && send(100, bar: false) == .pass)
    precondition(send(70, .began, bar: false) == .skip(.next))
    precondition(send(50, .began) == .handled)
    model.dur = 25
    precondition(send(0, .ended) == .seek(25) && model.scrubProgress == nil)
    print("PASS track changes cancel unfinished swipes and corrected durations bound seek targets")
    print("PASS timeline priority, physical directions, axis lock, edge reversal, one seek per pan, track changes and cancellation")

    // Route synthetic events only. Never write to a real speaker in tests.
    marker.kind = .volume
    func level(_ y: CGFloat, _ phase: NSEvent.Phase = .changed, x: CGFloat = 0,
               natural: Bool = true, precise: Bool = true, skip: Bool = true) -> PlaybackScroll.Action {
        handler.route(model: model, bar: phase.contains(.began) || phase.isEmpty ? marker : nil,
                      canSkip: skip, allowed: true, phase: phase, momentum: false,
                      precise: precise, inverted: natural, x: x, y: y)
    }
    precondition(level(-4, .began) == .handled && level(-4) == .volume(1))
    precondition(level(-42) == .volume(2) && level(16) == .volume(-2))
    precondition(level(0, x: 70) == .handled && level(0, .ended) == .handled)
    precondition(level(8, .began, natural: false) == .volume(1))
    precondition(level(-9, natural: false) == .volume(-1))
    precondition(send(0, y: 24, momentum: true) == .pass)
    precondition(level(30) == .pass)
    precondition(level(0, .began, x: 20) == .handled)
    precondition(level(3, x: 42) == .skip(.next) && level(45) == .handled)
    precondition(level(0, .began, x: -70) == .skip(.previous))
    precondition(level(0, .began, x: 70, skip: false) == .pass && level(54, skip: false) == .pass)
    precondition(level(15, .began, skip: false) == .volume(-1))
    precondition(level(1, [], natural: false, precise: false) == .volume(2))
    precondition(level(1, [], precise: false) == .volume(-2))
    precondition(level(-30, .began) == .volume(2))
    marker.detach()
    precondition(level(23) == .pass)
    precondition(send(0, .began, bar: false, y: 25) == .pass && level(22) == .pass)
    precondition(send(0, .began, allowed: false) == .pass && level(45) == .pass)
    precondition(model.scrubProgress == nil)
    print("PASS volume, wheel, both natural settings, vertical/horizontal lock and detached controls")
}

// All text in these network fixtures is synthetic. Catalog names are included
// to cover localized titles, guest artists and different versions of a song.
@MainActor private func checkInternationalSearch(_ model: Model) {
    func query(_ name: String, _ artist: String, _ album: String = "", length: Double = 291) -> LyricSearch {
        LyricSearch(title: name, artist: artist, album: album, duration: length)
    }
    let example = query("Shouldn’t Be (feat. a-mei)", "Jay Chou", "Jay Chou’s Bedtime Stories")
    let catalog = example.queries()
    let titles = catalog.compactMap { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value }
    precondition(titles.contains("Shouldn't Be") && titles.contains("Jay Chou Jay Chou's Bedtime Stories"))
    precondition(Set(catalog.map(\.url)).count == catalog.count)
    let encoded = query("C++ / 信 #2", "A+B").queries()[0].url.absoluteString
    precondition(encoded.contains("C%2B%2B") && encoded.contains("A%2BB") && encoded.contains("%23"))
    precondition(LyricMatch.titleBase("With or without") == "With or without")
    precondition(LyricMatch.guest(title: "Example (with Guest) [Official MV]", artist: "Artist") == "Guest")
    precondition(LyricMatch.sameTitle("不該 (with 張惠妹)", "不该 (with aMEI)"))
    precondition(LyricMatch.sameTitle("Bu Gai", "不該") && LyricMatch.sameArtist("周杰倫", "周杰伦"))
    precondition(!LyricMatch.sameTitle("Rain", "Rain (Live)"))
    precondition(!LyricMatch.sameTitle("Rain", "Rain (feat. X) [Live]"))
    precondition(!LyricMatch.sameTitle("雨", "雨 (現場版)"))
    precondition(!LyricMatch.sameTitle("Day", "A New Day"))
    precondition(!LyricMatch.sameArtist("A, Featured Artist", "B, Featured Artist"))
    precondition(!LyricMatch.sameArtist("First Name", "First Stranger"))
    let song: [String: Any] = ["trackName": "不該", "artistName": "Jay Chou", "albumName": "Jay Chou's Bedtime Stories",
                               "duration": 291.46, "syncedLyrics": "[00:00]Test"]
    func translated(_ rows: [[String: Any]], _ title: String = "Shouldn’t Be", _ duration: Double = 291) -> Bool {
        !LyricMatch.alternateRecording(rows, title: title, artist: example.artist, album: example.album,
                                       duration: duration).isEmpty
    }
    precondition(translated([song]))
    precondition(!translated([song], "Shouldn’t Be (Live)") && !translated([song], "Shouldn’t Be", 190))
    var conflict = song
    conflict["trackName"] = "別的歌曲"
    precondition(!translated([song, conflict]))
    conflict["albumName"] = "Other album"
    precondition(!translated([conflict]))
    conflict = song
    conflict["artistName"] = "Other Artist"
    precondition(!translated([conflict]))
    conflict = song
    conflict["trackName"] = "Other title"
    precondition(!translated([conflict]))

    for name in ["雨", "不該", "日差し", "봄날", "अक्षर", "مرحبا", "שלום", "ไทย", "ਮੀਂਹ", "நிலா",
                 "Заря", "Άνοιξη", "Saudade", "Μελωδία", "فردا", "Espejo", "Nhạc", "Ça va", "Björk", "ጤና", "বাংলা"] {
        let row: [String: Any] = ["artistName": "Artist", "trackName": name, "duration": 150.1]
        precondition(LyricMatch.matches(row, title: name, artist: "Artist", duration: 150))
        let url = query(name, "Artist").queries()[0].url
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first!.value!
        precondition(value == name, "Query lost its original script")
        let parsed = Model.parseLRC("[00:03.00]" + name, duration: 10)
        precondition(parsed.first?.text == name && parsed.first?.cues.map(\.text).joined() == name)
    }
    func apply(_ metadata: LyricSearch, key: String = UUID().uuidString) {
        let t = Track(app: "", title: metadata.title, artist: metadata.artist, playing: false, pos: 45,
                      dur: metadata.duration, key: key, album: metadata.album)
        model.applyForLyricsCheck(t)
        let end = Date().addingTimeInterval(4)
        while model.lyricsStatus.hasPrefix("Searching") && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(!model.lyricsStatus.hasPrefix("Searching"))
    }
    apply(query("Shouldn't Be", "Jay Chou"))
    precondition(model.lyrics.first?.time == 4)
    apply(query("Rain", "Artist", "Album", length: 150))
    precondition(model.lyrics.first?.time == 6)
    apply(query("Rain (feat. Partner)", "Artist", length: 150))
    precondition(model.lyrics.first?.time == 6)
    apply(query("Rain", "Artist", "Changed", length: 150))
    precondition(model.lyrics.isEmpty && model.plainLyrics.isEmpty)
    apply(example)
    precondition(model.lyrics.first?.text == "測試文字" && model.lyrics.first?.time == 4)
    apply(query("Shouldn't Be", "Jay Chou, aMEI"))
    precondition(model.lyrics.first?.time == 4)
    apply(query("不該 (with 張惠妹)", "周杰倫"))
    precondition(model.lyrics.first?.time == 2.1)
    apply(query("اسمي (feat. Guest)", "Artist", length: 150))
    precondition(model.plainLyrics == "نص تجريبي" && model.lyrics.isEmpty)
    apply(query("Video (Official Music Video)", "Artist", length: 150))
    precondition(model.plainLyrics == "Video fixture" && model.lyrics.isEmpty)
    apply(query("Rain", "Artist", length: 150), key: "album")
    precondition(model.lyrics.isEmpty)
    apply(query("Rain", "Artist", "Album", length: 150), key: "album")
    precondition(model.lyrics.first?.time == 6)
    apply(query("Shouldn't Be", ""), key: "late")
    precondition(model.lyrics.isEmpty)
    apply(query("Shouldn't Be", "Jay Chou", example.album), key: "late")
    precondition(model.lyrics.first?.time == 4)
    apply(query("Shouldn't Be", "Jay Chou", example.album, length: 0), key: "duration")
    precondition(model.lyrics.isEmpty)
    apply(query("Shouldn't Be", "Jay Chou", example.album), key: "duration")
    precondition(model.lyrics.first?.time == 4)
    print("PASS multilingual lookups, album and duet aliases, mixed scripts, late metadata, alternate cuts and ambiguous candidates")
}
