import Foundation
import CryptoKit

/// Fetches lyrics from LRCLIB (lrclib.net): free, no API key, community-made LRC.
///
/// Lookup order: exact `/api/get` (LRCLIB matches duration within ±2 s), then `/api/search`
/// by title + artist, then a free-text `/api/search?q=`. Search results are scored, so a
/// live version or a different-length edit doesn't win over the right recording.
/// Results (including "not found") are cached in memory and on disk.
actor LyricsService {
    static let shared = LyricsService()

    private struct Entry: Codable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    /// What we cache: the chosen LRCLIB entry, or nil for "nothing found".
    private struct CacheRecord: Codable {
        var entry: Entry?
        var savedAt: Date
    }

    private let api = URL(string: "https://lrclib.net/api")!
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.httpAdditionalHeaders = ["User-Agent": "NotSoUselessNotch/0.1 (macOS lock screen lyrics)"]
        return URLSession(configuration: config)
    }()
    private var memory: [String: CacheRecord] = [:]
    private let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.notsouseless.notch/lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func lyrics(title: String, artist: String, album: String, duration: Double) async -> LyricsState {
        let key = "\(title)\u{1F}\(artist)\u{1F}\(Int(duration.rounded()))"
        let record: CacheRecord
        if let cached = cached(key) {
            record = cached
        } else {
            let entry = await lookup(title: title, artist: artist, album: album, duration: duration)
            record = CacheRecord(entry: entry, savedAt: Date())
            // Don't keep "not found" forever: LRCLIB gets new lyrics all the time.
            store(record, key: key)
        }
        return Self.state(from: record.entry, duration: duration)
    }

    // MARK: Lookup

    private func lookup(title: String, artist: String, album: String, duration: Double) async -> Entry? {
        let cleanTitle = Self.cleanTitle(title)
        let mainArtist = Self.mainArtist(artist)

        // 1. Exact match.
        if let exact: Entry = await get("get", [
            "track_name": cleanTitle, "artist_name": mainArtist,
            "album_name": album, "duration": String(Int(duration.rounded()))
        ]), exact.syncedLyrics?.isEmpty == false || exact.instrumental == true {
            Log.write("lyrics: exact match for \(cleanTitle)")
            return exact
        }

        // 2. Search by fields, 3. free text. Keep the best-scoring candidate across both.
        var candidates: [Entry] = []
        if let found: [Entry] = await get("search", ["track_name": cleanTitle, "artist_name": mainArtist]) {
            candidates += found
        }
        if candidates.filter({ $0.syncedLyrics?.isEmpty == false }).isEmpty,
           let found: [Entry] = await get("search", ["q": "\(cleanTitle) \(mainArtist)"]) {
            candidates += found
        }

        let scored = candidates
            .map { ($0, Self.score($0, title: cleanTitle, artist: mainArtist, duration: duration)) }
            .sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 > 0 else {
            Log.write("lyrics: nothing for \(cleanTitle) — \(mainArtist) (\(candidates.count) candidates)")
            return nil
        }
        Log.write("lyrics: best of \(candidates.count) for \(cleanTitle) scored \(best.1) (synced \(best.0.syncedLyrics?.isEmpty == false))")
        return best.0
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String]) async -> T? {
        var comps = URLComponents(url: api.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps.url else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            Log.write("lyrics: request failed (\(path)): \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: Scoring

    private static func score(_ e: Entry, title: String, artist: String, duration: Double) -> Int {
        var s = 0
        if e.syncedLyrics?.isEmpty == false { s += 100 }
        else if e.instrumental == true { s += 30 }
        else if e.plainLyrics?.isEmpty == false { s += 40 }

        if let d = e.duration {
            let diff = abs(d - duration)
            switch diff {
            case ..<2: s += 60
            case ..<5: s += 30
            case ..<10: s += 0
            case ..<20: s -= 60
            default: s -= 300
            }
        }

        let wantTitle = normalize(title), gotTitle = normalize(cleanTitle(e.trackName ?? ""))
        if gotTitle == wantTitle { s += 40 }
        else if gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle) { s += 15 }
        else { s -= 80 }

        let wantArtist = normalize(artist), gotArtist = normalize(e.artistName ?? "")
        if gotArtist.contains(wantArtist) || wantArtist.contains(gotArtist) { s += 20 } else { s -= 40 }
        return s
    }

    // MARK: Cleanup

    /// "Song (Remastered 2011) [feat. X] - Live" → "Song". Keeps brackets that are part of the name.
    static func cleanTitle(_ title: String) -> String {
        let noise = #"(feat\.?|ft\.?|with |remaster|live|version|edit|mix|mono|stereo|official|video|audio|lyrics?|explicit|clean|bonus|deluxe|demo|acoustic|instrumental)"#
        var t = title
        for pattern in [#"\s*[\(\[][^\)\]]*"# + noise + #"[^\)\]]*[\)\]]"#,
                        #"\s+-\s+.*"# + noise + #".*$"#] {
            t = t.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.trimmingCharacters(in: .whitespaces).isEmpty ? title : t.trimmingCharacters(in: .whitespaces)
    }

    /// "A, B & C" / "A feat. B" → "A".
    static func mainArtist(_ artist: String) -> String {
        let separators = [", ", " & ", " feat. ", " feat ", " ft. ", " x ", " X ", " with "]
        var a = artist
        for sep in separators {
            if let r = a.range(of: sep, options: .caseInsensitive) { a = String(a[..<r.lowerBound]) }
        }
        a = a.replacingOccurrences(of: #"\s*(- Topic|VEVO|Official)$"#, with: "", options: .regularExpression)
        return a.trimmingCharacters(in: .whitespaces)
    }

    private static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    // MARK: Cache

    private func cached(_ key: String) -> CacheRecord? {
        if let hit = memory[key] { return hit }
        let url = fileURL(key)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(CacheRecord.self, from: data) else { return nil }
        // Retry misses after a day.
        if record.entry == nil, Date().timeIntervalSince(record.savedAt) > 86_400 { return nil }
        memory[key] = record
        return record
    }

    private func store(_ record: CacheRecord, key: String) {
        memory[key] = record
        if let data = try? JSONEncoder().encode(record) {
            try? data.write(to: fileURL(key))
        }
    }

    private func fileURL(_ key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent("\(hash.prefix(32)).json")
    }

    private static func state(from entry: Entry?, duration: Double) -> LyricsState {
        guard let entry else { return .notFound }
        if let synced = entry.syncedLyrics, !synced.isEmpty, let lyrics = LRCParser.parse(synced, duration: duration) {
            return .synced(lyrics)
        }
        if entry.instrumental == true { return .instrumental }
        if let plain = entry.plainLyrics, !plain.isEmpty {
            return .plain(plain.components(separatedBy: .newlines))
        }
        return .notFound
    }
}
