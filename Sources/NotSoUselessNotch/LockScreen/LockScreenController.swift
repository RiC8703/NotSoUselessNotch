import AppKit
import SwiftUI
import Combine
import IOKit.pwr_mgt

/// Hosting view that accepts clicks even though its window is never key.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Shows the glass player above the lock screen while music is loaded.
///
/// Each display gets a window that covers it but is transparent. A 40 ms loop makes it
/// accept the mouse only where we actually draw (the card, or everything in
/// big-cover mode), so the rest of the lock screen behaves as normal. Typing
/// collapses big-cover mode, so the password field is never hidden.
final class LockScreenController {
    private let store: NowPlayingStore
    private let ui = LockUIState()
    private let glass: GlassStyle
    /// `--preview`: always on the desktop, for design work.
    private let designPreview: Bool
    /// Settings is showing where the card will sit (on the desktop, while unlocked).
    private var positionPreview = false
    private var preview: Bool { designPreview || positionPreview }
    /// One full-screen window per display, each with its own centred card.
    private struct Surface {
        let window: NSWindow
        let cardFrame: CGRect   // global AppKit coordinates
        let displayID: CGDirectDisplayID
        let screenFrame: CGRect
    }
    private var surfaces: [Surface] = []
    private var isShown: Bool { !surfaces.isEmpty }
    private var relayoutWork: DispatchWorkItem?
    private var isLocked = false
    private var inputTimer: Timer?
    private var bigCoverOpenedAt = Date.distantPast
    private var lastMouse = NSPoint.zero
    private let typing = TypingDetector()
    private let effects = SystemEffectsMonitor()
    private var pointerMonitor: Any?
    private var awakeAssertion: IOPMAssertionID?
    /// `--card-bottom=`: overrides the position chosen in Settings.
    private let cardBottomOverride: CGFloat?
    /// Where the card's bottom edge sits, as a fraction of screen height from the bottom.
    private var cardBottom: CGFloat { cardBottomOverride ?? CGFloat(AppSettings.shared.cardBottom) }
    private var cancellables: Set<AnyCancellable> = []

    /// - Parameter preview: show on the normal desktop (no lock, no SkyLight) for design work.
    init(store: NowPlayingStore, glass: GlassStyle, preview: Bool, cardBottom: CGFloat?) {
        self.store = store
        self.cardBottomOverride = cardBottom
        self.glass = glass
        self.designPreview = preview

        // Displays come and go (or the built-in one sleeps) while locked: lay out again, or
        // macOS drops our windows onto whatever screen is left at the wrong place.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRelayout()
        }

        let settings = AppSettings.shared
        settings.$lockScreenPlayer.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.update() }
            .store(in: &cancellables)
        // Moving the card in Settings: redraw the preview where it now sits.
        settings.$cardBottom.dropFirst().debounce(for: .milliseconds(40), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isShown, self.preview, !self.isLocked else { return }
                self.relayout(rebuildAll: true)
            }
            .store(in: &cancellables)

        store.onPlayerNotification = { [weak self] in self?.effects.noteExternalChange("player") }
        typing.onCandidate = { [weak store] in store?.refresh() }

        store.$track
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.update() }
            .store(in: &cancellables)

        ui.$mode
            .removeDuplicates()
            .sink { [weak self] mode in
                guard let self else { return }
                if mode != .card, !self.ui.isExpanded {
                    // card → full screen (ui.isExpanded still reads the old value here)
                    self.bigCoverOpenedAt = Date()
                    self.typing.reset()
                }
                Log.write("lock mode = \(mode.rawValue)")
            }
            .store(in: &cancellables)

        // Keep the display awake while lyrics play (the lock screen would dim and sleep).
        Publishers.CombineLatest(ui.$mode, store.$isPlaying)
            .map { mode, playing in mode == .lyrics && playing }
            .removeDuplicates()
            .sink { [weak self] awake in self?.keepAwake(awake) }
            .store(in: &cancellables)
    }

    func setLocked(_ locked: Bool) {
        // A desktop preview window can't go on the lock screen: replace it with the real one.
        if locked, positionPreview {
            positionPreview = false
            if isShown { hide() }
        }
        isLocked = locked
        update()
    }

    /// Shows the card on the desktop where it will sit on the lock screen (needs a song loaded).
    func setPositionPreview(_ on: Bool) {
        guard on != positionPreview, !isLocked else { return }
        positionPreview = on
        if isShown { hide() }
        update()
    }

    private func update() {
        let wanted = (isLocked && AppSettings.shared.lockScreenPlayer) || preview
        let shouldShow = wanted && store.track != nil
        if shouldShow, !isShown {
            show()
        } else if !shouldShow, isShown {
            hide()
        }
    }

    private func show(fade: Bool = true, resetMode: Bool = true) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        if resetMode { ui.mode = .card }
        surfaces = screens.map { makeSurface(on: $0, fade: fade) }
        if fade {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                for surface in surfaces { surface.window.animator().alphaValue = 1 }
            }
        }
        startInputLoop()
        let where_ = screens.map { "\($0.localizedName) \(Int($0.frame.width))×\(Int($0.frame.height))" }
        Log.write("lock player shown on \(where_.joined(separator: ", ")) (glass \(glass.rawValue), preview \(preview))")
    }

    private func makeSurface(on screen: NSScreen, fade: Bool) -> Surface {
        let screenFrame = screen.frame
        let cardFrame = Self.cardFrame(on: screen, bottom: cardBottom)
        let backdrop = glass == .wallpaper ? WallpaperBackdrop.make(for: screen, cardFrame: cardFrame) : nil

        // Card rect in the view's top-left-origin coordinates.
        let cardInView = CGRect(x: cardFrame.minX - screenFrame.minX,
                                y: screenFrame.maxY - cardFrame.maxY,
                                width: cardFrame.width, height: cardFrame.height)

        let window = NSWindow(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered,
                              defer: false, screen: screen)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        if preview {
            window.level = .floating
        } else {
            window.level = NSWindow.Level(rawValue: 2010) // above loginwindow (2001–2004)
            window.canBecomeVisibleWithoutLogin = true
        }

        let root = LockPlayerView(store: store, ui: ui, backdrop: backdrop, glass: glass, cardRect: cardInView)
        let hosting = FirstMouseHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: screenFrame.size)
        window.contentView = hosting
        window.setFrame(screenFrame, display: true)

        window.alphaValue = fade ? 0 : 1
        window.orderFrontRegardless()
        if !preview {
            let moved = SkyLight.shared.moveToLockSpace(windowNumber: window.windowNumber)
            if !moved { Log.write("lock player: window \(window.windowNumber) not moved to lock space") }
            window.orderFrontRegardless()
        }
        return Surface(window: window, cardFrame: cardFrame, displayID: Self.displayID(screen),
                       screenFrame: screenFrame)
    }

    private func hide(resetMode: Bool = true) {
        inputTimer?.invalidate()
        inputTimer = nil
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerMonitor = nil
        if resetMode { ui.mode = .card }
        for surface in surfaces {
            surface.window.orderOut(nil)
            surface.window.close()
        }
        surfaces = []
        if resetMode { Log.write("lock player hidden") }
    }

    /// Match the windows to the current displays, keeping card / big cover / lyrics as is.
    /// Displays that didn't change keep their window; only new or moved ones are built.
    private func relayout(rebuildAll: Bool = false) {
        guard isShown else { return }
        let screens = NSScreen.screens
        var kept: [Surface] = []
        var stale = surfaces
        for screen in screens {
            let id = Self.displayID(screen)
            if !rebuildAll, let index = stale.firstIndex(where: { $0.displayID == id && $0.screenFrame == screen.frame }) {
                kept.append(stale.remove(at: index))
            } else {
                kept.append(makeSurface(on: screen, fade: false))
            }
        }
        for surface in stale {
            surface.window.orderOut(nil)
            surface.window.close()
        }
        guard !kept.isEmpty else { return }
        surfaces = kept
        if !stale.isEmpty || kept.count != screens.count || rebuildAll {
            Log.write("lock player: laid out on \(screens.count) display(s)")
        }
    }

    /// Lay out right away, then once more after the burst of display notifications settles
    /// (the final arrangement can arrive a moment after the first notification).
    private func scheduleRelayout() {
        guard isShown else { return }
        if relayoutWork == nil { relayout() }
        relayoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.relayoutWork = nil
            self?.relayout()
        }
        relayoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    // MARK: Input

    private func startInputLoop() {
        inputTimer?.invalidate()

        // Every click, scroll and trackpad gesture on our window is pointer input, never typing.
        // Catching them here (not just in the 40 ms poll) handles clicks too quick for the poll.
        if pointerMonitor == nil {
            let pointerEvents: NSEvent.EventTypeMask = [
                .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                .otherMouseDown, .otherMouseUp, .leftMouseDragged, .scrollWheel,
                .magnify, .rotate, .swipe, .smartMagnify, .gesture, .beginGesture, .endGesture, .pressure
            ]
            pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: pointerEvents) { [weak self] event in
                self?.typing.lastPointerActivity = Date()
                return event
            }
        }
        inputTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self, !self.surfaces.isEmpty else { return }

            // Pointer activity: cursor movement or a held button (clicks too quick for this
            // poll are caught by the event monitor above).
            let mouse = NSEvent.mouseLocation
            let now = Date()
            if mouse != self.lastMouse || NSEvent.pressedMouseButtons != 0 {
                self.lastMouse = mouse
                self.typing.lastPointerActivity = now
            }

            // Media/system keys show up as volume, brightness or player changes.
            self.effects.poll(now: now)
            self.typing.lastSystemEffect = self.effects.lastChange

            // Typing (the password) collapses big-cover mode.
            if self.ui.isExpanded, now.timeIntervalSince(self.bigCoverOpenedAt) > 0.5,
               case .typing(let reason) = self.typing.tick(now: now) {
                Log.write("typing detected (\(reason)) → back to card")
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { self.ui.mode = .card }
            }

            // Take the mouse only over what we draw.
            for surface in self.surfaces {
                let interactive = self.ui.isExpanded ? surface.window.frame : surface.cardFrame
                let ignore = !interactive.contains(mouse)
                if surface.window.ignoresMouseEvents != ignore { surface.window.ignoresMouseEvents = ignore }
            }
        }
        RunLoop.main.add(inputTimer!, forMode: .common)
    }

    private func keepAwake(_ on: Bool) {
        if on, awakeAssertion == nil {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Showing lyrics on the lock screen" as CFString, &id)
            if result == kIOReturnSuccess { awakeAssertion = id }
            Log.write("keep awake on (\(result == kIOReturnSuccess))")
        } else if !on, let id = awakeAssertion {
            IOPMAssertionRelease(id)
            awakeAssertion = nil
            Log.write("keep awake off")
        }
    }

    /// Horizontally centered, just above the lock screen's user picture and password field.
    private static func cardFrame(on screen: NSScreen, bottom: CGFloat) -> CGRect {
        let f = screen.frame
        let size = LockPlayerLayout.cardSize
        return CGRect(x: (f.midX - size.width / 2).rounded(), y: (f.minY + f.height * bottom).rounded(),
                      width: size.width, height: size.height)
    }
}
