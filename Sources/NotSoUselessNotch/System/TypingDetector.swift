import AppKit

/// Detects typing (the user entering their password) while the screen is locked,
/// without any permission.
///
/// What we know from testing on the lock screen:
/// - CGEventSource key-down counters are frozen while locked (secure input).
/// - IOHIDSystem `HIDIdleTime` resets on any input: keys, but also a trackpad
///   touch, which lands *before* the click event.
///
/// So:
/// 1. If a key is physically down (CGEventSource key state), it's typing.
/// 2. Otherwise, unexplained input (idle reset, no pointer activity) starts a
///    candidate. It's confirmed as typing after 0.5 s unless pointer activity
///    follows (the touch became a click or move), a media/system key's effect shows
///    up (volume, mute, brightness, player state), or the input was continuous (a
///    finger resting on the trackpad reports nonstop; key presses are discrete).
///
/// Key state (step 1) is also hidden while locked; kept because it is free and
/// would catch typing instantly if a future macOS exposes it.
final class TypingDetector {
    /// Set by the owner on cursor movement, held buttons, and every pointer event our window gets.
    var lastPointerActivity = Date.distantPast
    /// Set by the owner when volume, mute, brightness or the player changes (media/system keys).
    var lastSystemEffect = Date.distantPast
    /// Called when a candidate starts, so the owner can ask the player for fresh state right away
    /// (next/previous/play keys only show up as a player change).
    var onCandidate: (() -> Void)?

    private var candidateStart: Date?
    private var candidateContinuous = true

    private let verifyWindow: TimeInterval = 0.5
    private let pointerGrace: TimeInterval = 0.6

    enum Result { case none, typing(reason: String) }

    func reset() {
        candidateStart = nil
    }

    func tick(now: Date = Date()) -> Result {
        if let key = Self.keyDown() {
            candidateStart = nil
            return .typing(reason: "key state (keycode \(key))")
        }

        let idle = HIDIdle.seconds() ?? .infinity

        if let start = candidateStart {
            if lastPointerActivity >= start.addingTimeInterval(-0.05) {
                candidateStart = nil
                Log.write("typing candidate cancelled: pointer activity followed")
                return .none
            }
            if lastSystemEffect >= start.addingTimeInterval(-0.15) {
                candidateStart = nil
                Log.write("typing candidate cancelled: media/system key (volume, brightness or player changed)")
                return .none
            }
            if idle >= 0.03 { candidateContinuous = false }
            if now.timeIntervalSince(start) >= verifyWindow {
                candidateStart = nil
                if candidateContinuous {
                    Log.write("typing candidate cancelled: continuous input (finger on trackpad?)")
                    return .none
                }
                return .typing(reason: "HID idle reset with no pointer activity")
            }
            return .none
        }

        let pointerRecent = now.timeIntervalSince(lastPointerActivity) < pointerGrace
        if idle < 0.1, !pointerRecent {
            candidateStart = now.addingTimeInterval(-idle)
            candidateContinuous = true
            onCandidate?()
        }
        return .none
    }

    /// The first key code that's physically down, if any. Modifiers are skipped so a held
    /// ⌘/⌥ while clicking doesn't count.
    private static func keyDown() -> CGKeyCode? {
        let modifiers: Set<CGKeyCode> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        for code in CGKeyCode(0)..<CGKeyCode(128) where !modifiers.contains(code) {
            if CGEventSource.keyState(.hidSystemState, key: code) { return code }
        }
        return nil
    }
}
