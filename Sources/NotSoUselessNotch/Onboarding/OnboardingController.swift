import AppKit
import SwiftUI

private final class OnboardingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class OnboardingHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Shows the welcome tour under the notch. The island steps aside while it's up.
final class OnboardingController {
    private let store: NowPlayingStore
    private let permissions: Permissions
    private let state = OnboardingState()
    private var panel: NSPanel?
    /// Called when the tour opens (true) and once it's gone (false).
    var onActiveChange: ((Bool) -> Void)?

    private static let size = CGSize(width: 460, height: 390)

    init(store: NowPlayingStore, permissions: Permissions) {
        self.store = store
        self.permissions = permissions
    }

    var isShowing: Bool { panel != nil }

    func show() {
        guard panel == nil else {
            NSApp.activate(ignoringOtherApps: true)
            panel?.makeKeyAndOrderFront(nil)
            return
        }
        let notch = NotchMetrics.detect()
        let size = CGSize(width: Self.size.width, height: Self.size.height + notch.height)
        let screen = notch.screen.frame
        let frame = CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 30,
                           width: size.width, height: size.height + 30)

        let panel = OnboardingPanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: 27) // just above the island
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false

        state.step = 0
        state.expanded = false
        let view = OnboardingView(state: state, store: store, permissions: permissions, notch: notch, size: size) {
            [weak self] openAtLogin in self?.finish(openAtLogin: openAtLogin)
        }
        let hosting = OnboardingHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = hosting
        panel.setFrame(frame, display: true)
        self.panel = panel

        onActiveChange?(true)
        permissions.refresh()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            withAnimation(OnboardingView.spring) { self?.state.expanded = true }
        }
        Log.write("onboarding: shown")
    }

    private func finish(openAtLogin: Bool) {
        let login = LaunchAtLogin.shared
        if openAtLogin != login.isEnabled { login.set(openAtLogin) }
        AppSettings.shared.hasOnboarded = true
        Log.write("onboarding: finished (open at login \(openAtLogin))")

        // Shrink back into the notch, then go.
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { state.expanded = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.panel?.orderOut(nil)
            self?.panel = nil
            self?.onActiveChange?(false)
        }
    }
}
