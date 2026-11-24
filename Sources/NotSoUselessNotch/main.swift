import AppKit

// Flags:
//   --preview          show the lock-screen player on the normal desktop (design work)
//   --glass=liquid     use Apple's Liquid Glass instead of our wallpaper glass
//   --card-bottom=0.21 card's bottom edge, as a fraction of screen height from the bottom

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = NowPlayingStore()
    private let tray = TrayStore()
    private let lockMonitor = LockMonitor()
    private var lockScreen: LockScreenController!
    private var island: IslandController!
    private var statusItem: NSStatusItem!
    private let permissions = Permissions()
    private var settingsWindow: SettingsWindowController!
    private var onboarding: OnboardingController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        let preview = args.contains("--preview")
        let glass: GlassStyle = args.contains("--glass=liquid") ? .liquid : .wallpaper

        Log.write("---- NotSoUselessNotch started (macOS \(ProcessInfo.processInfo.operatingSystemVersionString)) ----")
        Log.write("SkyLight available: \(SkyLight.shared.isAvailable) missing: \(SkyLight.shared.missingSymbols)")

        if let screen = NSScreen.screens.first { WallpaperBackdrop.preload(for: screen) }
        let cardBottom = args.first(where: { $0.hasPrefix("--card-bottom=") })
            .flatMap { Double($0.dropFirst("--card-bottom=".count)) }.map { CGFloat($0) }
        lockScreen = LockScreenController(store: store, glass: glass, preview: preview, cardBottom: cardBottom)
        island = IslandController(store: store, tray: tray)
        setUpStatusItem()
        store.start()

        settingsWindow = SettingsWindowController { [unowned self] in
            SettingsView(store: store, permissions: permissions,
                         setPositionPreview: { [weak self] on in self?.lockScreen.setPositionPreview(on) },
                         showWelcome: { [weak self] in self?.showWelcome() })
        }
        settingsWindow.onClose = { [weak self] in self?.lockScreen.setPositionPreview(false) }
        onboarding = OnboardingController(store: store, permissions: permissions)
        onboarding.onActiveChange = { [weak self] active in self?.island.isSuspended = active }
        if !AppSettings.shared.hasOnboarded {
            // Give the island and the Now Playing helper a moment to settle first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.showWelcome() }
        }

        lockMonitor.onChange = { [weak self] locked in self?.lockScreen.setLocked(locked) }
        lockMonitor.start()
    }
}

extension AppDelegate {
    /// Menu bar icon: the only way to quit a Dock-less app.
    func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "NotSoUselessNotch")
        let menu = NSMenu()
        let title = NSMenuItem(title: "NotSoUselessNotch", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let styleItem = NSMenuItem(title: "Lyrics Style", action: nil, keyEquivalent: "")
        let styles = NSMenu()
        for style in LyricsStyle.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(chooseLyricsStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = "lyrics:" + style.rawValue
            item.image = NSImage(systemSymbolName: style.symbol, accessibilityDescription: nil)
            styles.addItem(item)
        }
        styles.delegate = self
        styleItem.submenu = styles
        menu.addItem(styleItem)

        let islandItem = NSMenuItem(title: "Island Style", action: nil, keyEquivalent: "")
        let islandMenu = NSMenu()
        for (title, tag) in [("Black", "island:black"), ("Liquid Glass", "island:glass")] {
            let item = NSMenuItem(title: title, action: #selector(chooseIslandStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tag
            islandMenu.addItem(item)
        }
        islandMenu.delegate = self
        islandItem.submenu = islandMenu
        menu.addItem(islandItem)


        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let welcomeItem = NSMenuItem(title: "Welcome Tour", action: #selector(openWelcome), keyEquivalent: "")
        welcomeItem.target = self
        menu.addItem(welcomeItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit NotSoUselessNotch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }
}

extension AppDelegate: NSMenuDelegate {
    @objc func openSettings() { settingsWindow.show() }
    @objc func openWelcome() { showWelcome() }

    func showWelcome() {
        onboarding.show()
    }

    @objc func chooseLyricsStyle(_ sender: NSMenuItem) {
        guard let tag = sender.representedObject as? String,
              let style = LyricsStyle(rawValue: String(tag.dropFirst("lyrics:".count))) else { return }
        AppSettings.shared.lyricsStyle = style
    }

    @objc func chooseIslandStyle(_ sender: NSMenuItem) {
        AppSettings.shared.islandGlass = (sender.representedObject as? String) == "island:glass"
    }

    /// Tick the current choices each time a submenu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let s = AppSettings.shared
        let current: Set<String> = ["lyrics:" + s.lyricsStyle.rawValue, s.islandGlass ? "island:glass" : "island:black"]
        for item in menu.items {
            item.state = current.contains(item.representedObject as? String ?? "") ? .on : .off
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
