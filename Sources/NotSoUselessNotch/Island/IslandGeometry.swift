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
    case closed, peek, open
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
    var panelSize: CGSize { CGSize(width: 640, height: notch.height + 240) }

    func size(_ phase: IslandPhase, hasTrack: Bool) -> CGSize {
        let w = notch.width, h = notch.height
        switch (phase, hasTrack) {
        case (.closed, false):
            return notch.hasNotch ? CGSize(width: w, height: h) : CGSize(width: 120, height: 28)
        case (.closed, true):
            return CGSize(width: w + side * 2, height: h)
        case (.peek, false):
            return notch.hasNotch ? CGSize(width: w + 24, height: h + 4) : CGSize(width: 140, height: 32)
        case (.peek, true):
            return CGSize(width: w + side * 2 + 70, height: h + 30)
        case (.open, false):
            return CGSize(width: 420, height: h + 92)
        case (.open, true):
            return CGSize(width: 460, height: h + 160)
        }
    }

    func bottomRadius(_ phase: IslandPhase) -> CGFloat {
        switch phase {
        case .closed: return notch.hasNotch ? 10 : 14
        case .peek: return 16
        case .open: return 32
        }
    }

    /// The little concave "ears" where the island meets the top edge of the screen.
    func topRadius(_ phase: IslandPhase) -> CGFloat {
        guard notch.hasNotch else { return 0 }
        return phase == .open ? 12 : 6
    }

    /// The island's frame in global screen coordinates (AppKit, bottom-left origin).
    func frame(_ phase: IslandPhase, hasTrack: Bool) -> CGRect {
        let s = size(phase, hasTrack: hasTrack)
        let f = notch.screen.frame
        return CGRect(x: f.midX - s.width / 2, y: f.maxY - topInset - s.height, width: s.width, height: s.height)
    }

    var panelFrame: CGRect {
        let f = notch.screen.frame
        return CGRect(x: f.midX - panelSize.width / 2, y: f.maxY - panelSize.height,
                      width: panelSize.width, height: panelSize.height)
    }
}
