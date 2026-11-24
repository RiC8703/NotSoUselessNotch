import SwiftUI

final class IslandState: ObservableObject {
    @Published var phase: IslandPhase = .closed
    /// A drag is over the drop zone right now.
    @Published var dropTargeted = false
    /// The open island's page (back to the player each time it closes).
    @Published var page: IslandPage = .player
    /// What the `hud` phase is showing.
    @Published var headphones: HeadphoneEvent?
    /// A full-screen app is up on the notch's display.
    @Published var fullScreen = false
}

/// The island, drawn at the top-center of a fixed transparent panel.
struct IslandView: View {
    @ObservedObject var store: NowPlayingStore
    @ObservedObject var tray: TrayStore
    @ObservedObject var state: IslandState
    let weather: WeatherService
    let calendar: CalendarService
    let controls: SystemControls
    @ObservedObject private var settings = AppSettings.shared
    let geometry: IslandGeometry
    let onOpen: () -> Void

    @Namespace private var ns
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.68)

    /// While a file is being dragged out of the tray, the island shows only the tray.
    private var content: IslandContent {
        IslandContent(hasTrack: store.track != nil && !tray.isDraggingOut, trayCount: tray.items.count,
                      fullScreen: state.fullScreen)
    }
    private var phase: IslandPhase { state.phase }
    private var h: CGFloat { geometry.notch.height }

    var body: some View {
        let size = geometry.size(phase, content)
        let shape = NotchShape(topRadius: geometry.topRadius(phase),
                               bottomRadius: geometry.bottomRadius(phase),
                               floating: !geometry.notch.hasNotch)

        // Glass only while open (closed, the island must stay black to vanish into the notch).
        let glass = settings.islandGlass && (phase == .open || phase == .drop)
        let tint = Color(nsColor: store.tint.blended(withFraction: 0.25, of: .white) ?? store.tint)

        ZStack(alignment: .top) {
            if glass {
                IslandGlass(shape: shape, tint: Color(nsColor: store.tint), notchHeight: h, height: size.height)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            } else {
                shape.fill(.black)
                    .transition(.opacity)
                if phase == .open && content.hasTrack {
                    CoverGlow(artwork: store.artwork, tint: Color(nsColor: store.tint),
                              notchHeight: h, height: size.height)
                        // Pinned to the island's size: a background must never change the layout.
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .transition(.opacity)
                }
            }
            inner
                .frame(width: size.width, height: size.height, alignment: .top)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay { if glass { LightRim(shape: shape, tint: tint, notchHeight: h).transition(.opacity) } }
        .contentShape(shape)
        .onPress { if phase == .closed || phase == .peek || phase == .hud { onOpen() } }
        .shadow(color: .black.opacity(phase == .open || phase == .drop ? 0.4 : 0), radius: 18, y: 8)
        .padding(.top, geometry.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Self.spring, value: phase)
        .animation(Self.spring, value: content)
        .animation(.easeInOut(duration: 0.3), value: settings.islandGlass)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var inner: some View {
        switch phase {
        case .drop:
            VStack(spacing: 0) {
                Color.clear.frame(height: h)
                TrayDropZone(isTargeted: state.dropTargeted, count: tray.items.count)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
            }
            .transition(.opacity)
        case .open:
            VStack(spacing: 10) {
                // The notch strip: page tabs to the left of the notch.
                HStack {
                    PageTabs(state: state)
                    Spacer()
                }
                .frame(height: h - 4)
                pageContent
                    .frame(height: 140, alignment: .top)
                    .id(state.page)
                    .transition(.opacity.combined(with: .offset(y: 6)))
                if content.hasTray {
                    TrayRow(tray: tray)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 22)
            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
        case .hud:
            if let event = state.headphones {
                HeadphoneHUD(event: event, side: geometry.side, notchHeight: h)
                    .transition(.opacity)
            }
        case .closed, .peek:
            if (content.hasTrack || content.hasTray) && !(phase == .closed && content.fullScreen) {
                VStack(spacing: 0) {
                    closedRow
                    if phase == .peek {
                        peekTitle
                            .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                }
            }
        }
    }

    // MARK: Closed / peek

    /// Left of the notch: artwork (or the tray icon). Right: equalizer (or the tray count).
    private var closedRow: some View {
        HStack(spacing: 0) {
            Group {
                if content.hasTrack {
                    ArtworkView(image: store.artwork, size: h - 12, radius: 6)
                        .matchedGeometryEffect(id: "art", in: ns)
                } else {
                    Image(systemName: "tray.full.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: geometry.side)
            Spacer(minLength: 0)
            Group {
                if content.hasTrack {
                    EqualizerBars(isPlaying: store.isPlaying, tint: Color(nsColor: store.tint))
                        .overlay(alignment: .bottomTrailing) {
                            if content.hasTray { TrayBadge(count: tray.items.count).offset(x: 9, y: 7) }
                        }
                } else {
                    TrayBadge(count: tray.items.count)
                }
            }
            .frame(width: geometry.side)
        }
        .frame(height: h)
        .padding(.horizontal, phase == .peek ? 8 : 0)
    }

    private var peekTitle: some View {
        HStack(spacing: 6) {
            if let track = store.track {
                Text(track.title).foregroundStyle(.white.opacity(0.92))
                Text("·").foregroundStyle(.white.opacity(0.4))
                Text(track.artist).foregroundStyle(.white.opacity(0.6))
            } else {
                Text("\(tray.items.count) in tray").foregroundStyle(.white.opacity(0.8))
            }
        }
        .font(.system(size: 12.5, weight: .semibold))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 26)
    }

    // MARK: Open

    @ViewBuilder private var pageContent: some View {
        switch state.page {
        case .player: if content.hasTrack { openPlayer } else { openIdle }
        case .weather: WeatherPage(weather: weather)
        case .calendar: CalendarPage(calendar: calendar)
        case .controls: ControlsPage(controls: controls).padding(.top, 14)
        }
    }

    private var openPlayer: some View {
        VStack(spacing: 12) {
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
    }

    /// Nothing playing: one click to start music (Needle 1.2 behavior).
    private var openIdle: some View {
        VStack(spacing: 0) {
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
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .transition(.opacity)
    }
}

/// The open island's background: the cover blown up and blurred into a colour wash.
/// The notch strip at the top stays pure black so the island still blends with the hardware
/// notch; the colour fades in below it and darkens toward the bottom so controls stay readable.
private struct CoverGlow: View {
    let artwork: NSImage?
    let tint: Color
    let notchHeight: CGFloat
    let height: CGFloat

    var body: some View {
        let notchStop = min(notchHeight / max(height, 1), 0.5)
        ZStack {
            tint.opacity(0.55)
            if let artwork {
                Color.clear.overlay(
                    Image(nsImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                )
                .clipped()
                .blur(radius: 36, opaque: true)
                    .saturation(1.4)
                    .opacity(0.75)
            }
            // Readability: a darker floor under the controls.
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .clear, location: notchStop * 0.85),
                .init(color: .black, location: min(notchStop + 0.22, 1))
            ], startPoint: .top, endPoint: .bottom)
        )
        .animation(.easeInOut(duration: 0.6), value: artwork)
        .allowsHitTesting(false)
    }
}

/// Liquid Glass body for the open island (frosted material before macOS 26). A black band
/// across the notch strip keeps the top joined to the hardware notch.
private struct IslandGlass: View {
    let shape: NotchShape
    let tint: Color
    let notchHeight: CGFloat
    let height: CGFloat

    var body: some View {
        let notchStop = min(notchHeight / max(height, 1), 0.5)
        ZStack(alignment: .top) {
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular.tint(tint.opacity(0.22)), in: shape)
            } else {
                BehindWindowBlur().clipShape(shape)
                tint.opacity(0.15).clipShape(shape)
            }
            // A little extra depth so white text reads on bright backgrounds.
            shape.fill(.black.opacity(0.22))
            // The notch strip: black at the top, melting into the glass.
            LinearGradient(stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: notchStop * 0.9),
                .init(color: .black.opacity(0), location: min(notchStop + 0.14, 1))
            ], startPoint: .top, endPoint: .bottom)
            .clipShape(shape)
        }
        .allowsHitTesting(false)
    }
}

/// The open glass island's edge catching the light in the cover's colours: a band of tones
/// that slowly travels around the rim. Fades out across the notch strip.
private struct LightRim: View {
    let shape: NotchShape
    let tint: Color
    let notchHeight: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12) / 12
            shape
                .stroke(
                    AngularGradient(stops: [
                        .init(color: tint.opacity(0.15), location: 0),
                        .init(color: tint, location: 0.18),
                        .init(color: .white.opacity(0.9), location: 0.26),
                        .init(color: tint.opacity(0.6), location: 0.36),
                        .init(color: tint.opacity(0.12), location: 0.55),
                        .init(color: tint.opacity(0.7), location: 0.75),
                        .init(color: tint.opacity(0.15), location: 1)
                    ], center: .center, angle: .degrees(turn * 360)),
                    lineWidth: 1.4
                )
                .mask(
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: notchHeight + 10)
                        Color.black
                    }
                )
        }
        .allowsHitTesting(false)
    }
}

/// Frosted behind-window blur (fallback before Liquid Glass).
private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct TrayBadge: View {
    let count: Int
    var body: some View {
        Text("\(count)")
            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
            .foregroundStyle(.black)
            .padding(.horizontal, 4.5)
            .frame(minWidth: 15, minHeight: 15)
            .background(Capsule().fill(.white.opacity(0.9)))
            .contentTransition(.numericText())
    }
}

/// Four bars bouncing while music plays (a visual rhythm, not real audio levels); flat when paused.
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
