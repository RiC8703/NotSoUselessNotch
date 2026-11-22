import SwiftUI

/// Where the song is within the lyrics at one instant: shared math for every style.
struct LyricsPlayhead {
    let lyrics: Lyrics
    let time: Double

    var lineIndex: Int? { lyrics.lineIndex(at: time) }

    var line: LyricLine? { lineIndex.map { lyrics.lines[$0] } }

    var nextLine: LyricLine? {
        let i = (lineIndex ?? -1) + 1
        return i < lyrics.lines.count ? lyrics.lines[i] : nil
    }

    /// 0…1 across the current line's span.
    var lineProgress: Double {
        guard let line else { return 0 }
        return Self.clamp((time - line.start) / max(line.end - line.start, 0.1))
    }

    /// The word being sung: the last word that has started (stays lit until the next one).
    var wordIndex: Int? {
        guard let line, !line.words.isEmpty else { return nil }
        return line.words.lastIndex(where: { $0.start <= time })
    }

    func progress(of word: LyricWord) -> Double {
        Self.clamp((time - word.start) / max(word.end - word.start, 0.05))
    }

    static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
}

/// A stable pseudo-random number in 0…1 for a seed (positions, tilts) that doesn't change per frame.
func seededRandom(_ seed: Int) -> Double {
    var x = UInt64(bitPattern: Int64(seed)) &+ 0x9E3779B97F4A7C15
    x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
    x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
    x = x ^ (x >> 31)
    return Double(x % 10_000) / 10_000
}

/// Blur as a transition (SwiftUI has none built in).
struct BlurModifier: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

extension AnyTransition {
    static func blur(_ radius: CGFloat) -> AnyTransition {
        .modifier(active: BlurModifier(radius: radius), identity: BlurModifier(radius: 0))
    }
}
