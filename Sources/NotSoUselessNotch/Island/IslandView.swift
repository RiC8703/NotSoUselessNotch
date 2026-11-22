import SwiftUI

final class IslandState: ObservableObject {
    @Published var phase: IslandPhase = .closed
}

/// The island, drawn at the top-center of a fixed transparent panel.
struct IslandView: View {
    @ObservedObject var store: NowPlayingStore
    @ObservedObject var state: IslandState
    let geometry: IslandGeometry
    let onOpen: () -> Void

    @Namespace private var ns
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.68)

    private var hasTrack: Bool { store.track != nil }
    private var phase: IslandPhase { state.phase }
    private var h: CGFloat { geometry.notch.height }

    var body: some View {
        let size = geometry.size(phase, hasTrack: hasTrack)
        let shape = NotchShape(topRadius: geometry.topRadius(phase),
                               bottomRadius: geometry.bottomRadius(phase),
                               floating: !geometry.notch.hasNotch)

        ZStack(alignment: .top) {
            shape.fill(.black)
            content
                .frame(width: size.width, height: size.height, alignment: .top)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        .onPress { if phase != .open { onOpen() } }
        .shadow(color: .black.opacity(phase == .open ? 0.4 : 0), radius: 18, y: 8)
        .padding(.top, geometry.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Self.spring, value: phase)
        .animation(Self.spring, value: hasTrack)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch (phase, hasTrack) {
        case (.open, true):
            openPlayer
        case (.open, false):
            openIdle
        case (_, true):
            VStack(spacing: 0) {
                closedRow
                if phase == .peek {
                    peekTitle
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }
            }
        case (_, false):
            EmptyView()
        }
    }

    // MARK: Closed / peek

    /// Artwork on the left of the notch, equalizer on the right.
    private var closedRow: some View {
        HStack(spacing: 0) {
            ArtworkView(image: store.artwork, size: h - 12, radius: 6)
                .matchedGeometryEffect(id: "art", in: ns)
                .frame(width: geometry.side)
            Spacer(minLength: 0)
            EqualizerBars(isPlaying: store.isPlaying, tint: Color(nsColor: store.tint))
                .frame(width: geometry.side)
        }
        .frame(height: h)
        .padding(.horizontal, phase == .peek ? 8 : 0)
    }

    private var peekTitle: some View {
        HStack(spacing: 6) {
            Text(store.track?.title ?? "")
                .foregroundStyle(.white.opacity(0.92))
            Text("·").foregroundStyle(.white.opacity(0.4))
            Text(store.track?.artist ?? "")
                .foregroundStyle(.white.opacity(0.6))
        }
        .font(.system(size: 12.5, weight: .semibold))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 26)
    }

    // MARK: Open

    private var openPlayer: some View {
        VStack(spacing: 12) {
            Color.clear.frame(height: h - 4) // the notch strip
            HStack(spacing: 14) {
                ArtworkView(image: store.artwork, size: 62, radius: 12)
                    .matchedGeometryEffect(id: "art", in: ns)
                TitleBlock(store: store, titleSize: 15, artistSize: 13, alignment: .leading)
                Spacer(minLength: 8)
                EqualizerBars(isPlaying: store.isPlaying, tint: Color(nsColor: store.tint))
                    .frame(width: 26, height: 20)
            }
            ProgressRow(store: store)
            Controls(store: store, small: 18, large: 26, spacing: 44)
                .padding(.top, -4)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
    }

    /// Nothing playing: one click to start music (Needle 1.2 behavior).
    private var openIdle: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: h)
            HStack(spacing: 14) {
                Image(systemName: "music.note")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.1)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nothing playing").font(.system(size: 15, weight: .semibold))
                    Text("Press play to start your music").font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                ControlButton(symbol: "play.fill", size: 24) { store.startPlayback() }
            }
            .padding(.horizontal, 22)
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .transition(.opacity)
    }
}

/// Four bars bouncing to (pretend) music; flat when paused. Real audio levels come later.
struct EqualizerBars: View {
    let isPlaying: Bool
    let tint: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    let speed = [5.1, 7.3, 6.2, 8.4][i]
                    let level = isPlaying ? 0.3 + 0.7 * abs(sin(t * speed + Double(i) * 1.3)) : 0.2
                    Capsule()
                        .fill(LinearGradient(colors: [tint, .white.opacity(0.9)], startPoint: .bottom, endPoint: .top))
                        .frame(width: 3, height: max(3, 14 * level))
                }
            }
            .frame(height: 14)
        }
        .animation(.easeOut(duration: 0.2), value: isPlaying)
    }
}
