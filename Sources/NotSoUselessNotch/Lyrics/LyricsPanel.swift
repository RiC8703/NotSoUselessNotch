import SwiftUI


/// Lyrics in the chosen style, or a message (loading / none / unsynced / instrumental).
/// Used by the lock screen.
struct LyricsPanel: View {
    @ObservedObject var store: NowPlayingStore
    @ObservedObject private var settings = AppSettings.shared

    /// The cover's colour, lifted so it reads on the dark lyrics background.
    private var accent: Color { Color(nsColor: store.tint.blended(withFraction: 0.35, of: .white) ?? store.tint) }

    var body: some View {
        switch store.lyrics {
        case .synced(let lyrics):
            GeometryReader { geo in
                styled(lyrics, size: geo.size)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .id("\(store.track?.id ?? "")-\(settings.lyricsStyle.rawValue)") // fresh state per song and style
            .transition(.opacity.combined(with: .blur(10)))
            .animation(.easeInOut(duration: 0.4), value: settings.lyricsStyle)
        case .plain(let lines):
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Message(text: "These lyrics aren't synced", size: 15)
                        .padding(.bottom, 10)
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 30, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(.vertical, 60)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 980)
        case .loading, .idle:
            Message(text: "Loading lyrics…", size: 22)
        case .instrumental:
            Message(text: "♪ Instrumental", size: 30)
        case .notFound:
            Message(text: "No lyrics for this song", size: 26)
        }
    }

    @ViewBuilder private func styled(_ lyrics: Lyrics, size: CGSize) -> some View {
        switch settings.lyricsStyle {
        case .lines:
            LinesLyricsView(store: store, lyrics: lyrics)
                .frame(width: min(size.width * 0.64, 980))
        case .bigWords:
            BigWordsLyricsView(store: store, lyrics: lyrics, accent: accent)
        case .lens:
            LensLyricsView(store: store, lyrics: lyrics)
                .frame(maxWidth: 1100)
        case .stars:
            StarsLyricsView(store: store, lyrics: lyrics, accent: accent)
        case .terminal:
            TerminalLyricsView(store: store, lyrics: lyrics)
                .frame(maxWidth: 1050, maxHeight: 620)
        }
    }

    private struct Message: View {
        let text: String
        let size: CGFloat
        var body: some View {
            Text(text)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
