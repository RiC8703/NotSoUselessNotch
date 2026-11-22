import SwiftUI

/// "Stars": lyrics drawn as constellations over a twinkling sky. Each word of the line is a
/// star; when it's sung the star lights up, its label appears, and a line is drawn to it from
/// the previous star. The previous line's constellation fades out as the next begins.
struct StarsLyricsView: View {
    @ObservedObject var store: NowPlayingStore
    let lyrics: Lyrics
    let accent: Color

    var body: some View {
        TimelineView(.animation(paused: !store.isPlaying)) { context in
            let time = store.currentPosition(at: context.date)
            let clock = context.date.timeIntervalSinceReferenceDate
            Canvas { gc, size in
                drawSky(gc, size: size, clock: clock)
                let head = LyricsPlayhead(lyrics: lyrics, time: time)
                let field = CGRect(x: size.width * 0.12, y: size.height * 0.22,
                                   width: size.width * 0.76, height: size.height * 0.5)

                // The previous constellation fades out over ~1 s.
                if let i = head.lineIndex, i > 0 {
                    let prev = lyrics.lines[i - 1]
                    let fade = 1 - LyricsPlayhead.clamp((time - lyrics.lines[i].start) / 1.0)
                    if fade > 0, !prev.isInterlude {
                        drawConstellation(gc, line: prev, in: field, time: time, alpha: fade * 0.6, allLit: true)
                    }
                }
                if let line = head.line {
                    if line.isInterlude {
                        drawInterlude(gc, size: size, progress: head.lineProgress, clock: clock)
                    } else {
                        let appear = LyricsPlayhead.clamp((time - line.start) / 0.5)
                        drawConstellation(gc, line: line, in: field, time: time, alpha: appear, allLit: false)
                    }
                }
            }
        }
    }

    // MARK: Sky

    private func drawSky(_ gc: GraphicsContext, size: CGSize, clock: Double) {
        for i in 0..<160 {
            let x = seededRandom(i * 3 + 1) * size.width
            let y = seededRandom(i * 3 + 2) * size.height
            let r = 0.5 + seededRandom(i * 3 + 3) * 1.3
            let twinkle = 0.55 + 0.45 * sin(clock * (0.6 + seededRandom(i + 500) * 1.8) + Double(i))
            let a = (0.15 + seededRandom(i + 900) * 0.5) * twinkle
            gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                    with: .color(.white.opacity(a)))
        }
    }

    // MARK: Constellation

    /// Star positions for a line: left to right with a gentle seeded wobble; long lines zigzag
    /// onto a second row (running right to left so the path continues naturally).
    private func stars(for line: LyricLine, in rect: CGRect) -> [CGPoint] {
        let n = line.words.count
        let twoRows = n > 7
        let firstRow = twoRows ? (n + 1) / 2 : n
        return (0..<n).map { i in
            let row = i < firstRow ? 0 : 1
            let k = row == 0 ? i : i - firstRow
            let count = row == 0 ? firstRow : n - firstRow
            var fx = (Double(k) + 0.5) / Double(max(count, 1))
            if row == 1 { fx = 1 - fx }
            let baseY = twoRows ? (row == 0 ? 0.3 : 0.75) : 0.5
            let wobble = (seededRandom(line.id * 97 + i) - 0.5) * (twoRows ? 0.25 : 0.45)
            return CGPoint(x: rect.minX + rect.width * fx, y: rect.minY + rect.height * (baseY + wobble))
        }
    }

    private func drawConstellation(_ gc: GraphicsContext, line: LyricLine, in rect: CGRect,
                                   time: Double, alpha: Double, allLit: Bool) {
        let points = stars(for: line, in: rect)
        let head = LyricsPlayhead(lyrics: lyrics, time: time)

        // Lines between stars: each segment draws in over the first 40% of its word.
        for i in 1..<max(points.count, 1) where i < points.count {
            let p = allLit ? 1 : LyricsPlayhead.clamp(head.progress(of: line.words[i]) / 0.4)
            guard p > 0 else { continue }
            let a = points[i - 1], b = points[i]
            var path = Path()
            path.move(to: a)
            path.addLine(to: CGPoint(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p))
            gc.stroke(path, with: .color(.white.opacity(0.45 * alpha)), lineWidth: 1.2)
        }

        let current = head.wordIndex
        for (i, point) in points.enumerated() {
            let word = line.words[i]
            let lit = allLit ? 1 : (time >= word.start ? 1 - pow(1 - head.progress(of: word), 3) : 0)
            let isCurrent = !allLit && i == current

            // Glow, then the star itself.
            if lit > 0 {
                let glowR = 10 + 10 * lit + (isCurrent ? 8 : 0)
                gc.fill(Path(ellipseIn: CGRect(x: point.x - glowR, y: point.y - glowR, width: glowR * 2, height: glowR * 2)),
                        with: .radialGradient(Gradient(colors: [accent.opacity(0.55 * alpha * lit), .clear]),
                                              center: point, startRadius: 0, endRadius: glowR))
            }
            let r = 1.6 + 3 * lit + (isCurrent ? 1 : 0)
            gc.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                    with: .color(.white.opacity((0.35 + 0.65 * lit) * alpha)))

            // Label: faint before it's sung, bright once lit.
            var label = gc
            label.opacity = (0.16 + 0.8 * lit) * alpha
            label.draw(Text(word.text)
                        .font(.system(size: isCurrent ? 26 : 22, weight: .semibold))
                        .foregroundColor(.white),
                       at: CGPoint(x: point.x, y: point.y - 24), anchor: .bottom)
        }
    }

    /// Instrumental gap: a single bright star that grows and pulses until the next line.
    private func drawInterlude(_ gc: GraphicsContext, size: CGSize, progress: Double, clock: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height * 0.45)
        let pulse = 1 + 0.15 * sin(clock * 2.4)
        let glowR = (18 + 26 * progress) * pulse
        gc.fill(Path(ellipseIn: CGRect(x: c.x - glowR, y: c.y - glowR, width: glowR * 2, height: glowR * 2)),
                with: .radialGradient(Gradient(colors: [accent.opacity(0.6), .clear]),
                                      center: c, startRadius: 0, endRadius: glowR))
        let r = 3 + 2 * progress
        gc.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white))
    }
}
