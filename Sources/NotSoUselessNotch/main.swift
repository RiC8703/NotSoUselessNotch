import AppKit

// Flags:
//   --preview          show the lock-screen player on the normal desktop (design work)
//   --glass=liquid     use Apple's Liquid Glass instead of our wallpaper glass
//   --card-bottom=0.21 card's bottom edge, as a fraction of screen height from the bottom

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = NowPlayingStore()
    private let lockMonitor = LockMonitor()
    private var lockScreen: LockScreenController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        let preview = args.contains("--preview")
        let glass: GlassStyle = args.contains("--glass=liquid") ? .liquid : .wallpaper

        Log.write("---- NotSoUselessNotch started (macOS \(ProcessInfo.processInfo.operatingSystemVersionString)) ----")
        Log.write("SkyLight available: \(SkyLight.shared.isAvailable) missing: \(SkyLight.shared.missingSymbols)")

        if let screen = NSScreen.screens.first { WallpaperBackdrop.preload(for: screen) }
        let cardBottom = args.first(where: { $0.hasPrefix("--card-bottom=") })
            .flatMap { Double($0.dropFirst("--card-bottom=".count)) } ?? 0.21
        lockScreen = LockScreenController(store: store, glass: glass, preview: preview, cardBottom: CGFloat(cardBottom))
        store.start()

        lockMonitor.onChange = { [weak self] locked in self?.lockScreen.setLocked(locked) }
        lockMonitor.start()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
