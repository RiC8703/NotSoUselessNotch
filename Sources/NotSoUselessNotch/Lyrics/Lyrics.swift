import Foundation

struct LyricWord: Equatable {
    var text: String
    var start: Double
    var end: Double
}

struct LyricLine: Identifiable, Equatable {
    let id: Int
    var start: Double
    /// Start of the next line (or the song's end).
    var end: Double
    var text: String
    var words: [LyricWord]
    /// An instrumental gap (empty LRC line, or the intro before the first line).
    var isInterlude: Bool { words.isEmpty }
}

struct Lyrics: Equatable {
    var lines: [LyricLine]
    /// True when the LRC had per-word `<mm:ss.xx>` tags; otherwise word times are estimated.
    var hasWordTiming: Bool

    /// Index of the line being sung at `time` (the last line that has started), or nil before the first.
    func lineIndex(at time: Double) -> Int? {
        var lo = 0, hi = lines.count - 1, found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].start <= time { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }
}

enum LyricsState: Equatable {
    case idle
    case loading
    case synced(Lyrics)
    case plain([String])
    case instrumental
    case notFound
}

// MARK: - LRC parsing

enum LRCParser {
    private static let lineTag = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordTag = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>"#)
    private static let offsetTag = try! NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\]"#, options: .caseInsensitive)

    /// Parses LRC (including enhanced `<mm:ss.xx>` word tags) into timed lines.
    static func parse(_ lrc: String, duration: Double) -> Lyrics? {
        var raw: [(time: Double, text: String, words: [LyricWord]?)] = []
        var offset = 0.0
        var sawWordTags = false

        for rawLine in lrc.components(separatedBy: .newlines) {
            let ns = rawLine as NSString
            let full = NSRange(location: 0, length: ns.length)

            if let m = offsetTag.firstMatch(in: rawLine, range: full) {
                // LRC offset is in ms; positive means lyrics appear sooner.
                offset = (Double(ns.substring(with: m.range(at: 1))) ?? 0) / 1000
                continue
            }

            let tags = lineTag.matches(in: rawLine, range: full)
            // Only leading tags count (a line can carry several: "[00:10.00][01:20.00]text").
            var leading: [NSTextCheckingResult] = []
            var cursor = 0
            for tag in tags where tag.range.location == cursor {
                leading.append(tag)
                cursor = tag.range.location + tag.range.length
            }
            guard !leading.isEmpty else { continue }

            let body = ns.substring(from: cursor)
            let (text, words) = parseBody(body)
            if words != nil { sawWordTags = true }

            for tag in leading {
                let t = time(from: tag, in: ns)
                // Shift per-word times along with repeated line tags.
                let shifted = words.map { ws -> [LyricWord] in
                    let base = time(from: leading[0], in: ns)
                    return ws.map { LyricWord(text: $0.text, start: $0.start - base + t, end: $0.end - base + t) }
                }
                raw.append((t, text, shifted))
            }
        }

        guard !raw.isEmpty else { return nil }
        raw.sort { $0.time < $1.time }

        var lines: [LyricLine] = []
        // Intro: an interlude before the first sung line if it starts late.
        if let first = raw.first, first.time - offset > 3 {
            lines.append(LyricLine(id: 0, start: 0, end: first.time - offset, text: "", words: []))
        }
        for (i, entry) in raw.enumerated() {
            let start = max(entry.time - offset, 0)
            let end = i + 1 < raw.count ? max(raw[i + 1].time - offset, start) : max(duration, start + 4)
            let trimmed = entry.text.trimmingCharacters(in: .whitespaces)
            let words: [LyricWord]
            if trimmed.isEmpty {
                words = []
            } else if let tagged = entry.words, !tagged.isEmpty {
                words = finishTagged(tagged.map { LyricWord(text: $0.text, start: $0.start - offset, end: $0.end - offset) },
                                     lineEnd: end)
            } else {
                words = WordTimer.estimate(text: trimmed, start: start, end: end)
            }
            lines.append(LyricLine(id: lines.count, start: start, end: end, text: trimmed, words: words))
        }
        return Lyrics(lines: lines, hasWordTiming: sawWordTags)
    }

    /// Splits "<00:01.00>Hello <00:01.50>world" into words with start times.
    private static func parseBody(_ body: String) -> (String, [LyricWord]?) {
        let ns = body as NSString
        let tags = wordTag.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !tags.isEmpty else { return (body, nil) }

        var words: [LyricWord] = []
        for (i, tag) in tags.enumerated() {
            let from = tag.range.location + tag.range.length
            let to = i + 1 < tags.count ? tags[i + 1].range.location : ns.length
            let segment = ns.substring(with: NSRange(location: from, length: max(to - from, 0)))
            let t = time(from: tag, in: ns)
            // A segment can hold several words; they share the segment's time span.
            for piece in segment.split(separator: " ", omittingEmptySubsequences: true) {
                words.append(LyricWord(text: String(piece), start: t, end: t))
            }
        }
        let text = wordTag.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        return (text, words)
    }

    /// Gives tagged words end times (next word's start, capped) and spreads words that share a start.
    private static func finishTagged(_ words: [LyricWord], lineEnd: Double) -> [LyricWord] {
        var result = words
        var i = 0
        while i < result.count {
            var j = i
            while j + 1 < result.count, result[j + 1].start == result[i].start { j += 1 }
            let groupEnd = j + 1 < result.count ? result[j + 1].start : min(lineEnd, result[i].start + 1.2 * Double(j - i + 1))
            let span = max(groupEnd - result[i].start, 0.05) / Double(j - i + 1)
            for k in i...j {
                result[k].start = result[i].start + span * Double(k - i)
                result[k].end = result[k].start + span
            }
            i = j + 1
        }
        return result
    }

    private static func time(from match: NSTextCheckingResult, in ns: NSString) -> Double {
        let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
        let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
        var fraction = 0.0
        let r = match.range(at: 3)
        if r.location != NSNotFound {
            let s = ns.substring(with: r)
            fraction = (Double(s) ?? 0) / pow(10, Double(s.count))
        }
        return minutes * 60 + seconds + fraction
    }
}

// MARK: - Word timing

/// Most LRCLIB lyrics are timed per line only. To light up words one by one we estimate
/// when each word is sung: words get time in proportion to their length, and the line is
/// sung at a natural pace rather than stretched across a long gap before the next line.
enum WordTimer {
    static func estimate(text: String, start: Double, end: Double) -> [LyricWord] {
        let pieces = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !pieces.isEmpty else { return [] }

        let weights = pieces.map { Double(syllableWeight($0)) }
        let total = weights.reduce(0, +)

        // Natural singing pace: ~0.2 s per syllable-ish unit, plus a little per word.
        let natural = weights.reduce(0) { $0 + 0.17 * $1 } + 0.06 * Double(pieces.count)
        let available = max(end - start - 0.1, 0.2)
        let sungDuration = min(available, max(natural, available * 0.55))

        var t = start
        return zip(pieces, weights).map { word, w in
            let d = sungDuration * w / total
            defer { t += d }
            return LyricWord(text: word, start: t, end: t + d)
        }
    }

    /// Rough syllable count: vowel groups, at least one. Works well enough across languages.
    private static func syllableWeight(_ word: String) -> Int {
        let vowels = Set("aeiouyáéíóúàèìòùäëïöüâêîôûãõåæøAEIOUY")
        var count = 0
        var previousWasVowel = false
        for ch in word {
            let isVowel = vowels.contains(ch)
            if isVowel && !previousWasVowel { count += 1 }
            previousWasVowel = isVowel
        }
        // Non-Latin scripts (no vowels found): weight by characters.
        if count == 0 { count = max(1, word.count / 2) }
        return count
    }
}
