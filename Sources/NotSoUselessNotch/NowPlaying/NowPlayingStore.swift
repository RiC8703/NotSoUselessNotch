import AppKit
import CoreImage
import Combine

struct Track: Equatable {
    var app: PlayerApp
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
}

/// Observable now-playing state for every surface (lock screen today; island, lyrics later).
final class NowPlayingStore: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var tint: NSColor = .gray
    @Published private(set) var lyrics: LyricsState = .idle
    /// Index of the lyric line being sung (nil before the first line / without synced lyrics).
    @Published private(set) var activeLine: Int?

    /// Last reported position and when we got it; the UI interpolates from here.
    private(set) var position: Double = 0
    private(set) var positionDate = Date()

    /// Called when Spotify/Music broadcasts a change, or a poll finds the track / play state
    /// changed. Media keys (play/pause/next/previous) show up here.
    var onPlayerNotification: (() -> Void)?

    private let bridge = PlayerBridge()
    private var timer: Timer?
    private var artworkTrackID: String?
    private var lyricsTrackID: String?
    private var playheadTimer: Timer?

    func start() {
        let center = DistributedNotificationCenter.default()
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            center.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                self?.onPlayerNotification?()
                self?.refresh()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        // Lyric playhead: 20 Hz is plenty to switch lines; words animate per frame in the view.
        playheadTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.updateActiveLine()
        }
        RunLoop.main.add(playheadTimer!, forMode: .common)
        refresh()
    }

    /// Position right now, interpolated between polls.
    func currentPosition(at date: Date = Date()) -> Double {
        guard let track else { return 0 }
        let p = isPlaying ? position + date.timeIntervalSince(positionDate) : position
        return min(max(p, 0), track.duration)
    }

    func send(_ command: PlayerCommand) {
        guard let app = track?.app else { return }
        switch command {
        case .playPause:
            // Optimistic UI: flip immediately, the next poll confirms.
            position = currentPosition()
            positionDate = Date()
            isPlaying.toggle()
        case .seek(let seconds):
            position = seconds
            positionDate = Date()
            updateActiveLine()
        default:
            break
        }
        bridge.send(command, to: app)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.refresh() }
    }

    /// Nothing loaded: start music in Spotify if it's installed, else Music.
    func startPlayback() {
        let hasSpotify = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
        bridge.send(.play, to: hasSpotify ? .spotify : .music)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() }
    }

    func refresh() {
        bridge.fetch { [weak self] snapshot in
            self?.apply(snapshot)
        }
    }

    private func apply(_ snapshot: PlayerSnapshot?) {
        guard let s = snapshot else {
            if track != nil { Log.write("nothing playing") }
            track = nil
            isPlaying = false
            artwork = nil
            artworkTrackID = nil
            lyrics = .idle
            lyricsTrackID = nil
            activeLine = nil
            return
        }

        // Track or play state changing on its own = a media key (or the song ending).
        if let current = track, current.id != s.trackID || isPlaying != s.isPlaying {
            onPlayerNotification?()
        }

        let newTrack = Track(app: s.app, id: s.trackID, title: s.title, artist: s.artist,
                             album: s.album, duration: s.duration)
        if newTrack != track {
            if newTrack.id != track?.id { Log.write("track: \(s.title) — \(s.artist) [\(s.app.rawValue)]") }
            track = newTrack
        }

        // Resync the clock when it drifts. Lyrics need this tight; small differences are
        // ignored so the progress bar doesn't jitter. Uses the time the player was sampled.
        let drift = abs(currentPosition(at: s.sampledAt) - s.position)
        if s.isPlaying != isPlaying || drift > 0.2 {
            position = s.position
            positionDate = s.sampledAt
        }
        if s.isPlaying != isPlaying { isPlaying = s.isPlaying }

        if artworkTrackID != s.trackID {
            artworkTrackID = s.trackID
            loadArtwork(for: s)
        }
        if lyricsTrackID != s.trackID {
            lyricsTrackID = s.trackID
            loadLyrics(for: newTrack)
        }
    }

    private func loadLyrics(for track: Track) {
        lyrics = .loading
        activeLine = nil
        let deliver: (LyricsState) -> Void = { [weak self] result in
            guard let self, self.lyricsTrackID == track.id else { return }
            self.lyrics = result
            self.updateActiveLine()
        }
        Task {
            let result = await LyricsService.shared.lyrics(title: track.title, artist: track.artist,
                                                           album: track.album, duration: track.duration)
            DispatchQueue.main.async { deliver(result) }
        }
    }

    private func updateActiveLine() {
        guard case .synced(let l) = lyrics else {
            if activeLine != nil { activeLine = nil }
            return
        }
        let index = l.lineIndex(at: currentPosition())
        if index != activeLine { activeLine = index }
    }

    private func loadArtwork(for s: PlayerSnapshot) {
        let trackID = s.trackID
        let deliver: (NSImage?) -> Void = { [weak self] image in
            guard let self, self.artworkTrackID == trackID else { return }
            self.artwork = image
            self.tint = image.flatMap(Self.averageColor) ?? .gray
        }
        switch s.app {
        case .spotify:
            guard let url = s.artworkURL else { deliver(nil); return }
            URLSession.shared.dataTask(with: url) { data, _, _ in
                let image = data.flatMap(NSImage.init(data:))
                DispatchQueue.main.async { deliver(image) }
            }.resume()
        case .music:
            bridge.musicArtwork(deliver)
        }
    }

    /// Average colour of the artwork, nudged to be vivid enough to tint glass.
    static func averageColor(of image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let ci = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: ci,
            kCIInputExtentKey: CIVector(cgRect: ci.extent)
        ]), let output = filter.outputImage else { return nil }

        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(output, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let color = NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                            blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.usingColorSpace(.deviceRGB)?.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: min(sat * 1.4, 0.9), brightness: max(min(b, 0.75), 0.35), alpha: 1)
    }
}
