import Foundation

// Keep network work, matching and LRC parsing off the playback/UI actor.
// No player identifiers, file paths or account tokens go to the text service.
struct LyricSearch: Sendable {
    enum Result: Sendable {
        case timed([LyricLine])
        case plain(String)
        case unavailable
        case missing
    }

    private static let gate = LyricRequestGate()
    private static let userAgent = "Notcha v" +
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.1.0") +
        " (https://github.com/William168899/Notcha)"

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 12
        return URLSession(configuration: configuration)
    }()

    let title: String
    let artist: String
    let album: String
    let duration: Double

    static func backupURL(artist: String, title: String) -> URL? {
        // Encode each component separately, especially slashes, #, + and ?.
        func segment(_ value: String) -> String? {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean != ".", clean != "..", clean.utf8.count <= 512,
                  clean.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return clean.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
        }
        guard let name = segment(artist), let song = segment(title) else { return nil }
        return URL(string: "https://api.lyrics.ovh/v1/\(name)/\(song)")
    }

    private func data(_ url: URL, timeout: Double, using session: URLSession) async throws -> Data? {
        try Task.checkCancellation()
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 || http.statusCode == 400 { return nil }
        if url.host == "lrclib.net", [429, 503].contains(http.statusCode) {
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
            await Self.gate.pause(for: retry ?? (http.statusCode == 429 ? 60 : 1))
        }
        guard http.statusCode == 200, bytes.count <= 3_000_000 else { throw URLError(.badServerResponse) }
        return bytes
    }

    struct Query {
        let url: URL
        let canMatchTranslation: Bool
    }

    // Exact metadata first. Only a miss expands the search to other scripts,
    // release and guest credits. Never use artwork URLs or local identifiers.
    func queries() -> [Query] {
        let direct = Model.lyricQueries(title: title, artist: artist)
        guard let first = direct.first else { return [] }
        var terms: [Query] = []
        var seen = Set<String>()
        func add(_ fields: [URLQueryItem], translated: Bool = false) {
            // A release query can return an entire album. Retrieve only names
            // and timing availability until a single recording is identified.
            let endpoint = translated ? "v2/search" : "search"
            var parts = URLComponents(string: "https://lrclib.net/api/\(endpoint)")!
            parts.queryItems = fields
            // '+' means a literal plus in many names but form-style parsers
            // treat it as a space if left unescaped by URLComponents.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let url = parts.url, url.absoluteString.utf8.count <= 2400,
                  seen.insert(url.absoluteString).inserted else { return }
            terms.append(Query(url: url, canMatchTranslation: translated))
        }
        func pair(_ track: String, _ by: String) {
            add([URLQueryItem(name: "track_name", value: track), URLQueryItem(name: "artist_name", value: by)])
        }
        let lead = LyricMatch.artists(artist).first ?? artist
        let base = LyricMatch.titleBase(title)
        add(first)
        pair(base, lead)
        let punctuation: (String) -> String = {
            $0.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
                .replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        }
        pair(punctuation(base), punctuation(lead))
        for simplified in [true, false] {
            pair(LyricMatch.chinese(base, simplified: simplified), LyricMatch.chinese(lead, simplified: simplified))
        }
        if let aliases = LyricMatch.recordingNames(title: base, artist: lead),
           let original = aliases.titles.first, !LyricMatch.sameTitle(original, base) {
            pair(original, lead)
        }
        let release = punctuation(LyricMatch.tidy(album))
        if !release.isEmpty && !LyricMatch.sameTitle(release, base) {
            add([URLQueryItem(name: "q", value: lead + " " + release)], translated: true)
        }
        if let guest = LyricMatch.guest(title: title, artist: artist) {
            add([URLQueryItem(name: "q", value: lead + " " + guest)], translated: true)
            let compact = guest.replacingOccurrences(of: #"[-‐‑.]"#, with: "", options: .regularExpression)
            if !compact.isEmpty { add([URLQueryItem(name: "q", value: lead + " " + compact)], translated: true) }
        }
        for name in LyricMatch.aliases(base).dropFirst().prefix(2) { pair(name, lead) }
        for name in LyricMatch.aliases(lead).dropFirst().prefix(2) { pair(base, name) }
        if let broad = Model.broadLyricQuery(title: base, artist: lead) { add(broad) }
        // Search the original script first. Latin transliteration is only
        // another spelling to try when a catalog uses romanized metadata.
        if !(base + lead).allSatisfy(\.isASCII) {
            let romanized: (String) -> String = { value in
                (value.applyingTransform(.toLatin, reverse: false) ?? value)
                    .folding(options: .diacriticInsensitive, locale: LyricMatch.locale)
            }
            pair(romanized(base), romanized(lead))
        }
        for query in direct.dropFirst().reversed() { add(query) }
        return terms
    }

    private func recording(_ candidates: [[String: Any]], before deadline: Double,
                           using session: URLSession) async throws -> [[String: Any]] {
        // Only the selected ID may supply text. Refuse stale responses if the
        // title, performer, version, release or timing changed after search.
        let eligible = candidates.filter { $0["instrumental"] as? Bool != true }
        guard let selected = eligible.first(where: { $0["hasSyncedLyrics"] as? Bool == true })
                ?? eligible.first(where: { $0["hasPlainLyrics"] as? Bool == true }),
              let id = selected["id"] as? Int, id > 0,
              let url = URL(string: "https://lrclib.net/api/get/\(id)"),
              try await Self.gate.reserve(before: deadline) else { return [] }
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0.1, let payload = try await data(url, timeout: min(3.5, remaining), using: session),
              let result = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              result["id"] as? Int == id, result["instrumental"] as? Bool != true,
              let before = selected["duration"] as? Double, let after = result["duration"] as? Double,
              abs(before - after) < 0.05,
              ["trackName", "artistName", "albumName"].allSatisfy({ result[$0] as? String == selected[$0] as? String })
        else { return [] }
        return [result]
    }

    func lookup(using session: URLSession, hasLocalText: Bool) async -> Result {
        var plain: String?
        var readable: String?
        var failed = false
        var instrumental = false
        let deadline = ProcessInfo.processInfo.systemUptime + 7
        for query in queries().prefix(8) {
            do {
                try Task.checkCancellation()
                guard try await Self.gate.reserve(before: deadline) else { failed = true; break }
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0.1 else { failed = true; break }
                guard let payload = try await data(query.url, timeout: min(3.5, remaining), using: session) else { continue }
                guard let rows = try JSONSerialization.jsonObject(with: payload) as? [[String: Any]] else {
                    throw URLError(.cannotParseResponse)
                }
                var sorted = Model.rankedLyrics(rows, title: title, artist: artist, album: album, duration: duration)
                if sorted.isEmpty, !hasLocalText, plain == nil, readable == nil {
                    readable = LyricMatch.readableText(rows, title: title, artist: artist, duration: duration)
                }
                if sorted.isEmpty && query.canMatchTranslation && !instrumental && plain == nil && readable == nil {
                    sorted = LyricMatch.alternateRecording(rows, title: title, artist: artist, album: album, duration: duration)
                }
                if query.canMatchTranslation && !sorted.isEmpty {
                    if sorted.allSatisfy({ $0["instrumental"] as? Bool == true }) { instrumental = true }
                    sorted = try await recording(sorted, before: deadline, using: session)
                }
                for row in sorted {
                    try Task.checkCancellation()
                    if row["instrumental"] as? Bool == true { instrumental = true; continue }
                    if plain == nil, let source = row["plainLyrics"] as? String {
                        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty && text.utf8.count <= 128_000 { plain = text }
                    }
                    guard let source = row["syncedLyrics"] as? String, source.utf8.count <= 256_000 else { continue }
                    let lines = Model.parseLRC(source, duration: duration)
                    guard lines.contains(where: { !$0.text.isEmpty }) else { continue }
                    return .timed(!source.contains("<") && lines.count > 1
                        ? Model.includeBreaks(lines, alternatives: sorted, duration: duration) : lines)
                }
            } catch {
                if Task.isCancelled { return .missing }
                failed = true
                // A beta metadata endpoint can be unavailable independently
                // of the regular searches. Rate limiting still applies.
                if query.canMatchTranslation { continue }
                break
            }
        }
        if let plain { return .plain(plain) }
        if let readable, !instrumental { return .plain(readable) }
        guard !hasLocalText, !instrumental, !Task.isCancelled else { return .missing }

        // lyrics.ovh uses literal paths. Try the lead credit without video or
        // guest annotations first, then the original spelling on a clean miss.
        struct Reply: Decodable { let lyrics: String }
        let lead = LyricMatch.artists(artist).first ?? artist
        var tried = Set<URL>()
        let end = ProcessInfo.processInfo.systemUptime + 11
        for (by, name) in [(lead, LyricMatch.titleBase(title)), (artist, title)] {
            guard let backup = Self.backupURL(artist: by, title: name), tried.insert(backup).inserted else { continue }
            do {
                let remaining = end - ProcessInfo.processInfo.systemUptime
                guard remaining > 0.1 else { failed = true; break }
                guard let payload = try await data(backup, timeout: min(10, remaining), using: session) else { continue }
                let raw = try JSONDecoder().decode(Reply.self, from: payload).lyrics
                let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.utf8.count <= 128_000,
                      !text.lowercased().hasPrefix("<html"), !text.lowercased().hasPrefix("<!doctype") else { continue }
                return .plain(text)
            } catch { failed = true; break }
        }
        return failed ? .unavailable : .missing
    }
}

// Rate limiting also applies when a skip cancels one lookup and starts another.
private actor LyricRequestGate {
    private var next: TimeInterval = 0
    private var retryAfter: TimeInterval = 0

    func pause(for seconds: TimeInterval) {
        let delay = seconds.isFinite && seconds > 0 ? seconds : 60
        retryAfter = max(retryAfter, ProcessInfo.processInfo.systemUptime + delay * Double.random(in: 1.01...1.15))
    }

    func reserve(before deadline: TimeInterval) async throws -> Bool {
        while true {
            try Task.checkCancellation()
            let now = ProcessInfo.processInfo.systemUptime
            let eligible = max(retryAfter, next)
            guard now < deadline, eligible < deadline, eligible - now < 2 else { return false }
            if eligible <= now { next = now + 0.20; return true }
            try await Task.sleep(for: .seconds(eligible - now))
        }
    }
}
