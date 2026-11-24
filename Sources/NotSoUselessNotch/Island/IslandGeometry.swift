import AppKit

/// The physical notch (or, on Macs without one, a floating oval under the top edge).
struct NotchMetrics {
    let screen: NSScreen
    let width: CGFloat
    let height: CGFloat
    let hasNotch: Bool

    /// The built-in display with a notch if there is one, else the main display.
    static func detect() -> NotchMetrics {
        for screen in NSScreen.screens {
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let width = screen.frame.width - left.width - right.width
                let height = screen.safeAreaInsets.top
                if width > 0, height > 0 {
                    return NotchMetrics(screen: screen, width: width, height: height, hasNotch: true)
                }
            }
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        return NotchMetrics(screen: screen, width: 150, height: 30, hasNotch: false)
    }
}

enum IslandPhase: String {
    /// `drop`: a file is being dragged near the notch; the island becomes a drop zone.
    /// `hud`: a brief pop-down (headphones connected) that goes away on its own.
    case closed, peek, open, drop, hud
}

/// What the island has to show, which decides its size.
struct IslandContent: Equatable {
    var hasTrack: Bool
    var trayCount: Int
    /// A full-screen app is showing on the notch's display: closed, the island is just the notch.
    var fullScreen = false
    var hasTray: Bool { trayCount > 0 }
}

/// Every size and radius the island can take, in one place, so the view and the
/// controller's hit-testing always agree.
struct IslandGeometry {
    let notch: NotchMetrics

    /// Room on each side of the notch for the artwork / equalizer while music plays.
    var side: CGFloat { notch.height + 10 }
    /// Gap above a floating island (no notch).
    var topInset: CGFloat { notch.hasNotch ? 0 : 6 }
    /// The panel is fixed at the largest size; the island morphs inside it.
    var panelSize: CGSize { CGSize(width: 640, height: notch.height + 300) }

    /// Height of the tray row (header + tiles) inside the open island.
    static let trayHeight: CGFloat = 104

    func size(_ phase: IslandPhase, _ c: IslandContent) -> CGSize {
        let w = notch.width, h = notch.height
        let busy = c.hasTrack || c.hasTray
        switch phase {
        case .closed:
            if busy && !c.fullScreen { return CGSize(width: w + side * 2, height: h) }
            return notch.hasNotch ? CGSize(width: w, height: h) : CGSize(width: 120, height: 28)
        case .peek:
            if busy { return CGSize(width: w + side * 2 + 70, height: h + 30) }
            return notch.hasNotch ? CGSize(width: w + 24, height: h + 4) : CGSize(width: 140, height: 32)
        case .open:
            // Same size on every page, so swiping between them doesn't make the island jump.
            return CGSize(width: c.hasTray ? 480 : 460, height: h + 160 + (c.hasTray ? Self.trayHeight : 0))
        case .hud:
            return CGSize(width: w + side * 2 + 170, height: h + 32)
        case .drop:
            return CGSize(width: 480, height: h + 124)
        }
    }

    func bottomRadius(_ phase: IslandPhase) -> CGFloat {
        switch phase {
        case .closed: return notch.hasNotch ? 10 : 14
        case .peek, .hud: return 16
        case .open, .drop: return 32
        }
    }

    /// The little concave "ears" where the island meets the top edge of the screen.
    func topRadius(_ phase: IslandPhase) -> CGFloat {
        guard notch.hasNotch else { return 0 }
        return phase == .open || phase == .drop ? 12 : 6
    }

    /// The island's frame in global screen coordinates (AppKit, bottom-left origin).
    func frame(_ phase: IslandPhase, _ c: IslandContent) -> CGRect {
        let s = size(phase, c)
        let f = notch.screen.frame
        return CGRect(x: f.midX - s.width / 2, y: f.maxY - topInset - s.height, width: s.width, height: s.height)
    }

    var panelFrame: CGRect {
        let f = notch.screen.frame
        return CGRect(x: f.midX - panelSize.width / 2, y: f.maxY - panelSize.height,
                      width: panelSize.width, height: panelSize.height)
    }
}
