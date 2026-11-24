import SwiftUI

/// Everything in the settings window. Changes apply immediately.
struct SettingsView: View {
    @ObservedObject var store: NowPlayingStore
    @ObservedObject var permissions: Permissions
    /// Shows / hides the lock-screen card on the desktop while its position is adjusted.
    let setPositionPreview: (Bool) -> Void
    let showWelcome: () -> Void

    var body: some View {
        TabView {
            GeneralPane(store: store, permissions: permissions, showWelcome: showWelcome)
                .tabItem { Label("General", systemImage: "gearshape") }
            IslandPane()
                .tabItem { Label("Island", systemImage: "capsule.tophalf.filled") }
            LockScreenPane(store: store, setPositionPreview: setPositionPreview)
                .tabItem { Label("Lock Screen", systemImage: "lock") }
            AboutPane()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: General

private struct GeneralPane: View {
    @ObservedObject var store: NowPlayingStore
    @ObservedObject var permissions: Permissions
    @ObservedObject private var login = LaunchAtLogin.shared
    let showWelcome: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { login.isEnabled }, set: { login.set($0) }))
                if login.needsApproval {
                    Note("Allow it in System Settings → General → Login Items.")
                } else if !login.isInApplications {
                    Note("Keep the app in Applications so this keeps working.")
                }
            }

            Section("Music") {
                LabeledContent("Source") {
                    HStack(spacing: 6) {
                        Circle().fill(store.readsAnyApp ? .green : .orange).frame(width: 7, height: 7)
                        Text(store.readsAnyApp ? "Any app" : "Spotify and Music only")
                    }
                }
                LabeledContent("Now playing") {
                    if let track = store.track {
                        Text("\(track.title) — \(track.artist)").lineLimit(1).truncationMode(.tail)
                    } else {
                        Text("Nothing").foregroundStyle(.secondary)
                    }
                }
                Note(store.readsAnyApp
                     ? "Works with Spotify, Apple Music, YouTube Music and other players in your browser, Amazon Music, and anything else that shows in Control Center."
                     : "The system's Now Playing isn't available, so only Spotify and Music work (macOS asks once to let the app control them).")
            }

            Section("Optional permissions") {
                PermissionRow(title: "Location", detail: "Weather for where you are",
                              symbol: "location.fill", status: permissions.location,
                              action: permissions.requestLocation)
                PermissionRow(title: "Calendars", detail: "Your events on the Calendar page",
                              symbol: "calendar", status: permissions.calendar,
                              action: permissions.requestCalendar)
            }

            Section {
                Button("Show the Welcome Tour", action: showWelcome)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            permissions.refresh()
            login.refresh()
        }
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let symbol: String
    let status: Permissions.Status
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch status {
            case .granted:
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.green)
            case .notAsked:
                Button("Allow…", action: action)
            case .denied:
                Button("Open Settings…", action: action)
            }
        }
    }
}

// MARK: Island

private struct IslandPane: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Picker("Open island", selection: $settings.islandGlass) {
                    Text("Liquid Glass").tag(true)
                    Text("Black").tag(false)
                }
                .pickerStyle(.segmented)
                Note("Black tints the island with the cover's colours. Closed, the island is always black so it blends into the notch.")
            }

            Section("File tray") {
                Picker("Keep files for", selection: $settings.trayLifetime) {
                    ForEach(TrayLifetime.allCases) { Text($0.title).tag($0) }
                }
                Note("Drag a file to the notch to hold it; drag it out when you need it. Hold ⌘ while dropping to keep a copy instead of a link. Hold ⌥ while dragging out to leave it in the tray.")
            }

            Section("Tips") {
                Tip(symbol: "cursorarrow.motionlines", text: "Hover the notch to open the island.")
                Tip(symbol: "hand.draw", text: "Swipe with two fingers for Weather, Calendar and Controls.")
                Tip(symbol: "arrow.up.left.and.arrow.down.right", text: "In a full-screen app, the island shrinks back to the notch.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Lock screen

private struct LockScreenPane: View {
    @ObservedObject var store: NowPlayingStore
    @ObservedObject private var settings = AppSettings.shared
    let setPositionPreview: (Bool) -> Void
    @State private var previewing = false

    var body: some View {
        Form {
            Section {
                Toggle("Show the player on the lock screen", isOn: $settings.lockScreenPlayer)
            }

            Section("Card position") {
                HStack {
                    Image(systemName: "arrow.down.to.line").foregroundStyle(.secondary)
                    Slider(value: $settings.cardBottom, in: 0.08...0.6)
                    Image(systemName: "arrow.up.to.line").foregroundStyle(.secondary)
                }
                HStack {
                    Toggle("Preview on the desktop", isOn: $previewing)
                        .disabled(store.track == nil)
                    Spacer()
                    Button("Reset") { settings.cardBottom = AppSettings.defaultCardBottom }
                        .disabled(abs(settings.cardBottom - AppSettings.defaultCardBottom) < 0.001)
                }
                Note(store.track == nil
                     ? "Play something to preview the card."
                     : "The default sits just above the password field.")
            }
            .disabled(!settings.lockScreenPlayer)

            Section("Lyrics") {
                Picker("Style", selection: $settings.lyricsStyle) {
                    ForEach(LyricsStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbol).tag(style)
                    }
                }
                Note("On the lock screen: click the cover for the big cover, then the lyrics button. Typing your password always brings back the small card.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: previewing) { _, on in setPositionPreview(on) }
        .onChange(of: store.track == nil) { _, none in if none { previewing = false } }
        .onDisappear {
            previewing = false
            setPositionPreview(false)
        }
    }
}

// MARK: About

private struct AboutPane: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "record.circle")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            VStack(spacing: 3) {
                Text("NotSoUselessNotch").font(.title2.weight(.semibold))
                Text("Version \(version)").foregroundStyle(.secondary)
            }
            Text("Lyrics from LRCLIB · Weather from Open-Meteo\nYour location is rounded to about 1 km before it's sent.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack {
                Button("Open Log") {
                    let log = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Logs/NotSoUselessNotch.log")
                    NSWorkspace.shared.open(log)
                }
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity)
    }
}

// MARK: Bits

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Tip: View {
    let symbol: String
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary)
        }
    }
}
