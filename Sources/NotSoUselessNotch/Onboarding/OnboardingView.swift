import SwiftUI

final class OnboardingState: ObservableObject {
    /// Grown out of the notch (false: notch-sized, while appearing and leaving).
    @Published var expanded = false
    @Published var step = 0
}

/// The first-run welcome: grows out of the notch and walks through what the app does,
/// the optional permissions, the island's look and opening at login.
struct OnboardingView: View {
    @ObservedObject var state: OnboardingState
    @ObservedObject var store: NowPlayingStore
    @ObservedObject var permissions: Permissions
    @ObservedObject private var settings = AppSettings.shared
    let notch: NotchMetrics
    let size: CGSize
    /// Called with the "Open at login" choice.
    let onFinish: (_ openAtLogin: Bool) -> Void

    @State private var openAtLogin = true
    private static let steps = 5
    static let spring = Animation.spring(response: 0.5, dampingFraction: 0.78)

    var body: some View {
        let shape = NotchShape(topRadius: notch.hasNotch ? (state.expanded ? 14 : 6) : 0,
                               bottomRadius: state.expanded ? 34 : 10, floating: !notch.hasNotch)
        let current = state.expanded ? size : CGSize(width: notch.width, height: notch.height)

        ZStack(alignment: .top) {
            shape.fill(.black)
            if state.expanded {
                VStack(spacing: 0) {
                    Color.clear.frame(height: notch.height)
                    page
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(state.step)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 24)),
                                                removal: .opacity.combined(with: .offset(x: -24))))
                    footer
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 22)
                .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            }
        }
        .frame(width: current.width, height: current.height)
        .clipShape(shape)
        .shadow(color: .black.opacity(state.expanded ? 0.45 : 0), radius: 24, y: 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, notch.hasNotch ? 0 : 6)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch state.step {
        case 0: welcome
        case 1: music
        case 2: extras
        case 3: style
        default: done
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(systemName: "record.circle")
                .font(.system(size: 52, weight: .light))
                .symbolEffect(.pulse, options: .repeating)
            Text("Your notch, now useful")
                .font(.system(size: 26, weight: .bold))
            Text("Music, lyrics, a file tray and a little more, right where the notch is. And a glass player on your lock screen.")
                .font(.system(size: 14))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.65))
        }
    }

    private var music: some View {
        VStack(spacing: 16) {
            Title("Works with whatever you play", symbol: "music.note")
            nowPlayingCard
            Text(store.readsAnyApp
                 ? "Spotify, Apple Music, YouTube Music, Amazon Music… anything that shows in Control Center. The app reads macOS's Now Playing with a small helper. Nothing leaves your Mac, apart from looking up lyrics."
                 : "Spotify and Apple Music. macOS will ask once to let NotSoUselessNotch see and control them.")
                .font(.system(size: 12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var nowPlayingCard: some View {
        HStack(spacing: 12) {
            ArtworkView(image: store.artwork, size: 48, radius: 9)
            VStack(alignment: .leading, spacing: 2) {
                if let track = store.track {
                    Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                } else {
                    Text("Play a song in any app").font(.system(size: 14, weight: .semibold))
                    Text("It'll show up here.").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
            if store.track != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 18))
            }
        }
        .padding(12)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: store.track?.id)
    }

    private var extras: some View {
        VStack(spacing: 16) {
            Title("Weather and calendar", symbol: "cloud.sun.fill")
            VStack(spacing: 10) {
                OnboardingPermission(title: "Location", detail: "Weather where you are, rounded to about 1 km",
                                     symbol: "location.fill", status: permissions.location,
                                     action: permissions.requestLocation)
                OnboardingPermission(title: "Calendars", detail: "Today's events, plus five days either side",
                                     symbol: "calendar", status: permissions.calendar,
                                     action: permissions.requestCalendar)
            }
            Text("Both are optional, and you can change them later in Settings.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    private var style: some View {
        VStack(spacing: 16) {
            Title("Make it yours", symbol: "paintbrush.fill")
            HStack(spacing: 12) {
                StyleTile(title: "Liquid Glass", selected: settings.islandGlass) { settings.islandGlass = true }
                StyleTile(title: "Black", selected: !settings.islandGlass) { settings.islandGlass = false }
            }
            Toggle(isOn: $openAtLogin) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Open at login").font(.system(size: 13.5, weight: .medium))
                    Text("So the notch is ready whenever your Mac is.")
                        .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .toggleStyle(.switch)
            .padding(12)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 13) {
            Title("You're all set", symbol: "checkmark.seal.fill")
                .frame(maxWidth: .infinity)
            DoneTip(symbol: "cursorarrow.motionlines", text: "Hover the notch to open it; swipe for more pages.")
            DoneTip(symbol: "tray.and.arrow.down.fill", text: "Drag files onto the notch to hold them for later.")
            DoneTip(symbol: "lock.fill", text: "Lock your Mac (⌃⌘Q) to see the glass player and lyrics.")
            DoneTip(symbol: "record.circle", text: "Settings live in the menu bar icon.")
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if state.step > 0 && state.step < Self.steps - 1 {
                Button("Back") { go(-1) }
                    .buttonStyle(QuietButton())
            } else if state.step == 0 {
                Button("Skip") { onFinish(LaunchAtLogin.shared.isEnabled) }
                    .buttonStyle(QuietButton())
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<Self.steps, id: \.self) { i in
                    Capsule()
                        .fill(.white.opacity(i == state.step ? 0.9 : 0.25))
                        .frame(width: i == state.step ? 16 : 6, height: 6)
                }
            }
            .animation(Self.spring, value: state.step)
            Spacer()
            Button(primaryTitle) {
                if state.step == Self.steps - 1 { onFinish(openAtLogin) } else { go(1) }
            }
            .buttonStyle(PrimaryButton())
        }
    }

    private var primaryTitle: String {
        switch state.step {
        case 0: return "Get Started"
        case Self.steps - 1: return "Done"
        default: return "Continue"
        }
    }

    private func go(_ delta: Int) {
        withAnimation(Self.spring) { state.step = min(max(state.step + delta, 0), Self.steps - 1) }
    }
}

// MARK: Pieces

private struct Title: View {
    let text: String
    let symbol: String
    init(_ text: String, symbol: String) { self.text = text; self.symbol = symbol }

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .medium))
            Text(text).font(.system(size: 21, weight: .bold))
        }
    }
}

private struct OnboardingPermission: View {
    let title: String
    let detail: String
    let symbol: String
    let status: Permissions.Status
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 0)
            switch status {
            case .granted:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 18))
            case .notAsked:
                Button("Allow", action: action).buttonStyle(PrimaryButton(small: true))
            case .denied:
                Button("Settings…", action: action).buttonStyle(QuietButton())
            }
        }
        .padding(12)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct StyleTile: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [.purple.opacity(0.7), .blue.opacity(0.6)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Group {
                    if title == "Black" {
                        NotchShape(topRadius: 5, bottomRadius: 12).fill(.black)
                    } else {
                        NotchShape(topRadius: 5, bottomRadius: 12).fill(.ultraThinMaterial)
                            .overlay(NotchShape(topRadius: 5, bottomRadius: 12).stroke(.white.opacity(0.35), lineWidth: 0.8))
                    }
                }
                .frame(width: 110, height: 46)
            }
            .frame(height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title).font(.system(size: 12.5, weight: .medium))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(selected ? .white.opacity(0.9) : .white.opacity(0.12), lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
        .onPress(action)
    }
}

private struct DoneTip: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.1), in: Circle())
            Text(text).font(.system(size: 13))
        }
    }
}

private struct PrimaryButton: ButtonStyle {
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 12 : 13.5, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, small ? 12 : 16)
            .padding(.vertical, small ? 5 : 8)
            .background(.white.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
    }
}

private struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(configuration.isPressed ? 0.4 : 0.65))
            .padding(.vertical, 8)
            .contentShape(Rectangle())
    }
}
