import AppKit
import SwiftUI

/// Hosting view that takes the first click (the panel never becomes key) and accepts file drops
/// for the tray while the island is a drop zone.
private final class IslandHostingView<Content: View>: NSHostingView<Content> {
    /// The drop zone in global screen coordinates, or nil when not accepting drops.
    var dropFrame: () -> CGRect? = { nil }
    var onTargetChange: (Bool) -> Void = { _ in }
    var onDrop: (NSPasteboard, _ copy: Bool) -> Bool = { _, _ in false }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes(TrayStore.acceptedTypes)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Two-finger horizontal swipe: -1 = previous page, +1 = next. (Scrolls over the tray's own
    /// scroll view never get here: that view handles them first.)
    var onSwipe: (Int) -> Void = { _ in }
    private var swipeTotal: CGFloat = 0
    private var swipeFired = false

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began {
            swipeTotal = 0
            swipeFired = false
        }
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            swipeTotal += event.scrollingDeltaX
        }
        if !swipeFired, abs(swipeTotal) > 40 {
            swipeFired = true
            onSwipe(swipeTotal < 0 ? 1 : -1)
        }
        if event.phase == .ended || event.phase == .cancelled {
            swipeTotal = 0
            swipeFired = false
        }
    }

    private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
        // Our own tray items dragged back over the island: not a drop.
        guard sender.draggingSource == nil, let window, let zone = dropFrame() else { return [] }
        return zone.contains(window.convertPoint(toScreen: sender.draggingLocation)) ? .copy : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = operation(for: sender)
        onTargetChange(op != [])
        return op
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = operation(for: sender)
        onTargetChange(op != [])
        return op
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargetChange(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargetChange(false)
        guard operation(for: sender) != [] else { return false }
        return onDrop(sender.draggingPasteboard, NSEvent.modifierFlags.contains(.command))
    }
}

/// Owns the island panel over the notch: hover (or click) to open, leave to close,
/// and drag a file near it to drop it in the tray.
///
/// The panel is a fixed transparent rectangle; the island morphs inside it. A 30 ms loop
/// handles hover and drag detection, and makes the panel take the mouse only over the
/// island itself, so the menu bar around it keeps working.
final class IslandController {
    private let store: NowPlayingStore
    private let tray: TrayStore
    private let state = IslandState()
    private var geometry: IslandGeometry
    private var hosting: IslandHostingView<IslandView>!
    private var remeasureWork: DispatchWorkItem?
    private var hudWork: DispatchWorkItem?
    private let weather = WeatherService()
    private let calendar = CalendarService()
    private let controls = SystemControls()
    private let headphones = HeadphoneMonitor()
    private let panel: NSPanel
    private var timer: Timer?
    private var closeWork: DispatchWorkItem?
    private var openWork: DispatchWorkItem?

    // Drag detection: a file drag is in progress when the drag pasteboard changed while
    // the button is held, and it carries something the tray accepts.
    private var dragBaseline = NSPasteboard(name: .drag).changeCount
    private var fileDragActive = false

    /// While a file is being dragged out of the tray, the island shows only the tray.
    private var content: IslandContent {
        IslandContent(hasTrack: store.track != nil && !tray.isDraggingOut, trayCount: tray.items.count,
                      fullScreen: state.fullScreen)
    }

    init(store: NowPlayingStore, tray: TrayStore) {
        self.store = store
        self.tray = tray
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

        let hosting = IslandHostingView(rootView: makeRoot())
        self.hosting = hosting
        hosting.frame = NSRect(origin: .zero, size: geometry.panelSize)
        hosting.dropFrame = { [weak self] in
            guard let self, self.state.phase == .drop else { return nil }
            return self.geometry.frame(.drop, self.content)
        }
        hosting.onTargetChange = { [weak self] targeted in
            guard let self, self.state.dropTargeted != targeted else { return }
            self.state.dropTargeted = targeted
        }
        hosting.onDrop = { [weak self] pasteboard, copy in
            self?.handleDrop(pasteboard, copy: copy) ?? false
        }
        hosting.onSwipe = { [weak self] direction in self?.swipe(direction) }
        panel.contentView = hosting
        panel.setFrame(geometry.panelFrame, display: true)
        panel.orderFrontRegardless()

        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)

        headphones.onConnect = { [weak self] event in self?.showHeadphones(event) }
        headphones.start()

        // Follow display changes: monitor plugged in or out, lid closed, resolution, wake.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRemeasure()
        }
        // Full-screen apps: shrink back to the plain notch while one is showing.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.updateFullScreen()
        }
        updateFullScreen()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRemeasure()
        }
    }

    private func makeRoot() -> IslandView {
        IslandView(store: store, tray: tray, state: state, weather: weather, calendar: calendar,
                   controls: controls, geometry: geometry) { [weak self] in
            self?.open()
        }
    }

    /// Move right away, then check once more after the burst of display notifications settles
    /// (remeasure does nothing if the island is already in the right place).
    private func scheduleRemeasure() {
        if remeasureWork == nil { remeasure() }
        remeasureWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.remeasureWork = nil
            self?.remeasure()
        }
        remeasureWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Re-detects the notch (or picks a screen for the floating island) and moves the island there.
    private func remeasure() {
        let fresh = IslandGeometry(notch: NotchMetrics.detect())
        let old = geometry.notch
        guard fresh.panelFrame != geometry.panelFrame || fresh.notch.hasNotch != old.hasNotch
                || fresh.notch.width != old.width || fresh.notch.height != old.height else { return }
        geometry = fresh
        closeWork?.cancel(); closeWork = nil
        openWork?.cancel(); openWork = nil
        state.phase = .closed
        state.dropTargeted = false
        hosting.rootView = makeRoot()
        hosting.frame = NSRect(origin: .zero, size: geometry.panelSize)
        panel.setFrame(geometry.panelFrame, display: true)
        panel.orderFrontRegardless()
        updateFullScreen()
        Log.write("island: re-measured → \(fresh.notch.hasNotch ? "notch" : "floating") \(Int(fresh.notch.width))×\(Int(fresh.notch.height)) on \(fresh.notch.screen.localizedName)")
    }

    private func updateFullScreen() {
        let id = geometry.notch.screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let full = id.map { SkyLight.shared.isFullScreenSpace(onDisplay: $0) } ?? false
        guard full != state.fullScreen else { return }
        Log.write("island: full screen \(full ? "on" : "off")")
        withAnimation(IslandView.spring) { state.fullScreen = full }
    }

    private func open() {
        openWork?.cancel()
        openWork = nil
        guard state.phase != .open else { return }
        closeWork?.cancel()
        closeWork = nil
        setPhase(.open)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    private func setPhase(_ phase: IslandPhase) {
        guard state.phase != phase else { return }
        if phase != .hud { hudWork?.cancel(); hudWork = nil }
        withAnimation(IslandView.spring) { state.phase = phase }
        if phase == .closed { state.page = .player }
    }

    private func swipe(_ direction: Int) {
        guard state.phase == .open else { return }
        let pages = IslandPage.allCases
        let next = state.page.rawValue + direction
        guard pages.indices.contains(next) else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { state.page = pages[next] }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Headphones connected: drop down briefly with their battery, unless the island is busy.
    private func showHeadphones(_ event: HeadphoneEvent) {
        guard state.phase == .closed || state.phase == .hud else { return }
        Log.write("island: headphones HUD \(event.name) L\(event.left ?? -1) R\(event.right ?? -1) C\(event.caseLevel ?? -1)")
        state.headphones = event
        setPhase(.hud)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        hudWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.phase == .hud else { return }
            self.setPhase(.closed)
        }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }

    private func handleDrop(_ pasteboard: NSPasteboard, copy: Bool) -> Bool {
        let added = tray.add(from: pasteboard, copy: copy)
        Log.write("tray: drop \(added ? "accepted" : "had nothing usable")\(copy ? " (copy)" : "")")
        if added {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            // Show the tray with the new item; hover logic closes it once the cursor leaves.
            setPhase(.open)
        }
        return added
    }

    // MARK: Loop

    private var tickCount = 0

    /// Paused (stays a plain closed notch) while something else, like the welcome tour, is there.
    var isSuspended = false {
        didSet {
            guard isSuspended != oldValue else { return }
            openWork?.cancel(); openWork = nil
            closeWork?.cancel(); closeWork = nil
            if isSuspended { setPhase(.closed) }
            panel.ignoresMouseEvents = true
        }
    }

    private func tick() {
        if isSuspended { return }
        // The space notification can arrive before the switch finishes; re-check twice a second.
        tickCount += 1
        if tickCount % 15 == 0 { updateFullScreen() }
        let mouse = NSEvent.mouseLocation
        updateDragState()

        if fileDragActive {
            tickDrag(mouse)
        } else {
            tickHover(mouse)
        }

        let island = geometry.frame(state.phase, content)
        let ignore = !island.contains(mouse)
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    private func updateDragState() {
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        let pasteboard = NSPasteboard(name: .drag)

        if !pressed {
            dragBaseline = pasteboard.changeCount
            if fileDragActive {
                fileDragActive = false
                // Let a drop that's being delivered finish before the zone shrinks.
                if state.phase == .drop {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        guard let self, self.state.phase == .drop else { return }
                        self.state.dropTargeted = false
                        self.setPhase(.closed)
                    }
                }
            }
            return
        }

        guard !fileDragActive, !tray.isDraggingOut, pasteboard.changeCount != dragBaseline else { return }
        let types = Set(pasteboard.types ?? [])
        if !types.isDisjoint(with: TrayStore.acceptedTypes) {
            fileDragActive = true
        } else {
            dragBaseline = pasteboard.changeCount // some other kind of drag; ignore it
        }
    }

    /// While a file is dragged: become a drop zone when the cursor comes near the notch.
    private func tickDrag(_ mouse: NSPoint) {
        let near = geometry.frame(.closed, content).insetBy(dx: -240, dy: -150)
        let zone = geometry.frame(.drop, content).insetBy(dx: -30, dy: -30)
        let attract = state.phase == .drop ? near.union(zone) : near

        if attract.contains(mouse) {
            closeWork?.cancel()
            closeWork = nil
            if state.phase != .drop {
                setPhase(.drop)
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        } else if state.phase == .drop {
            state.dropTargeted = false
            setPhase(.closed)
        }
    }

    /// Normal hover: open after a short dwell (no click needed), close after the cursor leaves.
    private func tickHover(_ mouse: NSPoint) {
        let island = geometry.frame(state.phase, content)
        // A little slack so the edge doesn't flicker, and the whole notch counts as "on it".
        let hoverZone = island.union(geometry.frame(.closed, content)).insetBy(dx: -6, dy: -6)

        if hoverZone.contains(mouse) || tray.isDraggingOut {
            closeWork?.cancel()
            closeWork = nil
            if state.phase == .closed || state.phase == .hud, openWork == nil {
                // The dwell stops a cursor passing along the menu bar from popping it open.
                let work = DispatchWorkItem { [weak self] in
                    self?.openWork = nil
                    self?.open()
                }
                openWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
            }
        } else {
            openWork?.cancel()
            openWork = nil
        }

        // (The headphones pop-down closes on its own timer.)
        if !(hoverZone.contains(mouse) || tray.isDraggingOut), state.phase != .closed, state.phase != .hud, closeWork == nil {
            // Open lingers a little longer than peek, so a quick overshoot doesn't close it.
            let delay = state.phase == .open ? 0.35 : 0.12
            let work = DispatchWorkItem { [weak self] in
                self?.closeWork = nil
                self?.setPhase(.closed)
            }
            closeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }
}
