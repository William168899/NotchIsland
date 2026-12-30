import Foundation

// Search aliases only. The display title, the player's recording key and the
// text of the lyrics are never rewritten by this normalization.
enum LyricMatch {
    static let locale = Locale(identifier: "en_US_POSIX")

    static func tidy(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: #"[\p{Z}\s\u200B\uFEFF]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func folded(_ text: String) -> String {
        let simplified = chinese(tidy(text), simplified: true)
        return simplified.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}]+"#, with: "", options: .regularExpression)
    }

    static func chinese(_ text: String, simplified: Bool) -> String {
        guard text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return text }
        return text.applyingTransform(StringTransform(simplified ? "Hant-Hans" : "Hans-Hant"), reverse: false) ?? text
    }

    static func roman(_ text: String) -> String {
        let clean = folded(text)
        guard !clean.isEmpty && !clean.allSatisfy(\.isASCII) else { return clean }
        return folded(clean.applyingTransform(.toLatin, reverse: false) ?? clean)
    }

    // A credit in brackets can start with "with" or "x". Keep those words
    // when they are part of a title, as in "With you".
    private static let credit = #"(?i)(?:\s*[\(\[【]\s*(?:with|feat\.?|ft\.?|featuring|duet with|x|合唱|ร่วมกับ)\s+|\s+(?:feat\.?|ft\.?|featuring)\s+)([^\[\]()【】]+?)[\)\]】]?\s*$"#
    private static let edition = #"(?i)\s*(?:[\(\[【]|[-–—]\s*)\s*(?:(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?|official(?: music)? (?:video|audio|m/?v|lyrics?|lyric video)|lyrics?(?: video)?|m/?v|官方(?:版)?(?:音樂|音乐)?(?:影片|影像|歌詞|歌词|MV)|歌詞版|歌词版|高清版)\s*[\)\]】]?\s*$"#

    static func titleBase(_ text: String) -> String {
        var value = tidy(text)
        for _ in 0..<3 {
            let before = value
            value = value.replacingOccurrences(of: edition, with: "", options: .regularExpression)
                .replacingOccurrences(of: credit, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if value == before { break }
        }
        return value.isEmpty ? tidy(text) : value
    }

    static func artists(_ text: String) -> [String] {
        let names = tidy(text).replacingOccurrences(of: #"(?i)\s*(?:[,;、،&＆]|\s+(?:x|feat\.?|ft\.?|featuring|with)\s+|\s+/\s+)\s*"#, with: "\n", options: .regularExpression)
        return names.components(separatedBy: "\n").map { titleBase($0) }.filter { !$0.isEmpty }
    }

    static func guest(title: String, artist: String) -> String? {
        let name = tidy(title).replacingOccurrences(of: edition, with: "", options: .regularExpression)
        if let range = name.range(of: credit, options: .regularExpression) {
            let feature = String(name[range]).replacingOccurrences(of: credit, with: "$1", options: .regularExpression)
            if !folded(feature).isEmpty { return feature }
        }
        return artists(artist).dropFirst().first
    }

    // Only split bilingual names, never turn an arbitrary subtitle into
    // a new match. Keep the original spelling as the first search.
    static func aliases(_ name: String) -> [String] {
        let base = titleBase(name)
        var results = [base]
        guard base.range(of: #"\p{Latin}"#, options: .regularExpression) != nil,
              base.range(of: #"[^\p{Latin}\p{Common}\p{Inherited}]"#, options: .regularExpression) != nil else { return results }
        for segment in base.replacingOccurrences(of: #"\s+(?:-|–|—|/|\|)\s+|[()\[\]【】]|(?<=[^\p{Latin}\p{Common}\p{Inherited}])\s+(?=\p{Latin})|(?<=\p{Latin})\s+(?=[^\p{Latin}\p{Common}\p{Inherited}])"#, with: "\n", options: .regularExpression).components(separatedBy: "\n") {
            let trimmed = tidy(segment)
            if !folded(trimmed).isEmpty, !results.contains(trimmed) { results.append(trimmed) }
        }
        return results
    }

    private static func version(_ name: String) -> Bool {
        name.range(of: #"(?i)(?:\b(?:live|demo|mix|remix|acoustic|karaoke|instrumental|cover|slowed|sped|edit|version|reprise|unplugged|concert|radio|remake|re-recorded|extended)\b|現場|现场|伴奏|純音樂|纯音乐|演唱會|演唱会|翻唱|混音|ライブ|カラオケ|라이브|리믹스)"#, options: .regularExpression) != nil
    }

    private static func related(_ lhs: String, _ rhs: String) -> Bool {
        let a = folded(lhs), b = folded(rhs)
        guard !a.isEmpty && !b.isEmpty else { return false }
        if a == b { return true }
        guard a.allSatisfy(\.isASCII) != b.allSatisfy(\.isASCII) else { return false }
        let romanA = roman(lhs)
        return romanA.count >= 4 && romanA == roman(rhs)
    }

    static func sameTitle(_ lhs: String, _ rhs: String) -> Bool {
        let a = titleBase(lhs), b = titleBase(rhs)
        if tidy(a).caseInsensitiveCompare(tidy(b)) == .orderedSame { return !a.isEmpty }
        if version(a) || version(b) { return !folded(a).isEmpty && folded(a) == folded(b) }
        let candidates = aliases(b)
        return aliases(a).contains { wanted in candidates.contains { related(wanted, $0) } }
    }

    static func sameArtist(_ lhs: String, _ rhs: String) -> Bool {
        let a = artists(lhs), b = artists(rhs)
        guard let lead = a.first, let found = b.first else { return false }
        if related(lhs, rhs) || sameTitle(lead, found) { return true }
        // A reversed duet is valid. One shared guest, by itself, isn't.
        let left = Set(a.map(folded)).subtracting([""])
        let right = Set(b.map(folded)).subtracting([""])
        return left.count > 1 && left == right
    }

    // Some translations are unrelated to the pronunciation of the original.
    // Catalog aliases contain only public recording metadata. Require both
    // a credited artist and an exact base title, even when album data is absent.
    // Apple Music track 1118757873 and localized video title 1726907458.
    struct RecordingNames {
        let artists: [String]
        let titles: [String]

        func contains(title: String, artist: String) -> Bool {
            guard let lead = LyricMatch.artists(artist).first else { return false }
            let singer = folded(lead), name = folded(titleBase(title))
            return artists.contains { folded($0) == singer } && titles.contains { folded($0) == name }
        }
    }

    private static let catalog = [
        RecordingNames(artists: ["Jay Chou", "周杰倫"], titles: ["不該", "Shouldn't Be", "Bu Gai"])
    ]

    static func recordingNames(title: String, artist: String) -> RecordingNames? {
        catalog.first { $0.contains(title: title, artist: artist) }
    }

    // A music video may have a longer intro. For a strong title and artist
    // match, reuse only readable text, never the timing from a different cut.
    static func readableText(_ rows: [[String: Any]], title: String, artist: String, duration: Double) -> String? {
        let base = titleBase(title), performer = folded(artist)
        guard duration.isFinite, duration > 0, !folded(base).isEmpty, !performer.isEmpty else { return nil }
        let matches = rows.compactMap { row -> (Double, String)? in
            guard let length = row["duration"] as? Double, length > 0,
                  let name = row["trackName"] as? String, let credit = row["artistName"] as? String,
                  row["instrumental"] as? Bool != true, let raw = row["plainLyrics"] as? String,
                  !raw.isEmpty, raw.utf8.count <= 128_000 else { return nil }
            let gap = abs(length - duration)
            guard gap > 3, gap <= min(40, duration * 0.16) else { return nil }
            let exact = folded(titleBase(name)) == folded(base) && folded(credit) == performer
            guard exact || recordingNames(title: title, artist: artist)?.contains(title: name, artist: credit) == true
            else { return nil }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : (gap, text)
        }
        return matches.min(by: { $0.0 < $1.0 })?.1
    }

    static func matches(_ row: [String: Any], title: String, artist: String, duration: Double) -> Bool {
        guard duration.isFinite, duration > 0, let length = row["duration"] as? Double, length > 0,
              abs(length - duration) <= 3, let recorded = row["trackName"] as? String,
              let credited = row["artistName"] as? String else { return false }
        if sameTitle(title, recorded) && sameArtist(artist, credited) { return true }
        return recordingNames(title: title, artist: artist)?.contains(title: recorded, artist: credited) == true
    }
}

extension LyricMatch {
    // For a translated title, artist and duration alone are insufficient. Require
    // the same album or both members of a duet, a close duration, a different
    // writing system and one unambiguous recording among the search results.
    static func alternateRecording(_ rows: [[String: Any]], title: String, artist: String,
                                   album: String, duration: Double) -> [[String: Any]] {
        guard duration >= 20, duration.isFinite, !version(title), !version(album),
              let lead = artists(artist).first else { return [] }
        let release = folded(album)
        let duet = guest(title: title, artist: artist)
        let knownAlbum = !release.isEmpty && !["unknown","unknownalbum","variousartists","single"].contains(release)
        guard knownAlbum || duet != nil else { return [] }
        var families = Set<String>()
        var results: [(row: [String: Any], gap: Double, timed: Bool, sameAlbum: Bool)] = []
        let source = folded(titleBase(title))
        guard !source.isEmpty else { return [] }
        for row in rows {
            guard let length = row["duration"] as? Double, abs(length - duration) <= 1.6,
                  let name = row["trackName"] as? String, !version(name),
                  let credit = row["artistName"] as? String,
                  let first = artists(credit).first, sameTitle(lead, first) else { continue }
            let record = row["albumName"] as? String ?? ""
            let sameAlbum = knownAlbum && folded(record) == release
            let second = guest(title: name, artist: credit)
            let sameDuet = duet.flatMap { a in second.map { b in related(a, b) } } ?? false
            guard sameAlbum || sameDuet, !version(record) else { continue }
            let variants = aliases(name)
            let native = variants.dropFirst().first(where: { !folded($0).allSatisfy(\.isASCII) }) ?? titleBase(name)
            let family = roman(native)
            guard !family.isEmpty else { continue }
            families.insert(family)
            guard source.allSatisfy(\.isASCII) != folded(native).allSatisfy(\.isASCII),
                  row["instrumental"] as? Bool != true else { continue }
            results.append((row, abs(length - duration), row["syncedLyrics"] is String || row["hasSyncedLyrics"] as? Bool == true, sameAlbum))
        }
        guard families.count == 1 else { return [] }
        return results.sorted { lhs, rhs in
            if lhs.timed != rhs.timed { return lhs.timed }
            if lhs.sameAlbum != rhs.sameAlbum { return lhs.sameAlbum }
            return lhs.gap < rhs.gap
        }.map(\.row)
    }
}
