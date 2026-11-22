import AppKit
import SwiftUI

// MARK: - Logging (we can't watch a console while the screen is locked)

enum Log {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
        return dir.appendingPathComponent("LockScreenSpike.log")
    }()

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func write(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        FileHandle.standardOutput.write(line.data(using: .utf8)!)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8)!)
            try? handle.close()
        } else {
            try? line.data(using: .utf8)!.write(to: url)
        }
    }
}

// MARK: - Lock detection

final class LockMonitor {
    private(set) var isLocked = false
    var onChange: ((Bool) -> Void)?
    private var timer: Timer?

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Log.write("notification: screenIsLocked")
            self?.update(true)
        }
        center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Log.write("notification: screenIsUnlocked")
            self?.update(false)
        }
        // Fallback poll in case a notification is missed.
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.update(Self.sessionIsLocked())
        }
        update(Self.sessionIsLocked())
    }

    private func update(_ locked: Bool) {
        guard locked != isLocked else { return }
        isLocked = locked
        onChange?(locked)
    }

    static func sessionIsLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}

// MARK: - The test card

final class SpikeState: ObservableObject {
    @Published var taps = 0
    @Published var now = Date()
}

struct SpikeCard: View {
    @ObservedObject var state: SpikeState

    var body: some View {
        VStack(spacing: 10) {
            Text("Lock screen spike")
                .font(.system(size: 22, weight: .bold, design: .rounded))
            Text(state.now.formatted(date: .omitted, time: .standard))
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .opacity(0.8)
            Text("Taps: \(state.taps)")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
            Text("Click this card")
                .font(.system(size: 12))
                .opacity(0.7)
        }
        .foregroundStyle(.white)
        .frame(width: 320, height: 170)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.red.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(0.35), lineWidth: 1)
        )
    }
}

/// Hosting view that takes clicks even though the window is never key.
final class ClickableHostingView<Content: View>: NSHostingView<Content> {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

// MARK: - Lock window controller

final class LockWindowController {
    private var window: NSWindow?
    private let state = SpikeState()
    private var clockTimer: Timer?
    private let useSkyLight: Bool

    init(useSkyLight: Bool) {
        self.useSkyLight = useSkyLight
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        position(window)
        window.orderFrontRegardless()

        if useSkyLight {
            let ok = SkyLight.shared.moveToLockSpace(windowNumber: window.windowNumber)
            Log.write("moveToLockSpace -> \(ok)")
        }
        window.orderFrontRegardless()

        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.state.now = Date()
        }
        let wn = window.windowNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            Log.write("window \(wn) spaces after 0.5s: \(SkyLight.shared.spaces(forWindow: wn))")
        }
        Log.write("window \(window.windowNumber) shown, visible=\(window.isVisible) onActiveSpace=\(window.isOnActiveSpace) level=\(window.level.rawValue)")
    }

    func hide() {
        clockTimer?.invalidate()
        clockTimer = nil
        // Tear the window down on unlock; a fresh one is made on the next lock.
        window?.orderOut(nil)
        window?.close()
        window = nil
        Log.write("window hidden")
    }

    private func makeWindow() -> NSWindow {
        let size = NSSize(width: 320, height: 170)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: 2010) // above loginwindow (2001–2004)
        window.canBecomeVisibleWithoutLogin = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.ignoresMouseEvents = false

        let hosting = ClickableHostingView(rootView: SpikeCard(state: state))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.onClick = { [weak self] in
            guard let self else { return }
            self.state.taps += 1
            Log.write("CLICK received, taps=\(self.state.taps)")
        }
        window.contentView = hosting
        return window
    }

    /// Centered horizontally, a bit below the middle (under the lock-screen clock).
    private func position(_ window: NSWindow) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let f = screen.frame
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.minY + f.height * 0.42))
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = LockMonitor()
    private var controller: LockWindowController!
    private let args = CommandLine.arguments

    func applicationDidFinishLaunching(_ notification: Notification) {
        let noSkyLight = args.contains("--no-skylight")
        Log.write("---- LockScreenSpike started (pid \(getpid()), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)) ----")
        Log.write("SkyLight available: \(SkyLight.shared.isAvailable) missing: \(SkyLight.shared.missingSymbols)")
        Log.write("mode: \(noSkyLight ? "plain window (control test)" : "SkyLight space")")

        controller = LockWindowController(useSkyLight: !noSkyLight)

        if args.contains("--show-now") {
            // Render check without locking.
            controller.show()
            return
        }

        monitor.onChange = { [weak self] locked in
            Log.write("locked = \(locked)")
            if locked { self?.controller.show() } else { self?.controller.hide() }
        }
        monitor.start()
        Log.write("waiting for lock (press ctrl+cmd+Q)")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
