import AppKit

enum PlayerApp: String {
    case spotify
    case music

    var appName: String { self == .spotify ? "Spotify" : "Music" }
    var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }

    init?(bundleID: String?) {
        switch bundleID {
        case "com.spotify.client": self = .spotify
        case "com.apple.Music": self = .music
        default: return nil
        }
    }
}

/// One snapshot of what a player reports.
struct PlayerSnapshot: Equatable {
    /// Spotify or Music (they can also be driven by AppleScript); nil for any other app.
    var app: PlayerApp?
    /// The app playing, e.g. com.google.Chrome for YouTube Music in Chrome.
    var bundleID: String?
    /// Came from the system's Now Playing (commands go back through it too).
    var viaSystem: Bool
    var isPlaying: Bool
    var trackID: String
    var title: String
    var artist: String
    var album: String
    var duration: Double      // seconds
    var position: Double      // seconds
    var artworkURL: URL?      // Spotify over AppleScript only
    /// When `position` was true: the midpoint of the AppleScript round trip.
    var sampledAt: Date
}

enum PlayerCommand: Equatable {
    case playPause, next, previous
    /// Starts playback (launches the player if needed).
    case play
    case seek(Double)

    func script(for app: PlayerApp) -> String {
        switch self {
        case .playPause: return "tell application \"\(app.appName)\" to playpause"
        case .play: return "tell application \"\(app.appName)\" to play"
        case .next: return "tell application \"\(app.appName)\" to next track"
        // Music's "back track" behaves like the on-screen button (restart, then previous).
        case .previous: return app == .music
            ? "tell application \"Music\" to back track"
            : "tell application \"Spotify\" to previous track"
        // String(format:) always uses "." — AppleScript number literals need it.
        case .seek(let seconds): return "tell application \"\(app.appName)\" to set player position to \(String(format: "%.2f", max(seconds, 0)))"
        }
    }
}

/// Talks to Spotify and Music through their AppleScript dictionaries
/// (needs the Automation permission, the same one Needle asks for).
///
/// All NSAppleScript work happens on one serial queue: NSAppleScript is not thread-safe.
final class PlayerBridge {
    private let queue = DispatchQueue(label: "player-bridge", qos: .userInitiated)
    private var compiled: [String: NSAppleScript] = [:]

    private static let sep = "\u{1E}"

    private static func statusScript(_ app: PlayerApp) -> String {
        // `is running` first, so we never launch a player just by asking.
        let durationExpr = app == .spotify ? "((duration of trk) / 1000)" : "(duration of trk)"
        let artExpr = app == .spotify ? "(artwork url of trk)" : "\"\""
        let idExpr = app == .spotify ? "(id of trk)" : "(persistent ID of trk)"
        return """
        set sep to character id 30
        if application "\(app.appName)" is running then
            tell application "\(app.appName)"
                try
                    set pState to player state as string
                    if pState is "stopped" then return "stopped"
                    set trk to current track
                    return pState & sep & \(idExpr) & sep & (name of trk) & sep & (artist of trk) & sep & (album of trk) & sep & \(durationExpr) & sep & (player position) & sep & \(artExpr)
                on error
                    return "stopped"
                end try
            end tell
        end if
        return "notrunning"
        """
    }

    /// Reads both players and picks one: a playing one wins, then a paused Spotify, then a paused Music.
    func fetch(_ completion: @escaping (PlayerSnapshot?) -> Void) {
        queue.async {
            let spotify = self.snapshot(.spotify)
            let music = self.snapshot(.music)
            let candidates = [spotify, music].compactMap { $0 }
            let chosen = candidates.first(where: { $0.isPlaying }) ?? candidates.first
            DispatchQueue.main.async { completion(chosen) }
        }
    }

    func send(_ command: PlayerCommand, to app: PlayerApp) {
        queue.async {
            _ = self.run(command.script(for: app))
        }
    }

    /// Music only: artwork comes back as raw image bytes.
    func musicArtwork(_ completion: @escaping (NSImage?) -> Void) {
        queue.async {
            let source = """
            if application "Music" is running then
                tell application "Music"
                    try
                        return raw data of artwork 1 of current track
                    end try
                end tell
            end if
            """
            let descriptor = self.run(source)
            let image = descriptor.flatMap { NSImage(data: $0.data) }
            DispatchQueue.main.async { completion(image) }
        }
    }

    /// Spotify only: the cover's URL.
    func spotifyArtworkURL(_ completion: @escaping (URL?) -> Void) {
        queue.async {
            let source = """
            if application "Spotify" is running then
                tell application "Spotify"
                    try
                        return artwork url of current track
                    end try
                end tell
            end if
            """
            let url = self.run(source)?.stringValue.flatMap(URL.init(string:))
            DispatchQueue.main.async { completion(url) }
        }
    }

    // MARK: - Internals

    private func snapshot(_ app: PlayerApp) -> PlayerSnapshot? {
        let before = Date()
        guard let result = run(Self.statusScript(app))?.stringValue else { return nil }
        let sampledAt = before.addingTimeInterval(Date().timeIntervalSince(before) / 2)
        let parts = result.components(separatedBy: Self.sep)
        guard parts.count >= 8 else { return nil }

        func number(_ s: String) -> Double {
            // AppleScript uses the system locale's decimal separator.
            Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0
        }
        return PlayerSnapshot(
            app: app,
            bundleID: app.bundleID,
            viaSystem: false,
            isPlaying: parts[0] == "playing",
            trackID: parts[1],
            title: parts[2],
            artist: parts[3],
            album: parts[4],
            duration: number(parts[5]),
            position: number(parts[6]),
            artworkURL: URL(string: parts[7]),
            sampledAt: sampledAt
        )
    }

    private func run(_ source: String) -> NSAppleEventDescriptor? {
        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else {
            guard let s = NSAppleScript(source: source) else { return nil }
            var compileError: NSDictionary?
            s.compileAndReturnError(&compileError)
            if let compileError { Log.write("AppleScript compile error: \(compileError)") }
            compiled[source] = s
            script = s
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            // -1743 = the user hasn't granted Automation permission yet.
            Log.write("AppleScript error \(code): \(error[NSAppleScript.errorMessage] ?? "")")
            return nil
        }
        return result
    }
}
