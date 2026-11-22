import SwiftUI

enum GlassStyle: String {
    /// Our own glass: blurred wallpaper crop + album tint + light rim. Works on the lock screen.
    case wallpaper
    /// Apple's Liquid Glass (macOS 26+). Kept for comparison on the lock screen.
    case liquid
}

enum LockPlayerLayout {
    static let cardSize = CGSize(width: 380, height: 192)
    static let cornerRadius: CGFloat = 34
    static let bigArtSize: CGFloat = 380
}

/// card → (click art) → cover → (click art) → lyrics → (click art) → cover.
/// Clicking the background in cover or lyrics goes back to the card; so does typing.
enum LockMode: String {
    case card, cover, lyrics
}

/// UI state the controller and the view share.
final class LockUIState: ObservableObject {
    @Published var mode: LockMode = .card
    /// Any full-screen mode (covers the system clock and password field).
    var isExpanded: Bool { mode != .card }
}

/// Full-screen, transparent root view.
struct LockPlayerView: View {
    @ObservedObject var store: NowPlayingStore
    @ObservedObject var ui: LockUIState
    let backdrop: NSImage?
    let glass: GlassStyle
    /// The card's frame in this view's (top-left origin) coordinates.
    let cardRect: CGRect

    @Namespace private var ns
    private let spring = Animation.spring(response: 0.55, dampingFraction: 0.82)

    var body: some View {
        ZStack {
            if ui.mode != .card {
                BigCoverBackground(store: store)
                    .transition(.opacity)
                    .onPress { go(.card) }
            }
            switch ui.mode {
            case .card:
                compactCard
                    .position(x: cardRect.midX, y: cardRect.midY)
            case .cover:
                coverLayout
            case .lyrics:
                lyricsLayout
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
    }

    private func go(_ mode: LockMode) {
        withAnimation(spring) { ui.mode = mode }
    }

    // MARK: Card

    private var compactCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                ArtworkView(image: store.artwork, size: 60, radius: 12)
                    .matchedGeometryEffect(id: "art", in: ns)
                    .onPress { go(.cover) }
                TitleBlock(store: store, titleSize: 17, artistSize: 15, alignment: .leading)
                Spacer(minLength: 0)
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .symbolEffect(.variableColor.iterative, isActive: store.isPlaying)
            }
            ProgressRow(store: store)
            Controls(store: store, small: 22, large: 30, spacing: 52)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(width: LockPlayerLayout.cardSize.width, height: LockPlayerLayout.cardSize.height)
        .background(GlassBackground(store: store, backdrop: backdrop, glass: glass))
        .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    // MARK: Big cover

    private var coverLayout: some View {
        VStack(spacing: 0) {
            LockClock(compact: false)
                .padding(.top, 70)
            Spacer(minLength: 24)
            ArtworkView(image: store.artwork, size: LockPlayerLayout.bigArtSize, radius: 26)
                .matchedGeometryEffect(id: "art", in: ns)
                .shadow(color: .black.opacity(0.4), radius: 40, y: 20)
                .onPress { go(.lyrics) }
            TitleBlock(store: store, titleSize: 26, artistSize: 19, alignment: .center)
                .padding(.top, 28)
                .frame(width: 520)
            ProgressRow(store: store)
                .frame(width: LockPlayerLayout.bigArtSize)
                .padding(.top, 18)
            Controls(store: store, small: 28, large: 40, spacing: 70)
                .padding(.top, 10)
            Spacer(minLength: 60)
        }
        .foregroundStyle(.white)
        .transition(.opacity)
    }

    // MARK: Lyrics

    private var lyricsLayout: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                LockClock(compact: true)
                    .padding(.top, 34)
                LyricsContent(store: store)
                    .frame(width: min(geo.size.width * 0.64, 980))
                    .frame(maxHeight: .infinity)
                miniPlayer
                    .padding(.bottom, 36)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .foregroundStyle(.white)
        .transition(.opacity)
    }

    private var miniPlayer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                ArtworkView(image: store.artwork, size: 52, radius: 10)
                    .matchedGeometryEffect(id: "art", in: ns)
                    .onPress { go(.cover) }
                TitleBlock(store: store, titleSize: 16, artistSize: 14, alignment: .leading)
                Spacer(minLength: 12)
                Controls(store: store, small: 18, large: 24, spacing: 22)
            }
            ProgressRow(store: store)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(width: 620)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.white.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1))
        )
    }
}

// MARK: - Lyrics content by state

private struct LyricsContent: View {
    @ObservedObject var store: NowPlayingStore

    var body: some View {
        switch store.lyrics {
        case .synced(let lyrics):
            LinesLyricsView(store: store, lyrics: lyrics)
                .id(store.track?.id) // fresh scroll position per song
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
        case .loading, .idle:
            Message(text: "Loading lyrics…", size: 22)
        case .instrumental:
            Message(text: "♪ Instrumental", size: 30)
        case .notFound:
            Message(text: "No lyrics for this song", size: 26)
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

// MARK: - Pieces

private struct TitleBlock: View {
    @ObservedObject var store: NowPlayingStore
    let titleSize: CGFloat
    let artistSize: CGFloat
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(store.track?.title ?? "Not Playing")
                .font(.system(size: titleSize, weight: .semibold))
                .lineLimit(1)
            Text(store.track?.artist ?? "")
                .font(.system(size: artistSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
    }
}

private struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.white.opacity(0.12))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// The card's glass: our wallpaper glass, or Apple's Liquid Glass.
private struct GlassBackground: View {
    @ObservedObject var store: NowPlayingStore
    let backdrop: NSImage?
    let glass: GlassStyle

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LockPlayerLayout.cornerRadius, style: .continuous)
    }

    var body: some View {
        if glass == .liquid, #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(Color(nsColor: store.tint).opacity(0.25)), in: shape)
        } else {
            ZStack {
                if let backdrop {
                    Image(nsImage: backdrop).resizable()
                } else if let art = store.artwork {
                    // No wallpaper available: a blurred "aura" of the cover.
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        .blur(radius: 40).saturation(1.4)
                } else {
                    Color.black.opacity(0.35)
                }
                Color(nsColor: store.tint).opacity(0.22)
                    .animation(.easeInOut(duration: 0.6), value: store.tint)
                LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.02)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipShape(shape)
            .overlay(rim)
        }
    }

    /// Light catching the edge: bright top-left, faint sides, a second glint bottom-right.
    private var rim: some View {
        shape.strokeBorder(
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.65), location: 0),
                    .init(color: .white.opacity(0.10), location: 0.35),
                    .init(color: .white.opacity(0.06), location: 0.65),
                    .init(color: .white.opacity(0.35), location: 1)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            lineWidth: 1
        )
    }
}

/// The whole screen in the cover's colours: the cover blown up and blurred, then tinted.
private struct BigCoverBackground: View {
    @ObservedObject var store: NowPlayingStore

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(nsColor: store.tint)
                if let art = store.artwork {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 80, opaque: true)
                        .saturation(1.35)
                        .clipped()
                }
                // Darken a bit so white text always reads, and vignette the edges.
                Color.black.opacity(0.22)
                RadialGradient(colors: [.clear, .black.opacity(0.35)],
                               center: .center, startRadius: geo.size.height * 0.3,
                               endRadius: geo.size.height * 0.95)
            }
            .animation(.easeInOut(duration: 0.8), value: store.artwork)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
    }
}

/// Our own clock for the full-screen modes (the system clock is underneath us).
private struct LockClock: View {
    let compact: Bool

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: compact ? 0 : 2) {
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: compact ? 13 : 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Text(context.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))
                    .font(.system(size: compact ? 40 : 104, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .monospacedDigit()
            }
            .shadow(color: .black.opacity(0.15), radius: 12)
        }
    }
}

private struct ProgressRow: View {
    @ObservedObject var store: NowPlayingStore

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !store.isPlaying)) { context in
            let duration = max(store.track?.duration ?? 0, 1)
            let position = store.currentPosition(at: context.date)
            VStack(spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22))
                        Capsule().fill(.white.opacity(0.9))
                            .frame(width: geo.size.width * position / duration)
                    }
                }
                .frame(height: 5)
                HStack {
                    Text(Self.format(position))
                    Spacer()
                    Text("-" + Self.format(duration - position))
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    static func format(_ seconds: Double) -> String {
        let s = max(Int(seconds.rounded(.down)), 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct Controls: View {
    @ObservedObject var store: NowPlayingStore
    let small: CGFloat
    let large: CGFloat
    let spacing: CGFloat

    var body: some View {
        HStack(spacing: spacing) {
            ControlButton(symbol: "backward.fill", size: small) { store.send(.previous) }
            ControlButton(symbol: store.isPlaying ? "pause.fill" : "play.fill", size: large) { store.send(.playPause) }
            ControlButton(symbol: "forward.fill", size: small) { store.send(.next) }
        }
    }
}

private struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var pressed = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size * 1.8, height: size * 1.4)
            .contentShape(Rectangle())
            .scaleEffect(pressed ? 0.82 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: pressed)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in pressed = true }
                    .onEnded { _ in
                        pressed = false
                        action()
                    }
            )
    }
}
