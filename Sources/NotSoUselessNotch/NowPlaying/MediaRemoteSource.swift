import AppKit

/// What the system's Now Playing says right now (any app: Spotify, Music, browsers, Amazon Music…).
struct MediaRemoteState {
    var bundleID: String?
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var position: Double
    var isPlaying: Bool
    var itemID: String?
    var sampledAt: Date
}

/// Reads the system-wide Now Playing through a small helper library running inside Apple's
/// `/usr/bin/perl` (Helper/MediaRemoteHelper.m explains why). The helper streams JSON lines;
/// this class parses them and sends commands back.
///
/// If the helper is missing or keeps dying (for example a future macOS closes the door),
/// `isAvailable` turns false and the store falls back to AppleScript for Spotify and Music.
final class MediaRemoteSource {
    /// `nil` = nothing is playing anywhere.
    var onState: ((MediaRemoteState?) -> Void)?
    /// New cover art (`nil` = the item has none). Comes separately, only when it changes.
    var onArtwork: ((NSImage?) -> Void)?
    var onAvailabilityChange: ((Bool) -> Void)?

    private(set) var isAvailable = false
    /// The helper is launching (or relaunching) and hasn't said it's ready yet.
    var isStarting: Bool { process != nil && !isAvailable }

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failures = 0
    /// When the helper last said it was ready: a crash soon after still counts as a failure.
    private var readyAt: Date?
    private var stopped = false

    private static let script = """
    require DynaLoader;
    my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
    my $sym = DynaLoader::dl_find_symbol($lib, "nsn_run") or die DynaLoader::dl_error();
    DynaLoader::dl_install_xsub("main::nsn_run", $sym); nsn_run();
    """

    private var helperPath: String? {
        Bundle.main.path(forResource: "MediaRemoteHelper", ofType: "dylib")
    }

    func start() {
        guard process == nil, !stopped else { return }
        guard let helperPath, FileManager.default.isExecutableFile(atPath: "/usr/bin/perl") else {
            Log.write("now playing: helper not bundled, using AppleScript")
            setAvailable(false)
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.script, helperPath]
        let stdout = Pipe(), stdin = Pipe()
        process.standardOutput = stdout
        process.standardInput = stdin
        process.standardError = FileHandle.nullDevice

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { self?.receive(data) }
        }
        process.terminationHandler = { [weak self] p in
            let status = p.terminationStatus
            DispatchQueue.main.async { self?.terminated(status) }
        }

        do {
            try process.run()
            self.process = process
            input = stdin.fileHandleForWriting
        } catch {
            Log.write("now playing: couldn't start helper: \(error.localizedDescription)")
            setAvailable(false)
        }
    }

    func send(_ command: PlayerCommand) {
        let line: String
        switch command {
        case .playPause: line = "toggle"
        case .play: line = "play"
        case .next: line = "next"
        case .previous: line = "previous"
        case .seek(let seconds): line = "seek " + String(format: "%.2f", max(seconds, 0))
        }
        write(line)
    }

    /// Asks the helper to report again right away.
    func poll() { write("get") }

    private func write(_ line: String) {
        guard isAvailable, let input else { return }
        try? input.write(contentsOf: Data((line + "\n").utf8))
    }

    private func setAvailable(_ available: Bool) {
        guard available != isAvailable else { return }
        isAvailable = available
        onAvailabilityChange?(available)
    }

    private func terminated(_ status: Int32) {
        process = nil
        input = nil
        buffer.removeAll()
        // Ran fine for a while before dying: start the count again. Crashing right after
        // starting keeps counting, so a helper that can't run gives up instead of looping.
        if let readyAt, Date().timeIntervalSince(readyAt) > 60 { failures = 0 }
        readyAt = nil
        failures += 1
        setAvailable(false)
        Log.write("now playing: helper exited (\(status)), failure \(failures)")
        // A few quick retries, then leave it to AppleScript.
        guard failures < 4 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(failures) * 2) { [weak self] in self?.start() }
    }

    // MARK: Parsing

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                handle(object)
            }
        }
    }

    private func handle(_ o: [String: Any]) {
        switch o["type"] as? String {
        case "ready":
            readyAt = Date()
            Log.write("now playing: system Now Playing helper running")
            setAvailable(true)
            poll()
        case "unavailable":
            Log.write("now playing: MediaRemote unavailable in helper")
        case "state":
            if let art = o["artwork"] as? String {
                let image = art.isEmpty ? nil : Data(base64Encoded: art).flatMap(NSImage.init(data:))
                onArtwork?(image)
            }
            if o["empty"] as? Bool == true {
                onState?(nil)
                return
            }
            let rate = o["rate"] as? Double ?? 1
            let playing = (o["playing"] as? Bool ?? false)
            let elapsed = o["elapsed"] as? Double ?? 0
            // The position was `elapsed` at `timestamp`; bring it up to now.
            let now = Date()
            var position = elapsed
            if playing, let ts = o["timestamp"] as? Double {
                position += max(now.timeIntervalSince1970 - ts, 0) * (rate > 0 ? rate : 1)
            }
            let bundle = (o["parent"] as? String) ?? (o["bundle"] as? String)
            onState?(MediaRemoteState(
                bundleID: bundle,
                title: o["title"] as? String ?? "",
                artist: o["artist"] as? String ?? "",
                album: o["album"] as? String ?? "",
                duration: o["duration"] as? Double ?? 0,
                position: position,
                isPlaying: playing,
                itemID: o["id"] as? String,
                sampledAt: now))
        default:
            break
        }
    }
}
