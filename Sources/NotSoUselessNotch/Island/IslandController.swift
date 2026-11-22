import AppKit
import SwiftUI

/// Hosting view that takes the first click (the panel never becomes key).
private final class IslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the island panel over the notch: hover to peek, click to open, leave to close.
///
/// The panel is a fixed transparent rectangle; the island morphs inside it. A 30 ms loop
/// handles hover and makes the panel take the mouse only over the island itself, so the
/// menu bar around it keeps working.
final class IslandController {
    private let store: NowPlayingStore
    private let state = IslandState()
    private let geometry: IslandGeometry
    private let panel: NSPanel
    private var timer: Timer?
    private var closeWork: DispatchWorkItem?

    init(store: NowPlayingStore) {
        self.store = store
        geometry = IslandGeometry(notch: NotchMetrics.detect())
        Log.write("island: notch \(Int(geometry.notch.width))×\(Int(geometry.notch.height)) hasNotch=\(geometry.notch.hasNotch)")

        panel = NSPanel(contentRect: geometry.panelFrame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = NSWindow.Level(rawValue: 26) // above the menu bar (24) and status items (25)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true

        let root = IslandView(store: store, state: state, geometry: geometry) { [weak self] in
            self?.open()
        }
        let hosting = IslandHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: geometry.panelSize)
        panel.contentView = hosting
        panel.setFrame(geometry.panelFrame, display: true)
        panel.orderFrontRegardless()

        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)

        // Displays changing (lid, external monitor) would need a fresh geometry; for now, log it.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            Log.write("island: screen parameters changed (restart to re-measure)")
        }
    }

    private func open() {
        guard state.phase != .open else { return }
        closeWork?.cancel()
        withAnimation(IslandView.spring) { state.phase = .open }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    private func setPhase(_ phase: IslandPhase) {
        guard state.phase != phase else { return }
        withAnimation(IslandView.spring) { state.phase = phase }
    }

    private func tick() {
        let mouse = NSEvent.mouseLocation
        let hasTrack = store.track != nil
        let island = geometry.frame(state.phase, hasTrack: hasTrack)
        // A little slack so the edge doesn't flicker, and the whole notch counts as "on it".
        let hoverZone = island.union(geometry.frame(.closed, hasTrack: hasTrack)).insetBy(dx: -6, dy: -6)
        let inside = hoverZone.contains(mouse)

        if inside {
            closeWork?.cancel()
            closeWork = nil
            if state.phase == .closed {
                setPhase(.peek)
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        } else if state.phase != .closed, closeWork == nil {
            // Open lingers a little longer than peek, so a quick overshoot doesn't close it.
            let delay = state.phase == .open ? 0.35 : 0.12
            let work = DispatchWorkItem { [weak self] in
                self?.closeWork = nil
                self?.setPhase(.closed)
            }
            closeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        let ignore = !island.contains(mouse)
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }
}
