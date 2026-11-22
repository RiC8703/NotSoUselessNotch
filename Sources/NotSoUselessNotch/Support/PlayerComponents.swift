import SwiftUI

// Player pieces shared by the lock screen and the notch island.

struct TitleBlock: View {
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

struct ArtworkView: View {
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

struct ProgressRow: View {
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

struct Controls: View {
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

struct ControlButton: View {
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
